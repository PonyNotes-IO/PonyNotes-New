use crate::entities::icon::UpdateViewIconParams;
use crate::entities::{
  AFAccessLevelPB, AFRolePB, CreateViewParams, DeletedViewPB, DuplicateViewParams,
  FolderSnapshotPB, MoveNestedViewParams, RepeatedSharedUserPB, RepeatedSharedViewResponsePB,
  RepeatedTrashPB, RepeatedViewIdPB, RepeatedViewPB, SaveSharedViewMetaPB, SharedUserPB,
  SharedViewPB, SharedViewSectionPB, UpdateViewParams, ViewLayoutPB, ViewPB, ViewSectionPB,
  WorkspaceLatestPB, WorkspacePB, view_pb_with_all_child_views, view_pb_with_child_views,
  view_pb_without_child_views, view_pb_without_child_views_from_arc,
};
use crate::manager_observer::{
  ChildViewChangeReason, notify_child_views_changed, notify_did_update_section_views,
  notify_did_update_workspace, notify_parent_view_did_change,
};
use crate::notification::{FolderNotification, folder_notification_builder};
use crate::publish_util::{generate_publish_name, view_pb_to_publish_view};
use crate::share::{ImportData, ImportItem, ImportParams};
use crate::util::{folder_not_init_error, workspace_data_not_sync_error};
use crate::view_operation::{
  FolderOperationHandler, FolderOperationHandlers, GatherEncodedCollab, ViewData, create_view,
};
use arc_swap::ArcSwapOption;
use client_api::entity::import_dto::ImportTaskDetail;
use client_api::entity::guest_dto::{
  RevokeSharedViewAccessRequest, ShareViewWithGuestRequest, SharedUser, SharedViewDetails,
};
use client_api::entity::workspace_dto::PublishInfoView;
use client_api::entity::{AFAccessLevel, AFRole, PublishInfo};
use collab::core::collab::{DataSource, IndexContentReceiver};
use collab::lock::RwLock;
use collab::preclude::updates::decoder::Decode;
use collab::preclude::{ReadTxn, Transact, Update};
use collab_entity::{CollabType, EncodedCollab};
use collab_folder::folder_diff::FolderViewChange;
use collab_folder::hierarchy_builder::{ParentChildViews, ViewExtraBuilder};
use collab_folder::{
  Folder, FolderBody, FolderData, FolderNotify, Section, SectionItem, SpacePermission, TrashInfo,
  View, ViewIdentifier, ViewLayout, ViewUpdate, Workspace,
};
use collab_integrate::CollabKVDB;
use collab_integrate::collab_builder::{
  AppFlowyCollabBuilder, CollabBuilderConfig, CollabPersistenceImpl,
};
use collab_integrate::private_views::PrivateViewRegistry;
use flowy_error::{ErrorCode, FlowyError, FlowyResult, internal_error};
use flowy_folder_pub::cloud::{
  FolderCloudService, FolderCollabParams, ListAllPublishedCollabResponse, gen_view_id,
};
use flowy_folder_pub::entities::{
  PublishDatabaseData, PublishDatabasePayload, PublishDocumentPayload, PublishPayload,
  PublishViewInfo, PublishViewMeta, PublishViewMetaData,
};
use flowy_folder_pub::sql::workspace_shared_user_sql::{
  WorkspaceSharedUserTable, delete_workspace_shared_user, replace_all_workspace_shared_users,
  select_all_workspace_shared_users,
};
use flowy_folder_pub::sql::workspace_shared_view_sql::{
  WorkspaceSharedViewTable, replace_all_workspace_shared_views, select_all_shared_views_for_uid,
  select_shared_view_by_view_id,
};
use flowy_sqlite::DBConnection;
use flowy_sqlite::kv::KVStorePreferences;
use flowy_user_pub::entities::{Role, UserWorkspace};
use flowy_user_pub::sql::select_workspace_setting;
use futures::future;
use std::collections::HashMap;
use std::fmt::{Display, Formatter};
use std::str::FromStr;
use std::sync::{Arc, Weak};
use std::time::Duration;
use tokio::sync::RwLockWriteGuard;
use tracing::{error, info, instrument};
use uuid::Uuid;

fn relation_parent_ids_for_view<T: ReadTxn>(
  body: &FolderBody,
  txn: &T,
  view_id: &str,
) -> Vec<String> {
  body
    .views
    .get_all_views(txn)
    .into_iter()
    .flat_map(|parent| {
      let occurrence_count = parent
        .children
        .iter()
        .filter(|child| child.id == view_id)
        .count();
      std::iter::repeat_n(parent.id.clone(), occurrence_count)
    })
    .collect()
}

/// Folder collab synchronization only accepts collab payloads that can be
/// decoded by the cloud's collab version. Whiteboards use the client-only
/// whiteboard storage path, and their yrs payload is not compatible with the
/// cloud folder-collab endpoint (the endpoint reports `unexpected EOF`).
fn should_sync_collab_to_cloud(layout: &ViewLayoutPB) -> bool {
  !matches!(layout, ViewLayoutPB::Whiteboard)
}

fn redundant_relation_parent_ids(
  canonical_parent_id: &str,
  parent_ids: Vec<String>,
) -> Vec<String> {
  let keep_index = parent_ids
    .iter()
    .position(|parent_id| parent_id == canonical_parent_id);
  parent_ids
    .into_iter()
    .enumerate()
    .filter_map(|(index, parent_id)| (Some(index) != keep_index).then_some(parent_id))
    .collect()
}

fn move_local_view(
  folder: &mut Folder,
  view_id: &str,
  old_parent_id: &str,
  new_parent_id: &str,
  prev_view_id: Option<&str>,
  private: Option<bool>,
) -> FlowyResult<()> {
  let body = &folder.body;
  let mut txn = folder.collab.transact_mut();
  let view = body
    .views
    .get_view_with_txn(&txn, view_id)
    .ok_or_else(FlowyError::record_not_found)?;
  if view.parent_view_id != old_parent_id || view.is_locked.unwrap_or(false) {
    return Err(FlowyError::invalid_data().with_context("View changed before move"));
  }
  let parent = body
    .views
    .get_view_with_txn(&txn, new_parent_id)
    .ok_or_else(FlowyError::record_not_found)?;
  // The caller's ancestor and sibling snapshots predate the folder write lock.
  let mut ancestor = parent.clone();
  let mut seen = std::collections::HashSet::new();
  loop {
    if ancestor.id == view_id || !seen.insert(ancestor.id.clone()) {
      return Err(FlowyError::invalid_data().with_context("Circular view move"));
    }
    if ancestor.parent_view_id == ancestor.id {
      break;
    }
    let Some(next) = body.views.get_view_with_txn(&txn, &ancestor.parent_view_id) else {
      break;
    };
    ancestor = next;
  }
  // Resolve against the list *after* removal. A stale anchor must not become index zero.
  let index = match prev_view_id {
    None => 0,
    Some(id) => {
      let position = parent
        .children
        .iter()
        .filter(|child| child.id != view_id)
        .position(|child| child.id == id)
        .filter(|_| {
          body.views.get_view_with_txn(&txn, id).is_some_and(|v| v.parent_view_id == new_parent_id)
        })
        .ok_or_else(|| FlowyError::invalid_data().with_context("Invalid previous sibling"))?;
      position + 1
    },
  };
  let relations = relation_parent_ids_for_view(body, &txn, view_id);
  for parent_id in redundant_relation_parent_ids(old_parent_id, relations) {
    body.views.dissociate_parent_child_with_txn(&mut txn, &parent_id, view_id);
  }
  // A reorder changes only the relation, not the page or its section. Rewriting the
  // page also triggers DidUpdate and re-enters the parent/child notification path.
  if old_parent_id == new_parent_id && private.is_none() {
    let current = body
      .views
      .get_view_with_txn(&txn, new_parent_id)
      .ok_or_else(FlowyError::record_not_found)?;
    if let Some(from) = current.children.iter().position(|child| child.id == view_id) {
      if from != index {
        body.views.move_child(&mut txn, new_parent_id, from as u32, index as u32);
      }
      return Ok(());
    }
  }
  body.views.dissociate_parent_child_with_txn(&mut txn, old_parent_id, view_id);
  // add_children initializes the array even for a parent with no relation yet.
  body
    .views
    .update_view(&mut txn, new_parent_id, |update| {
      let child = ViewIdentifier { id: view_id.to_string() };
      update.add_children(vec![child], Some(index as u32)).done()
    })
    .ok_or_else(FlowyError::record_not_found)?;
  body
    .views
    .update_view(&mut txn, view_id, |update| {
      let update = update.set_bid(new_parent_id).set_trash(false);
      match private {
        Some(value) => update.set_private(value).done(),
        None => update.done(),
      }
    })
    .ok_or_else(FlowyError::record_not_found)?;
  Ok(())
}

fn apply_cloud_folder_update(
  folder: &mut Folder,
  view_id: &str,
  encoded_update: &[u8],
) -> FlowyResult<Vec<String>> {
  let mut parent_ids = {
    let txn = folder.collab.transact();
    let mut ids = relation_parent_ids_for_view(&folder.body, &txn, view_id);
    if let Some(view) = folder.body.views.get_view(&txn, view_id) {
      ids.push(view.parent_view_id.clone());
    }
    ids
  };

  let update = Update::decode_v1(encoded_update).map_err(internal_error)?;
  let mut txn = folder.collab.doc().transact_mut();
  txn.apply_update(update).map_err(internal_error)?;
  drop(txn);

  let view = folder
    .get_view(view_id)
    .ok_or_else(|| FlowyError::record_not_found().with_context(view_id))?;
  parent_ids.push(view.parent_view_id.clone());
  parent_ids.sort_unstable();
  parent_ids.dedup();

  // Remote updates bypass ViewsMap's mutation helpers, which normally invalidate
  // the cached parent views after relation changes. An out-of-range move only
  // clears those caches; it does not write a CRDT operation.
  let mut txn = folder.collab.doc().transact_mut();
  for parent_id in &parent_ids {
    folder
      .body
      .views
      .move_child(&mut txn, parent_id, u32::MAX, u32::MAX);
  }
  drop(txn);

  Ok(parent_ids)
}

pub(crate) fn cleanup_duplicate_view_relations(folder: &mut Folder) -> usize {
  let (collab, body) = (&mut folder.collab, &folder.body);
  let mut txn = collab.transact_mut();
  let views = body.views.get_all_views(&txn);
  let canonical_parents = views
    .iter()
    .map(|view| (view.id.clone(), view.parent_view_id.clone()))
    .collect::<HashMap<_, _>>();
  let mut relations = HashMap::<String, Vec<String>>::new();
  let parent_ids = views.iter().map(|view| view.id.clone()).collect::<Vec<_>>();

  for parent_id in parent_ids {
    for child in body.views.get_views_belong_to(&txn, &parent_id) {
      relations
        .entry(child.id.clone())
        .or_default()
        .push(parent_id.clone());
    }
  }

  let mut removed = 0;
  for (view_id, parent_ids) in relations {
    if parent_ids.len() < 2 {
      continue;
    }
    let Some(canonical_parent_id) = canonical_parents.get(&view_id) else {
      continue;
    };
    if !parent_ids.contains(canonical_parent_id) {
      continue;
    }
    for parent_id in redundant_relation_parent_ids(canonical_parent_id, parent_ids) {
      body
        .views
        .dissociate_parent_child_with_txn(&mut txn, &parent_id, &view_id);
      removed += 1;
    }
  }
  removed
}

pub trait FolderUser: Send + Sync {
  fn user_id(&self) -> Result<i64, FlowyError>;
  fn workspace_id(&self) -> Result<Uuid, FlowyError>;
  fn collab_db(&self, uid: i64) -> Result<Weak<CollabKVDB>, FlowyError>;
  fn sqlite_connection(&self, uid: i64) -> Result<DBConnection, FlowyError>;
  fn is_folder_exist_on_disk(&self, uid: i64, workspace_id: &Uuid) -> FlowyResult<bool>;
  fn get_active_user_workspace(&self) -> FlowyResult<UserWorkspace>;
  fn application_root_dir(&self) -> FlowyResult<std::path::PathBuf>;
}

pub struct FolderManager {
  pub(crate) mutex_folder: ArcSwapOption<RwLock<Folder>>,
  pub(crate) collab_builder: Arc<AppFlowyCollabBuilder>,
  pub(crate) user: Arc<dyn FolderUser>,
  pub(crate) operation_handlers: FolderOperationHandlers,
  /// Additional handlers for custom view types that don't have dedicated ViewLayout variants
  /// These handlers are searched by their name() when get_handler_for_layout_pb is called
  pub(crate) extra_handlers:
    Arc<parking_lot::RwLock<Vec<Arc<dyn FolderOperationHandler + Send + Sync>>>>,
  pub cloud_service: Weak<dyn FolderCloudService>,
  pub(crate) notion_import_lock: tokio::sync::Mutex<()>,
  pub(crate) store_preferences: Arc<KVStorePreferences>,
  pub(crate) folder_ready_notifier: tokio::sync::watch::Sender<bool>,
  /// 私有空间视图登记表（与 ServerProvider 共享）。folder 是这份信息的唯一来源，
  /// 这里在装载与私有区增删后写入；同步插件据此为私有内容选用静默推送配置。
  pub(crate) private_views: PrivateViewRegistry,
}

impl Drop for FolderManager {
  fn drop(&mut self) {
    tracing::trace!("[Drop] drop folder manager");
  }
}

impl FolderManager {
  /// 解析分享链接中的 viewId
  /// 支持以下格式：
  /// - https://www.xiaomabiji.com/share?viewId=xxx&type=share
  /// - share?viewId=xxx&type=share
  /// - xxx (直接传递 viewId，不做处理)
  fn resolve_share_link_view_id(view_id: &str) -> String {
    if !view_id.contains("viewId=") {
      return view_id.to_string();
    }

    // 使用正则表达式提取 viewId
    if let Some(captures) = regex::Regex::new(r"[?&]viewId=([^&]+)")
      .ok()
      .and_then(|r| r.captures(view_id))
    {
      if let Some(view_id_match) = captures.get(1) {
        let extracted_view_id = view_id_match.as_str().to_string();
        return extracted_view_id;
      }
    }

    view_id.to_string()
  }

  pub fn new(
    user: Arc<dyn FolderUser>,
    collab_builder: Arc<AppFlowyCollabBuilder>,
    cloud_service: Weak<dyn FolderCloudService>,
    store_preferences: Arc<KVStorePreferences>,
    private_views: PrivateViewRegistry,
  ) -> FlowyResult<Self> {
    let (folder_ready_notifier, _) = tokio::sync::watch::channel(false);
    let manager = Self {
      user,
      mutex_folder: Default::default(),
      private_views,
      notion_import_lock: Default::default(),
      collab_builder,
      operation_handlers: Default::default(),
      extra_handlers: Arc::new(parking_lot::RwLock::new(Vec::new())),
      cloud_service,
      store_preferences,
      folder_ready_notifier,
    };

    Ok(manager)
  }

  /// Start the auto-cleanup task for this folder manager
  pub fn start_auto_cleanup(&self) {
    // We can't clone FolderManager directly due to ArcSwapOption not implementing Clone
    // Instead, we'll use a different approach by passing the necessary components
    let user = self.user.clone();
    let store_preferences = self.store_preferences.clone();
    tokio::spawn(async move {
      Self::start_auto_cleanup_task_with_components(user, store_preferences).await;
    });
  }

  pub fn subscribe_folder_ready_notifier(&self) -> tokio::sync::watch::Receiver<bool> {
    self.folder_ready_notifier.subscribe()
  }

  pub fn cloud_service(&self) -> FlowyResult<Arc<dyn FolderCloudService>> {
    self
      .cloud_service
      .upgrade()
      .ok_or_else(FlowyError::ref_drop)
  }

  pub fn register_operation_handler(
    &self,
    layout: ViewLayout,
    handler: Arc<dyn FolderOperationHandler + Send + Sync>,
  ) {
    self.operation_handlers.insert(layout, handler);
  }

  /// Register an extra handler that doesn't have a corresponding ViewLayout variant
  /// These handlers are identified by their name() and used for custom view types
  pub fn register_extra_handler(&self, handler: Arc<dyn FolderOperationHandler + Send + Sync>) {
    self.extra_handlers.write().push(handler);
  }

  #[instrument(level = "debug", skip(self), err)]
  pub async fn get_current_workspace(&self) -> FlowyResult<WorkspacePB> {
    let workspace_id = self.user.workspace_id()?;
    match self.mutex_folder.load_full() {
      None => {
        let uid = self.user.user_id()?;
        Err(workspace_data_not_sync_error(uid, &workspace_id))
      },
      Some(lock) => {
        let folder = lock.read().await;
        let workspace_pb_from_workspace = |workspace: Workspace, folder: &Folder| {
          let views = get_workspace_public_view_pbs(&workspace_id, folder);
          let workspace: WorkspacePB = (workspace, views).into();
          Ok::<WorkspacePB, FlowyError>(workspace)
        };

        match folder.get_workspace_info(&workspace_id.to_string()) {
          None => Err(FlowyError::record_not_found().with_context("Can not find the workspace")),
          Some(workspace) => workspace_pb_from_workspace(workspace, &folder),
        }
      },
    }
  }

  pub async fn get_folder_data(&self) -> FlowyResult<FolderData> {
    let workspace_id = self.user.workspace_id()?;
    let data = self
      .mutex_folder
      .load_full()
      .ok_or_else(|| internal_error("The folder is not initialized"))?
      .read()
      .await
      .get_folder_data(&workspace_id.to_string())
      .ok_or_else(|| internal_error("Workspace id not match the id in current folder"))?;
    Ok(data)
  }

  pub async fn gather_publish_encode_collab(
    &self,
    view_id: &Uuid,
    layout: &ViewLayout,
  ) -> FlowyResult<GatherEncodedCollab> {
    let handler = self.get_handler(layout)?;
    let encoded_collab = handler
      .gather_publish_encode_collab(&self.user, view_id)
      .await?;
    Ok(encoded_collab)
  }

  /// Return a list of views of the current workspace.
  /// Only the first level of child views are included.
  pub async fn get_current_workspace_public_views(&self) -> FlowyResult<Vec<ViewPB>> {
    let views = self.get_workspace_public_views().await?;
    Ok(views)
  }

  pub async fn get_workspace_public_views(&self) -> FlowyResult<Vec<ViewPB>> {
    let workspace_id = self.user.workspace_id()?;
    match self.mutex_folder.load_full() {
      None => Ok(Vec::default()),
      Some(lock) => {
        let folder = lock.read().await;
        Ok(get_workspace_public_view_pbs(&workspace_id, &folder))
      },
    }
  }

  pub async fn get_workspace_private_views(&self) -> FlowyResult<Vec<ViewPB>> {
    let workspace_id = self.user.workspace_id()?;
    match self.mutex_folder.load_full() {
      None => Ok(Vec::default()),
      Some(folder) => {
        let folder = folder.read().await;
        Ok(get_workspace_private_view_pbs(&workspace_id, &folder))
      },
    }
  }

  #[instrument(level = "trace", skip_all, err)]
  pub(crate) async fn make_folder<T: Into<Option<FolderNotify>>>(
    &self,
    uid: i64,
    workspace_id: &Uuid,
    collab_db: Weak<CollabKVDB>,
    data_source: Option<DataSource>,
    folder_notifier: T,
  ) -> Result<Arc<RwLock<Folder>>, FlowyError> {
    let folder_notifier = folder_notifier.into();
    // only need the check the workspace id when the doc state is not from the disk.
    let config = CollabBuilderConfig::default().sync_enable(true);

    let data_source = data_source.unwrap_or_else(|| {
      CollabPersistenceImpl::new(collab_db.clone(), uid, *workspace_id).into_data_source()
    });

    let object_id = workspace_id;
    let collab_object =
      self
        .collab_builder
        .collab_object(workspace_id, uid, object_id, CollabType::Folder)?;
    let result = self
      .collab_builder
      .create_folder(
        collab_object,
        data_source,
        collab_db,
        config,
        folder_notifier,
        None,
      )
      .await;

    // If opening the folder fails due to missing required data (indicated by a `FolderError::NoRequiredData`),
    // the function logs an informational message and attempts to clear the folder data by deleting its
    // document from the collaborative database. It then returns the encountered error.
    match result {
      Ok(folder) => Ok(folder),
      Err(err) => {
        info!(
          "Clear the folder data and try to open the folder again due to: {}",
          err
        );

        if let Some(db) = self.user.collab_db(uid).ok().and_then(|a| a.upgrade()) {
          let _ = db
            .delete_doc(uid, &workspace_id.to_string(), &object_id.to_string())
            .await;
        }
        Err(err.into())
      },
    }
  }

  pub(crate) async fn create_folder_with_data(
    &self,
    uid: i64,
    workspace_id: &Uuid,
    collab_db: Weak<CollabKVDB>,
    notifier: Option<FolderNotify>,
    folder_data: Option<FolderData>,
  ) -> Result<Arc<RwLock<Folder>>, FlowyError> {
    let object_id = workspace_id;
    let collab_object =
      self
        .collab_builder
        .collab_object(workspace_id, uid, object_id, CollabType::Folder)?;

    let doc_state =
      CollabPersistenceImpl::new(collab_db.clone(), uid, *workspace_id).into_data_source();
    let folder = self
      .collab_builder
      .create_folder(
        collab_object,
        doc_state,
        collab_db,
        CollabBuilderConfig::default().sync_enable(true),
        notifier,
        folder_data,
      )
      .await?;
    Ok(folder)
  }

  /// Initialize the folder with the given workspace id.
  /// Fetch the folder updates from the cloud service and initialize the folder.
  #[tracing::instrument(skip_all, err)]
  pub async fn initialize_after_sign_in(
    &self,
    user_id: i64,
    data_source: FolderInitDataSource,
  ) -> FlowyResult<()> {
    let workspace_id = self.user.workspace_id()?;
    if let Err(err) = self.initialize(user_id, &workspace_id, data_source).await {
      // If failed to open folder with remote data, open from local disk. After open from the local
      // disk. the data will be synced to the remote server.
      error!(
        "initialize folder for user {} with workspace {} encountered error: {:?}, fallback local",
        user_id, workspace_id, err
      );
      self
        .initialize(
          user_id,
          &workspace_id,
          FolderInitDataSource::LocalDisk {
            create_if_not_exist: false,
          },
        )
        .await?;
    }

    Ok(())
  }

  pub async fn initialize_after_open_workspace(
    &self,
    uid: i64,
    data_source: FolderInitDataSource,
  ) -> FlowyResult<()> {
    self.initialize_after_sign_in(uid, data_source).await
  }

  pub async fn subscribe_folder_change_rx(&self) -> FlowyResult<IndexContentReceiver> {
    let folder = self
      .mutex_folder
      .load_full()
      .ok_or_else(folder_not_init_error)?;
    let read_guard = folder.read().await;
    Ok(read_guard.subscribe_index_content())
  }

  pub async fn consumer_recent_workspace_changes(&self) -> FlowyResult<Vec<FolderViewChange>> {
    let folder = self
      .mutex_folder
      .load_full()
      .ok_or_else(folder_not_init_error)?;
    let workspace_id = self.user.workspace_id()?.to_string();
    let encoded_collab = self
      .store_preferences
      .get_object::<EncodedCollab>(&workspace_id);

    if encoded_collab.is_none() {
      return Ok(vec![]);
    }

    let folder = folder.read().await;
    let changes = folder.calculate_view_changes(encoded_collab.unwrap())?;

    let encoded_collab = folder.encode_collab();
    if let Ok(encoded) = encoded_collab {
      let _ = self.store_preferences.set_object(&workspace_id, &encoded);
    }
    Ok(changes)
  }

  pub async fn on_workspace_deleted(&self, _uid: i64, _workspace_id: &Uuid) -> FlowyResult<()> {
    Ok(())
  }

  /// Initialize the folder for the new user.
  /// Using the [DefaultFolderBuilder] to create the default workspace for the new user.
  #[instrument(level = "info", skip_all, err)]
  pub async fn initialize_after_sign_up(
    &self,
    user_id: i64,
    _token: &str,
    is_new: bool,
    data_source: FolderInitDataSource,
    workspace_id: &Uuid,
  ) -> FlowyResult<()> {
    // Create the default workspace if the user is new
    info!("initialize_when_sign_up: is_new: {}", is_new);
    if is_new {
      self.initialize(user_id, workspace_id, data_source).await?;
    } else {
      #[cfg(target_os = "android")]
      if matches!(
        &data_source,
        FolderInitDataSource::LocalDisk {
          create_if_not_exist: false
        }
      ) {
        // Reopen cached data with its sync plugins, as on launch, before fetching a full snapshot.
        match self
          .initialize(
            user_id,
            workspace_id,
            FolderInitDataSource::LocalDisk {
              create_if_not_exist: false,
            },
          )
          .await
        {
          Ok(()) => {
            debug_assert!(self.mutex_folder.load_full().is_some());
            return Ok(());
          },
          Err(err) => error!("Android cached folder open failed, restoring from cloud: {:?}", err),
        }
      }
      // The folder updates should not be empty, as the folder data is stored
      // when the user signs up for the first time.
      let result = self
        .cloud_service()?
        .get_folder_doc_state(workspace_id, user_id, CollabType::Folder, workspace_id)
        .await;

      match result {
        Ok(folder_doc_state) => {
          info!(
            "Get folder updates via {}, doc state len: {}",
            self.cloud_service()?.service_name(),
            folder_doc_state.len()
          );
          self
            .initialize(
              user_id,
              workspace_id,
              FolderInitDataSource::Cloud(folder_doc_state),
            )
            .await?;
        },
        Err(err) => {
          if err.is_record_not_found() {
            self.initialize(user_id, workspace_id, data_source).await?;
          } else {
            return Err(err);
          }
        },
      }
    }
    Ok(())
  }

  /// Called when the current user logout
  ///
  pub async fn clear(&self, _user_id: i64) {}

  pub async fn get_workspace_setting_pb(&self) -> FlowyResult<WorkspaceLatestPB> {
    let workspace_id = self.user.workspace_id()?;
    let latest_view = self.get_current_view().await;
    Ok(WorkspaceLatestPB {
      workspace_id: workspace_id.to_string(),
      latest_view,
    })
  }

  /// All the views will become a space under the workspace.
  pub async fn insert_views_as_spaces(
    &self,
    mut views: Vec<ParentChildViews>,
    orphan_views: Vec<ParentChildViews>,
  ) -> Result<(), FlowyError> {
    let lock = self
      .mutex_folder
      .load_full()
      .ok_or_else(|| FlowyError::internal().with_context("The folder is not initialized"))?;
    let mut folder = lock.write().await;
    let workspace_id = folder
      .get_workspace_id()
      .ok_or_else(|| FlowyError::internal().with_context("Cannot find the workspace ID"))?;

    views.iter_mut().for_each(|view| {
      view.view.parent_view_id.clone_from(&workspace_id);
      view.view.extra =
        Some(serde_json::to_string(&ViewExtraBuilder::new().is_space(true).build()).unwrap());
    });
    let all_views = views.into_iter().chain(orphan_views.into_iter()).collect();
    folder.insert_nested_views(all_views);

    Ok(())
  }

  /// Inserts parent-child views into the folder. If a `parent_view_id` is provided,
  /// it will be used to set the `parent_view_id` for all child views. If not, the latest
  /// view (by `last_edited_time`) from the workspace will be used as the parent view.
  ///
  #[instrument(level = "info", skip_all, err)]
  pub async fn insert_views_with_parent(
    &self,
    mut views: Vec<ParentChildViews>,
    orphan_views: Vec<ParentChildViews>,
    parent_view_id: Option<String>,
  ) -> Result<(), FlowyError> {
    let lock = self
      .mutex_folder
      .load_full()
      .ok_or_else(|| FlowyError::internal().with_context("The folder is not initialized"))?;

    // Obtain a write lock on the folder.
    let mut folder = lock.write().await;
    let parent_view_id = parent_view_id.as_deref().filter(|id| !id.is_empty());
    // Set the parent view ID for the child views.
    if let Some(parent_view_id) = parent_view_id {
      // If a valid parent_view_id is provided, set it for each child view.
      if folder.get_view(parent_view_id).is_some() {
        info!(
          "[AppFlowyData]: Attach parent-child views with the latest view: {:?}",
          parent_view_id
        );
        views.iter_mut().for_each(|child_view| {
          child_view.view.parent_view_id = parent_view_id.to_string();
        });
      } else {
        error!(
          "[AppFlowyData]: The provided parent_view_id: {} is not found in the folder",
          parent_view_id
        );
        Self::insert_into_latest_view(&mut views, &mut folder)?;
      }
    } else {
      // If no parent_view_id is provided, find the latest view in the workspace.
      Self::insert_into_latest_view(&mut views, &mut folder)?;
    }

    // Insert the views into the folder.
    let all_views = views.into_iter().chain(orphan_views.into_iter()).collect();
    folder.insert_nested_views(all_views);
    Ok(())
  }

  #[instrument(level = "info", skip_all, err)]
  fn insert_into_latest_view(
    views: &mut [ParentChildViews],
    folder: &mut RwLockWriteGuard<Folder>,
  ) -> Result<(), FlowyError> {
    let workspace_id = folder
      .get_workspace_id()
      .ok_or_else(|| FlowyError::internal().with_context("Cannot find the workspace ID"))?;

    // Get the latest view based on the last_edited_time in the workspace.
    match folder
      .get_views_belong_to(&workspace_id)
      .iter()
      .max_by_key(|view| view.last_edited_time)
    {
      None => info!("[AppFlowyData]: No views found in the workspace"),
      Some(latest_view) => {
        info!(
          "[AppFlowyData]: Attach parent-child views with the latest view: {}:{}, is_space: {:?}",
          latest_view.id,
          latest_view.name,
          latest_view.space_info(),
        );
        views.iter_mut().for_each(|child_view| {
          child_view.view.parent_view_id.clone_from(&latest_view.id);
        });
      },
    }
    Ok(())
  }

  pub async fn get_workspace_pb(&self) -> FlowyResult<WorkspacePB> {
    let workspace_id = self.user.workspace_id()?;
    let lock = self
      .mutex_folder
      .load_full()
      .ok_or_else(|| FlowyError::internal().with_context("folder is not initialized"))?;
    let folder = lock.read().await;
    let workspace = folder
      .get_workspace_info(&workspace_id.to_string())
      .ok_or_else(|| FlowyError::record_not_found().with_context("Can not find the workspace"))?;

    let views = folder
      .get_views_belong_to(&workspace.id)
      .into_iter()
      .map(|view| view_pb_without_child_views(view.as_ref().clone()))
      .collect::<Vec<ViewPB>>();

    Ok(WorkspacePB {
      id: workspace.id,
      name: workspace.name,
      views,
      create_time: workspace.created_at,
    })
  }

  /// Asynchronously creates a view with provided parameters and notifies the workspace if update is needed.
  ///
  /// Commonly, the notify_workspace_update parameter is set to true when the view is created in the workspace.
  /// If you're handling multiple views in the same hierarchy and want to notify the workspace only after the last view is created,
  ///   you can set notify_workspace_update to false to avoid multiple notifications.
  pub async fn create_view_with_params(
    &self,
    params: CreateViewParams,
    notify_workspace_update: bool,
  ) -> FlowyResult<(View, Option<EncodedCollab>)> {
    let workspace_id = self.user.workspace_id()?;
    // Backend enforcement: if workspace setting requires owner-only creation for team spaces,
    // and this creation request is for a space (is_space flag in params.extra), block non-owners.
    // We try best-effort to read workspace settings from local DB; failures fall back to allowing creation.
    // Skip permission check for private spaces (ViewSectionPB::Private) or when section is not specified (default to private)
    // Also check extra field to determine if this is a private space creation
    let mut is_private_space =
      params.section == Some(ViewSectionPB::Private) || params.section.is_none();

    // Check extra field to see if this is a private space creation
    if let Some(extra_json) = &params.extra {
      if extra_json.contains("\"space_permission\":1")
        || extra_json.contains("\"space_permission\": 1")
      {
        is_private_space = true;
      }
    }

    if !is_private_space {
      if let Ok(user_id) = self.user.user_id() {
        if let Ok(mut conn) = self.user.sqlite_connection(user_id) {
          if let Ok(ws_setting) = select_workspace_setting(&mut conn, &workspace_id.to_string()) {
            if ws_setting.only_owner_can_create_team_workspace {
              // Detect space creation by checking params.extra JSON for is_space flag.
              let mut is_space_creation = false;
              if let Some(extra_json) = &params.extra {
                if extra_json.contains("\"is_space\":true")
                  || extra_json.contains("\"is_space\": true")
                {
                  is_space_creation = true;
                }
              }
              if is_space_creation {
                if let Ok(uw) = self.user.get_active_user_workspace() {
                  if uw.role != Some(Role::Owner) {
                    return Err(FlowyError::new(
                      ErrorCode::NotEnoughPermissions,
                      "Only workspace owner can create team workspace",
                    ));
                  }
                }
              }
            }
          }
        }
      }
    }
    let view_layout: ViewLayout = params.layout.clone().into();
    // Use special handler selection for Folder and Notebook types
    let handler = self.get_handler_for_layout_pb(&params.layout)?;
    let user_id = self.user.user_id()?;
    let mut encoded_collab: Option<EncodedCollab> = None;

    info!(
      "{} create view {}, name:{}, layout:{:?}",
      handler.name(),
      params.view_id,
      params.name,
      params.layout
    );
    if params.meta.is_empty() && params.initial_data.is_empty() {
      handler
        .create_default_view(
          user_id,
          &params.parent_view_id,
          &params.view_id,
          &params.name,
          view_layout.clone(),
        )
        .await?;
    } else {
      encoded_collab = handler
        .create_view_with_view_data(user_id, params.clone())
        .await?;
    }

    let index = params.index;
    let section = params.section.clone().unwrap_or(ViewSectionPB::Public);
    let is_private = section == ViewSectionPB::Private;

    let view = create_view(self.user.user_id()?, params.clone(), view_layout);

    let folder_lock = self.mutex_folder.load_full();

    if let Some(lock) = folder_lock {
      let mut folder = lock.write().await;
      folder.insert_view(view.clone(), index);

      if is_private {
        folder.add_private_view_ids(vec![view.id.clone()]);
      }
      if notify_workspace_update {
        notify_did_update_workspace(&workspace_id, &folder);
      }
    }

    Ok((view, encoded_collab))
  }

  /// The orphan view is meant to be a view that is not attached to any parent view. By default, this
  /// view will not be shown in the view list unless it is attached to a parent view that is shown in
  /// the view list.
  pub async fn create_orphan_view_with_params(
    &self,
    params: CreateViewParams,
  ) -> FlowyResult<View> {
    let view_layout: ViewLayout = params.layout.clone().into();
    // TODO(nathan): remove orphan view. Just use for create document in row
    let handler = self.get_handler(&view_layout)?;
    let user_id = self.user.user_id()?;
    handler
      .create_default_view(
        user_id,
        &params.parent_view_id,
        &params.view_id,
        &params.name,
        view_layout.clone(),
      )
      .await?;

    let view = create_view(self.user.user_id()?, params, view_layout);
    if let Some(lock) = self.mutex_folder.load_full() {
      let mut folder = lock.write().await;
      folder.insert_view(view.clone(), None);
    }
    Ok(view)
  }

  #[tracing::instrument(level = "debug", skip(self), err)]
  pub(crate) async fn close_view(&self, view_id: &str) -> Result<(), FlowyError> {
    if let Some(lock) = self.mutex_folder.load_full() {
      let folder = lock.read().await;
      if let Some(view) = folder.get_view(view_id) {
        // Drop the folder lock explicitly to avoid deadlock when following calls contains 'self'
        let layout_pb = crate::entities::view_layout_pb_from_view(&view);
        drop(folder);

        let view_id = Uuid::from_str(view_id)?;
        let handler = self.get_handler_for_layout_pb(&layout_pb)?;
        handler.close_view(&view_id).await?;
      }
    }
    Ok(())
  }

  /// Retrieves the view corresponding to the specified view ID.
  ///
  /// It is important to note that if the target view contains child views,
  /// this method only provides access to the first level of child views.
  ///
  /// Therefore, to access a nested child view within one of the initial child views, you must invoke this method
  /// again using the ID of the child view you wish to access.
  #[tracing::instrument(level = "debug", skip(self))]
  pub async fn get_view_pb(&self, view_id: &str) -> FlowyResult<ViewPB> {
    // 尝试解析分享链接中的 viewId
    let resolved_view_id = Self::resolve_share_link_view_id(view_id);
    let view_id = resolved_view_id;

    let workspace = self.user.get_active_user_workspace()?;
    let role = workspace.role;

    // If the user is a Guest, check if they have access to this view through shared views
    if let Some(Role::Guest) = role {
      let flatten_shared_views = self.get_flatten_shared_pages().await?;
      let has_access = flatten_shared_views
        .iter()
        .any(|shared_view| shared_view.id == view_id);

      if !has_access {
        return Err(FlowyError::new(
          ErrorCode::RecordNotFound,
          format!("Guest user does not have access to view: {}", view_id),
        ));
      }
    }

    let view_id = view_id.to_string();

    let lock = self
      .mutex_folder
      .load_full()
      .ok_or_else(folder_not_init_error)?;
    let folder = lock.read().await;

    // trash views and other private views should not be accessed
    let view_ids_should_be_filtered = Self::get_view_ids_should_be_filtered(&folder);

    if view_ids_should_be_filtered.contains(&view_id) {
      return Err(FlowyError::new(
        ErrorCode::RecordNotFound,
        format!("View: {} is in trash or other private sections", view_id),
      ));
    }

    match folder.get_view(&view_id) {
      Some(view) => {
        let child_views = folder
          .get_views_belong_to(&view.id)
          .into_iter()
          .filter(|view| !view_ids_should_be_filtered.contains(&view.id))
          .collect::<Vec<_>>();
        let view_pb = view_pb_with_child_views(view, child_views);
        Ok(view_pb)
      },
      None => {
        // View not in local folder - check if it's a cross-workspace shared view
        drop(folder);
        let uid = self.user.user_id()?;
        if let Ok(conn) = self.user.sqlite_connection(uid) {
          if let Ok(Some(shared_view)) = select_shared_view_by_view_id(conn, &view_id, uid) {
            let layout = ViewLayoutPB::from(shared_view.view_layout);
            let view_pb = ViewPB {
              id: shared_view.view_id,
              name: shared_view.view_name,
              layout,
              workspace_id: Some(shared_view.workspace_id),
              ..Default::default()
            };
            return Ok(view_pb);
          }
        }

        tracing::warn!(
          "View not found: {} (this is normal if the view was deleted or hasn't synced yet)",
          view_id
        );
        Err(FlowyError::record_not_found())
      },
    }
  }

  /// Retrieves the views corresponding to the specified view IDs.
  ///
  /// It is important to note that if the target view contains child views,
  /// this method only provides access to the first level of child views.
  ///
  /// Therefore, to access a nested child view within one of the initial child views, you must invoke this method
  /// again using the ID of the child view you wish to access.
  #[tracing::instrument(level = "debug", skip(self))]
  pub async fn get_view_pbs_without_children(
    &self,
    view_ids: Vec<String>,
  ) -> FlowyResult<Vec<ViewPB>> {
    let lock = self
      .mutex_folder
      .load_full()
      .ok_or_else(folder_not_init_error)?;

    // trash views and other private views should not be accessed
    let folder = lock.read().await;
    let view_ids_should_be_filtered = Self::get_view_ids_should_be_filtered(&folder);

    let views = view_ids
      .into_iter()
      .filter_map(|view_id| {
        if view_ids_should_be_filtered.contains(&view_id) {
          return None;
        }
        folder.get_view(&view_id)
      })
      .map(view_pb_without_child_views_from_arc)
      .collect::<Vec<_>>();

    Ok(views)
  }

  /// Retrieves all views.
  ///
  /// It is important to note that this will return a flat map of all views,
  /// excluding all child views themselves, as they are all at the same level in this
  /// map.
  ///
  #[tracing::instrument(level = "debug", skip(self))]
  pub async fn get_all_views_pb(&self) -> FlowyResult<Vec<ViewPB>> {
    let lock = self
      .mutex_folder
      .load_full()
      .ok_or_else(folder_not_init_error)?;

    // trash views and other private views should not be accessed
    let folder = lock.read().await;
    let view_ids_should_be_filtered = Self::get_view_ids_should_be_filtered(&folder);

    let all_views = folder.get_all_views();
    let views = all_views
      .into_iter()
      .filter(|view| !view_ids_should_be_filtered.contains(&view.id))
      .map(view_pb_without_child_views_from_arc)
      .collect::<Vec<_>>();

    Ok(views)
  }

  /// Retrieves the ancestors of the view corresponding to the specified view ID, including the view itself.
  ///
  /// For example, if the view hierarchy is as follows:
  ///   - View A
  ///    - View B
  ///     - View C
  ///
  /// If you invoke this method with the ID of View C, it will return a list of views: [View A, View B, View C].
  #[tracing::instrument(level = "debug", skip(self))]
  pub async fn get_view_ancestors_pb(&self, view_id: &str) -> FlowyResult<Vec<ViewPB>> {
    let mut ancestors = vec![];
    let mut parent_view_id = view_id.to_string();
    if let Some(lock) = self.mutex_folder.load_full() {
      let folder = lock.read().await;
      while let Some(view) = folder.get_view(&parent_view_id) {
        // If the view is already in the ancestors list, then break the loop
        if ancestors.iter().any(|v: &ViewPB| v.id == view.id) {
          break;
        }
        ancestors.push(view_pb_without_child_views(view.as_ref().clone()));
        parent_view_id.clone_from(&view.parent_view_id);
      }
      ancestors.reverse();
    }
    Ok(ancestors)
  }

  /// Move the view to trash. If the view is the current view, then set the current view to empty.
  /// When the view is moved to trash, all the child views will be moved to trash as well.
  /// All the favorite views being trashed will be unfavorited first to remove it from favorites list as well. The process of unfavoriting concerned view is handled by `unfavorite_view_and_decendants()`
  #[tracing::instrument(level = "debug", skip(self), err)]
  pub async fn move_view_to_trash(&self, view_id: &str) -> FlowyResult<()> {
    if let Some(lock) = self.mutex_folder.load_full() {
      let mut folder = lock.write().await;
      // Check if the view is already in trash, if not we can move the same
      // view to trash multiple times (duplicates)
      let trash_info = folder.get_my_trash_info();
      if trash_info.into_iter().any(|info| info.id == view_id) {
        return Err(FlowyError::new(
          ErrorCode::Internal,
          format!(
            "Can't move the view({}) to trash, it is already in trash",
            view_id
          ),
        ));
      }

      if let Some(view) = folder.get_view(view_id) {
        // if the view is locked, the view can't be moved to trash
        if view.is_locked.unwrap_or(false) {
          return Err(FlowyError::view_is_locked());
        }

        let is_favorite_before_trash = view.is_favorite;
        Self::unfavorite_view_and_decendants(view.clone(), &mut folder);
        folder.add_trash_view_ids(vec![view_id.to_string()]);
        drop(folder);

        if is_favorite_before_trash {
          let key = format!("trash_fav_{}", view_id);
          let _ = self.store_preferences.set_bool(&key, true);
        }

        // notify the parent view that the view is moved to trash
        folder_notification_builder(view_id, FolderNotification::DidMoveViewToTrash)
          .payload(DeletedViewPB {
            view_id: view_id.to_string(),
            index: None,
          })
          .send();

        notify_child_views_changed(
          view_pb_without_child_views(view.as_ref().clone()),
          ChildViewChangeReason::Delete,
        );
      }
    }

    Ok(())
  }

  fn unfavorite_view_and_decendants(view: Arc<View>, folder: &mut Folder) {
    let mut all_descendant_views: Vec<Arc<View>> = vec![view.clone()];
    all_descendant_views.extend(folder.get_views_belong_to(&view.id));

    let favorite_descendant_views: Vec<ViewPB> = all_descendant_views
      .iter()
      .filter(|view| view.is_favorite)
      .map(|view| view_pb_without_child_views(view.as_ref().clone()))
      .collect();

    if !favorite_descendant_views.is_empty() {
      folder.delete_favorite_view_ids(
        favorite_descendant_views
          .iter()
          .map(|v| v.id.clone())
          .collect(),
      );
      folder_notification_builder("favorite", FolderNotification::DidUnfavoriteView)
        .payload(RepeatedViewPB {
          items: favorite_descendant_views,
        })
        .send();
    }
  }

  /// Moves a nested view to a new location in the hierarchy.
  ///
  /// This function takes the `view_id` of the view to be moved,
  /// `new_parent_id` of the view under which the `view_id` should be moved,
  /// and an optional `prev_view_id` to position the `view_id` right after
  /// this specific view.
  ///
  /// If `prev_view_id` is provided, the moved view will be placed right after
  /// the view corresponding to `prev_view_id` under the `new_parent_id`.
  /// If `prev_view_id` is `None`, the moved view will become the first child of the new parent.
  ///
  /// # Arguments
  ///
  /// * `view_id` - A string slice that holds the id of the view to be moved.
  /// * `new_parent_id` - A string slice that holds the id of the new parent view.
  /// * `prev_view_id` - An `Option<String>` that holds the id of the view after which the `view_id` should be positioned.
  ///
  #[tracing::instrument(level = "trace", skip(self), err)]
  pub async fn move_nested_view(&self, params: MoveNestedViewParams) -> FlowyResult<()> {
    let workspace_id = self.user.workspace_id()?;
    let view_id = params.view_id;
    let new_parent_id = params.new_parent_id;
    let prev_view_id = params.prev_view_id;
    let from_section = params.from_section;
    let to_section = params.to_section;
    let view = self.get_view_pb(&view_id.to_string()).await?;
    // if the view is locked, the view can't be moved
    if view.is_locked.unwrap_or(false) {
      return Err(FlowyError::view_is_locked());
    }

    if from_section != to_section
      && !self
        .user
        .get_active_user_workspace()?
        .workspace_type
        .is_local()
    {
      let cloud_service = self.cloud_service()?;
      // 新建视图先写本地 Folder，再经协作队列批量发送。若用户立即跨区移动，
      // move-cross-space HTTP 可能抢在 Folder 更新之前到达服务端，服务端会认为
      // 源视图不存在。先唤醒队列并异步等待 ACK，避免这一 iOS 高频竞态。
      let sync_finished = cloud_service
        .flush_pending_updates(Duration::from_secs(3))
        .await;
      info!(
        view_id = %view_id,
        sync_finished,
        "Flushed pending updates before cross-space move"
      );
      let folder_update = cloud_service
        .move_view_cross_space(
          &workspace_id,
          &view_id,
          new_parent_id.to_string(),
          prev_view_id.map(|id| id.to_string()),
          to_section == Some(ViewSectionPB::Private),
        )
        .await?;
      let folder_update = match folder_update {
        Some(folder_update) => folder_update,
        None => {
          // 旧 Cloud 只返回成功状态，不携带本次 Folder 增量。若直接返回，
          // 发起设备只能等待 WebSocket 回推；iOS 退到后台或连接切换时可能
          // 延迟甚至漏掉该更新，表现为接口成功但目录没有移动。服务端已经在
          // HTTP 返回前持久化 Folder，因此立即读取完整 Folder 文档并按远端
          // 更新应用，既不产生重复本地 CRDT 操作，也不依赖 WebSocket 时序。
          info!(
            view_id = %view_id,
            "Cross-space move returned no folder update; fetching authoritative folder state"
          );
          cloud_service
            .get_folder_doc_state(
              &workspace_id,
              self.user.user_id()?,
              CollabType::Folder,
              &workspace_id,
            )
            .await?
        },
      };
      let lock = self
        .mutex_folder
        .load_full()
        .ok_or_else(folder_not_init_error)?;
      let mut folder = lock.write().await;
      let parent_view_ids =
        apply_cloud_folder_update(&mut folder, &view_id.to_string(), &folder_update)?
          .into_iter()
          .filter_map(|id| Uuid::parse_str(&id).ok())
          .collect();
      notify_parent_view_did_change(workspace_id, &folder, parent_view_ids);
      notify_did_update_workspace(&workspace_id, &folder);
      notify_did_update_section_views(&workspace_id, &folder);
      drop(folder);
      self.publish_private_views().await;
      return Ok(());
    }

    let old_parent_id = Uuid::from_str(&view.parent_view_id)?;
    let lock = self.mutex_folder.load_full().ok_or_else(folder_not_init_error)?;
    {
      let mut folder = lock.write().await;
      move_local_view(
        &mut folder,
        &view_id.to_string(),
        &view.parent_view_id,
        &new_parent_id.to_string(),
        prev_view_id.map(|id| id.to_string()).as_deref(),
        (from_section != to_section).then_some(to_section == Some(ViewSectionPB::Private)),
      )?;
      // Remove the old sidebar entry before inserting the new one, once per parent.
      let parents = if old_parent_id != new_parent_id && folder.get_view(&view.parent_view_id).is_some() {
        vec![old_parent_id, new_parent_id]
      } else {
        vec![new_parent_id]
      };
      notify_parent_view_did_change(workspace_id, &folder, parents);
    }
    // 跨私有↔协作移动会改变归属，登记表必须跟着更新，
    // 否则该视图下次打开仍会沿用旧归属对应的同步配置。
    self.publish_private_views().await;
    Ok(())
  }

  /// Move the view with given id from one position to another position.
  /// The view will be moved to the new position in the same parent view.
  /// The passed in index is the index of the view that displayed in the UI.
  /// We need to convert the index to the real index of the view in the parent view.
  #[tracing::instrument(level = "trace", skip(self), err)]
  pub async fn move_view(&self, view_id: &str, from: usize, to: usize) -> FlowyResult<()> {
    let workspace_id = self.user.workspace_id()?;
    let view = self.get_view_pb(view_id).await?;
    // if the view is locked, the view can't be moved
    if view.is_locked.unwrap_or(false) {
      return Err(FlowyError::view_is_locked());
    }

    if let Some((is_workspace, parent_view_id, child_views)) = self.get_view_relation(view_id).await
    {
      // The display parent view is the view that is displayed in the UI
      let display_views = if is_workspace {
        self
          .get_current_workspace()
          .await?
          .views
          .into_iter()
          .map(|view| view.id)
          .collect::<Vec<_>>()
      } else {
        self
          .get_view_pb(&parent_view_id)
          .await?
          .child_views
          .into_iter()
          .map(|view| view.id)
          .collect::<Vec<_>>()
      };

      if display_views.len() > to {
        let to_view_id = display_views[to].clone();

        // Find the actual index of the view in the parent view
        let actual_from_index = child_views.iter().position(|id| id == view_id);
        let actual_to_index = child_views.iter().position(|id| id == &to_view_id);
        if let (Some(actual_from_index), Some(actual_to_index)) =
          (actual_from_index, actual_to_index)
        {
          if let Some(lock) = self.mutex_folder.load_full() {
            let mut folder = lock.write().await;
            folder.move_view(view_id, actual_from_index as u32, actual_to_index as u32);
            let parent_view_id = Uuid::from_str(&parent_view_id)?;
            notify_parent_view_did_change(workspace_id, &folder, vec![parent_view_id]);
          }
        }
      }
    }
    Ok(())
  }

  /// Return a list of views that belong to the given parent view id.
  #[tracing::instrument(level = "debug", skip(self, parent_view_id), err)]
  pub async fn get_views_belong_to(&self, parent_view_id: &str) -> FlowyResult<Vec<Arc<View>>> {
    match self.mutex_folder.load_full() {
      Some(folder) => Ok(folder.read().await.get_views_belong_to(parent_view_id)),
      None => Ok(Vec::default()),
    }
  }

  /// Return a list of views that belong to the given parent view id, and not
  /// in the trash section.
  pub async fn get_untrashed_views_belong_to(
    &self,
    parent_view_id: &str,
  ) -> FlowyResult<Vec<Arc<View>>> {
    match self.mutex_folder.load_full() {
      Some(folder) => {
        let folder = folder.read().await;
        let views = folder
          .get_views_belong_to(parent_view_id)
          .into_iter()
          .filter(|view| !folder.is_view_in_section(Section::Trash, &view.id))
          .collect();

        Ok(views)
      },
      None => Ok(vec![]),
    }
  }

  pub async fn get_view(&self, view_id: &str) -> FlowyResult<Arc<View>> {
    match self.mutex_folder.load_full() {
      Some(folder) => {
        let folder = folder.read().await;
        Ok(
          folder
            .get_view(view_id)
            .ok_or_else(FlowyError::record_not_found)?,
        )
      },
      None => Err(FlowyError::internal().with_context("The folder is not initialized")),
    }
  }

  /// Update the view with the given params.
  #[tracing::instrument(level = "trace", skip(self), err)]
  pub async fn update_view_with_params(&self, params: UpdateViewParams) -> FlowyResult<()> {
    self
      .update_view(&params.view_id, true, |update| {
        update
          .set_name_if_not_none(params.name)
          .set_desc_if_not_none(params.desc)
          .set_layout_if_not_none(params.layout)
          .set_favorite_if_not_none(params.is_favorite)
          .set_extra_if_not_none(params.extra)
          .done()
      })
      .await
  }

  /// Update the icon of the view with the given params.
  #[tracing::instrument(level = "trace", skip(self), err)]
  pub async fn update_view_icon_with_params(
    &self,
    params: UpdateViewIconParams,
  ) -> FlowyResult<()> {
    self
      .update_view(&params.view_id, true, |update| {
        update.set_icon(params.icon).done()
      })
      .await
  }

  /// Lock the view with the given view id.
  ///
  /// If the view is locked, it cannot be edited.
  #[tracing::instrument(level = "debug", skip(self), err)]
  pub async fn lock_view(&self, view_id: &str) -> FlowyResult<()> {
    self
      .update_view(view_id, false, |update| {
        update.set_page_lock_status(true).done()
      })
      .await
  }

  /// Unlock the view with the given view id.
  #[tracing::instrument(level = "debug", skip(self), err)]
  pub async fn unlock_view(&self, view_id: &str) -> FlowyResult<()> {
    self
      .update_view(view_id, false, |update| {
        update.set_page_lock_status(false).done()
      })
      .await
  }

  /// Duplicate the view with the given view id.
  ///
  /// Including the view data (icon, cover, extra) and the child views.
  #[tracing::instrument(level = "debug", skip(self), err)]
  pub(crate) async fn duplicate_view(
    &self,
    params: DuplicateViewParams,
  ) -> Result<ViewPB, FlowyError> {
    let lock = self
      .mutex_folder
      .load_full()
      .ok_or_else(|| FlowyError::record_not_found().with_context("Can't duplicate the view"))?;
    let folder = lock.read().await;
    let view = folder
      .get_view(&params.view_id)
      .ok_or_else(|| FlowyError::record_not_found().with_context("Can't duplicate the view"))?;

    // Explicitly drop the folder lock to avoid deadlock when following calls contains 'self'
    drop(folder);

    let parent_view_id = params
      .parent_view_id
      .clone()
      .unwrap_or(view.parent_view_id.clone());
    self
      .duplicate_view_with_parent_id(
        &view.id,
        &parent_view_id,
        params.open_after_duplicate,
        params.include_children,
        params.suffix,
        params.sync_after_create,
      )
      .await
  }

  /// Duplicate the view with the given view id and parent view id.
  ///
  /// If the view id is the same as the parent view id, it will return an error.
  /// If the view id is not found, it will return an error.
  pub(crate) async fn duplicate_view_with_parent_id(
    &self,
    view_id: &str,
    parent_view_id: &str,
    open_after_duplicated: bool,
    include_children: bool,
    suffix: Option<String>,
    sync_after_create: bool,
  ) -> Result<ViewPB, FlowyError> {
    if view_id == parent_view_id {
      return Err(FlowyError::new(
        ErrorCode::Internal,
        format!("Can't duplicate the view({}) to itself", view_id),
      ));
    }

    // filter the view ids that in the trash or private section
    let filtered_view_ids = match self.mutex_folder.load_full() {
      None => Vec::default(),
      Some(lock) => {
        let folder = lock.read().await;
        Self::get_view_ids_should_be_filtered(&folder)
      },
    };

    // only apply the `open_after_duplicated` and the `include_children` to the first view
    let mut is_source_view = true;
    let mut new_view_id = String::default();
    // use a stack to duplicate the view and its children
    let mut stack = vec![(view_id.to_string(), parent_view_id.to_string())];
    let mut objects = vec![];
    let suffix = suffix.unwrap_or(" (copy)".to_string());
    let workspace_id = self.user.workspace_id()?;

    let lock = match self.mutex_folder.load_full() {
      None => {
        return Err(
          FlowyError::record_not_found()
            .with_context(format!("Can't duplicate the view({})", view_id)),
        );
      },
      Some(lock) => lock,
    };
    while let Some((current_view_id, current_parent_id)) = stack.pop() {
      let view = lock
        .read()
        .await
        .get_view(&current_view_id)
        .ok_or_else(|| {
          FlowyError::record_not_found()
            .with_context(format!("Can't duplicate the view({})", view_id))
        })?;

      let layout_pb = crate::entities::view_layout_pb_from_view(&view);
      let handler = self.get_handler_for_layout_pb(&layout_pb)?;
      info!(
        "{} duplicate view{}, name:{}, layout:{:?}",
        handler.name(),
        view.id,
        view.name,
        view.layout
      );
      let view_id = Uuid::from_str(&view.id)?;
      let view_data = handler.duplicate_view(&view_id).await?;

      // 所有类型复制产生的主视图都应出现在目标列表顶部。协作空间白板
      // 通常由 Flutter 专用迁移流程创建，私有空间白板则会走这里。
      let index = if is_source_view {
        Some(0)
      } else {
        self
          .get_view_relation(&current_parent_id)
          .await
          .and_then(|(_, _, views)| {
            views
              .iter()
              // `filtered_view_ids` contains trash/private entries that must
              // be skipped, so only visible siblings can determine the index.
              .filter(|id| !filtered_view_ids.contains(id))
              .position(|id| *id == current_view_id)
              .map(|i| i as u32)
          })
      };

      let section = {
        let folder = lock.read().await;
        // 根视图复制到工作区时沿用源视图归属；复制到具体父视图时，
        // 归属由目标父视图决定，避免私有白板复制到私有空间后仍被标为公共。
        let is_private = if current_parent_id == workspace_id.to_string() {
          folder.is_view_in_section(Section::Private, &view.id)
        } else {
          folder.is_view_in_section(Section::Private, &current_parent_id)
        };
        if is_private {
          ViewSectionPB::Private
        } else {
          ViewSectionPB::Public
        }
      };

      let name = if is_source_view {
        format!(
          "{}{}",
          if view.name.is_empty() {
            "Untitled"
          } else {
            view.name.as_str()
          },
          suffix
        )
      } else {
        view.name.clone()
      };

      let parent_view_id = Uuid::from_str(&current_parent_id)?;
      let duplicate_params = CreateViewParams {
        parent_view_id,
        name,
        // Folder/Notebook/Whiteboard are stored internally as Document, but
        // their dedicated handlers are selected from the protobuf layout.
        // Preserve the original layout here so duplicated whiteboards are
        // created by WhiteboardFolderOperationHandler instead of the document
        // handler (which cannot consume whiteboard JSON data).
        layout: layout_pb.clone(),
        initial_data: ViewData::DuplicateData(view_data),
        view_id: gen_view_id(),
        meta: Default::default(),
        set_as_current: is_source_view && open_after_duplicated,
        index,
        section: Some(section),
        extra: view.extra.clone(),
        icon: view.icon.clone(),
      };

      // set the notify_workspace_update to false to avoid multiple notifications
      let (duplicated_view, encoded_collab) = self
        .create_view_with_params(duplicate_params, false)
        .await?;

      if is_source_view {
        new_view_id.clone_from(&duplicated_view.id);
        // 创建流程和云端 folder 合并可能重新计算父子关系；再次以 prev=None
        // 校正首位，确保私有空间白板复制完成后不会落到列表底部。
        if let Some(lock) = self.mutex_folder.load_full() {
          let mut folder = lock.write().await;
          let _ = folder.move_nested_view(
            &duplicated_view.id,
            &current_parent_id,
            None,
          );
        }
      }

      if sync_after_create && should_sync_collab_to_cloud(&layout_pb) {
        if let Some(encoded_collab) = encoded_collab {
          let object_id = Uuid::from_str(&duplicated_view.id)?;
          let collab_type = match duplicated_view.layout {
            ViewLayout::Document => CollabType::Document,
            ViewLayout::Board | ViewLayout::Grid | ViewLayout::Calendar => CollabType::Database,
            ViewLayout::Chat => CollabType::Unknown,
          };
          // don't block the whole import process if the view can't be encoded
          if collab_type != CollabType::Unknown {
            match self.get_folder_collab_params(object_id, collab_type, encoded_collab) {
              Ok(params) => objects.push(params),
              Err(e) => {
                error!("duplicate error {}", e);
              },
            }
          }
        }
      }

      if include_children {
        let child_views = self.get_views_belong_to(&current_view_id).await?;
        // reverse the child views to keep the order
        for child_view in child_views.iter().rev() {
          // skip the view_id should be filtered and the child_view is the duplicated view
          if !filtered_view_ids.contains(&child_view.id) && child_view.layout != ViewLayout::Chat {
            stack.push((child_view.id.clone(), duplicated_view.id.clone()));
          }
        }
      }

      is_source_view = false
    }

    let parent_view_id = Uuid::from_str(parent_view_id)?;

    // Sync the view to the cloud
    if sync_after_create {
      self
        .cloud_service()?
        .batch_create_folder_collab_objects(&workspace_id, objects)
        .await?;
    }

    // notify the update here
    // 【2026-08-17 修复：folder 读锁重入】读锁只用于发通知，用块作用域限定，
    // 必须在调用 get_view_pb() 之前释放 —— 后者内部会再取同一把 folder 读锁，
    // 一旦期间有写者排队（tokio RwLock 写优先）就会三方互等、永久死锁。
    // 详见 get_shared_view_section 处的完整说明。
    {
      let folder = lock.read().await;
      notify_parent_view_did_change(workspace_id, &folder, vec![parent_view_id]);
    }
    let duplicated_view = self.get_view_pb(&new_view_id).await?;

    Ok(duplicated_view)
  }

  #[tracing::instrument(level = "trace", skip(self), err)]
  pub(crate) async fn set_current_view(&self, view_id: String) -> Result<(), FlowyError> {
    if let Some(lock) = self.mutex_folder.load_full() {
      let mut folder = lock.write().await;
      folder.set_current_view(view_id.clone());
      folder.add_recent_view_ids(vec![view_id.clone()]);
    } else {
      return Err(FlowyError::record_not_found());
    }

    // Get the view directly without calling get_current_view to avoid recursion
    let view = self.get_view_pb(&view_id).await.ok();
    if let Some(view) = &view {
      // 🔧 Fix: Use get_handler_for_layout_pb instead of operation_handlers.get
      // This ensures that Whiteboard, Folder, and Notebook views are routed to
      // their correct handlers from extra_handlers
      if let Ok(handle) = self.get_handler_for_layout_pb(&view.layout) {
        info!("Open view: {}-{}", view.name, view.id);
        let view_id = Uuid::from_str(&view.id)?;
        if let Err(err) = handle.open_view(&view_id).await {
          error!("Open view error: {:?}", err);
        }
      }
    }

    let workspace_id = self.user.workspace_id()?;
    let setting = WorkspaceLatestPB {
      workspace_id: workspace_id.to_string(),
      latest_view: view,
    };
    folder_notification_builder(workspace_id, FolderNotification::DidUpdateWorkspaceSetting)
      .payload(setting)
      .send();
    Ok(())
  }

  #[tracing::instrument(level = "trace", skip(self))]
  pub(crate) async fn get_current_view(&self) -> Option<ViewPB> {
    let view_id = {
      let lock = self.mutex_folder.load_full()?;
      let folder = lock.read().await;
      let view = folder.get_current_view()?;
      drop(folder);
      view
    };

    // Try to get the view, but handle the case where it doesn't exist
    match self.get_view_pb(&view_id).await {
      Ok(view) => Some(view),
      Err(err) => {
        // If the current view doesn't exist, try to find any available view
        tracing::warn!(
          "Current view {} not found: {:?}, trying to find alternative view",
          view_id,
          err
        );

        // Get all public views and use the first one as fallback
        if let Ok(public_views) = self.get_workspace_public_views().await {
          if let Some(first_view) = public_views.first() {
            info!(
              "Using fallback view: {} ({})",
              first_view.name, first_view.id
            );
            // Just return the fallback view without setting it as current to avoid recursion
            return Some(first_view.clone());
          }
        }

        // If no public views are available, return None
        tracing::warn!("No alternative views found, returning None");
        None
      },
    }
  }

  /// Toggles the favorite status of a view identified by `view_id`If the view is not a favorite, it will be added to the favorites list; otherwise, it will be removed from the list.
  #[tracing::instrument(level = "debug", skip(self), err)]
  pub async fn toggle_favorites(&self, view_id: &str) -> FlowyResult<()> {
    if let Some(lock) = self.mutex_folder.load_full() {
      let mut folder = lock.write().await;
      if let Some(old_view) = folder.get_view(view_id) {
        if old_view.is_favorite {
          folder.delete_favorite_view_ids(vec![view_id.to_string()]);
        } else {
          folder.add_favorite_view_ids(vec![view_id.to_string()]);
        }
      }
    }
    self.send_toggle_favorite_notification(view_id).await;
    Ok(())
  }

  /// Add the view to the recent view list / history.
  #[tracing::instrument(level = "debug", skip(self), err)]
  pub async fn add_recent_views(&self, view_ids: Vec<String>) -> FlowyResult<()> {
    if let Some(lock) = self.mutex_folder.load_full() {
      let mut folder = lock.write().await;
      folder.add_recent_view_ids(view_ids);
    }
    self.send_update_recent_views_notification().await;
    Ok(())
  }

  /// Add the view to the recent view list / history.
  #[tracing::instrument(level = "debug", skip(self), err)]
  pub async fn remove_recent_views(&self, view_ids: Vec<String>) -> FlowyResult<()> {
    if let Some(lock) = self.mutex_folder.load_full() {
      let mut folder = lock.write().await;
      folder.delete_recent_view_ids(view_ids);
    }
    self.send_update_recent_views_notification().await;
    Ok(())
  }

  /// Share the page with a user (member or guest).
  pub async fn share_page_with_user(
    &self,
    params: ShareViewWithGuestRequest,
  ) -> Result<(), FlowyError> {
    let workspace_id = self.user.workspace_id()?;
    let view_id = params.view_id;

    self
      .cloud_service()?
      .share_page_with_user(&workspace_id, params)
      .await?;

    let cloud_workspace_id = workspace_id;
    let cloud_page_id = view_id;
    let user = self.user.clone();
    let cloud_service = self.cloud_service.clone();
    tokio::spawn(async move {
      if let Some(cloud_service) = cloud_service.upgrade() {
        if let Ok(details) = cloud_service
          .get_shared_page_details(&cloud_workspace_id, &cloud_page_id)
          .await
        {
          if let Ok(uid) = user.user_id() {
            if let Ok(mut conn) = user.sqlite_connection(uid) {
              let shared_users = details
                .shared_with
                .iter()
                .enumerate()
                .map(|(order, user)| {
                  WorkspaceSharedUserTable::new(
                    cloud_workspace_id.to_string(),
                    cloud_page_id.to_string(),
                    user.email.clone(),
                    user.name.clone(),
                    user.avatar_url.clone().unwrap_or_default(),
                    user.role.clone() as i32,
                    user.access_level as i32,
                    order as i32,
                    user
                      .user_id
                      .as_ref()
                      .map(|id| id.to_string())
                      .unwrap_or_default(),
                  )
                })
                .collect::<Vec<_>>();

              let _ = replace_all_workspace_shared_users(
                &mut conn,
                &cloud_workspace_id.to_string(),
                &cloud_page_id.to_string(),
                &shared_users,
              );

              // Notify UI to refresh the shared page details
              folder_notification_builder(
                cloud_page_id.to_string(),
                FolderNotification::DidUpdateSharedUsers,
              )
              .payload(RepeatedSharedUserPB {
                items: details
                  .shared_with
                  .into_iter()
                  .map(|user| user.into())
                  .collect(),
              })
              .send();
            }
          }
        }
      }
    });

    Ok(())
  }

  /// Revoke the shared page access of a user (member or guest).
  pub async fn revoke_shared_page_access(
    &self,
    page_id: &Uuid,
    params: RevokeSharedViewAccessRequest,
  ) -> Result<(), FlowyError> {
    let workspace_id = self.user.workspace_id()?;
    let emails_to_revoke = params.emails.clone();

    self
      .cloud_service()?
      .revoke_shared_page_access(&workspace_id, page_id, params)
      .await?;

    let uid = self.user.user_id()?;
    let mut conn = self.user.sqlite_connection(uid)?;

    for email in emails_to_revoke {
      let _ = delete_workspace_shared_user(
        &mut conn,
        &workspace_id.to_string(),
        &page_id.to_string(),
        &email,
      );
    }

    if let Ok(updated_shared_users) = select_all_workspace_shared_users(
      self.user.sqlite_connection(uid)?,
      &workspace_id.to_string(),
      &page_id.to_string(),
    ) {
      let updated_users_pb: Vec<SharedUserPB> = updated_shared_users
        .into_iter()
        .map(|user| user.into())
        .collect();

      // Notify UI to refresh the shared page details
      folder_notification_builder(
        page_id.to_string(),
        FolderNotification::DidUpdateSharedUsers,
      )
      .payload(RepeatedSharedUserPB {
        items: updated_users_pb,
      })
      .send();
    }

    Ok(())
  }

  /// Get the shared page details.
  pub async fn get_shared_page_details(
    &self,
    page_id: &Uuid,
  ) -> Result<SharedViewDetails, FlowyError> {
    let workspace_id = self.user.workspace_id()?;
    let uid = self.user.user_id()?;
    let conn = self.user.sqlite_connection(uid)?;

    let mut local_shared_details = None;

    // 1. Get the data from the local database first
    if let Ok(shared_details) =
      select_all_workspace_shared_users(conn, &workspace_id.to_string(), &page_id.to_string())
    {
      let shared_with = shared_details
        .into_iter()
        .map(|user| SharedUser {
          view_id: *page_id,
          email: user.email,
          name: user.name,
          access_level: AFAccessLevel::from(AFAccessLevelPB::from(user.access_level)),
          role: AFRole::from(AFRolePB::from(user.role)),
          avatar_url: if user.avatar_url.is_empty() {
            None
          } else {
            Some(user.avatar_url)
          },
          pending_invitation: false,
          user_id: if user.user_id.is_empty() {
            None
          } else {
            Some(user.user_id)
          },
        })
        .collect();

      local_shared_details = Some(SharedViewDetails {
        view_id: *page_id,
        shared_with,
      });
    }

    // 2. Fetch the data from the cloud service and persist to the local database
    let cloud_workspace_id = workspace_id;
    let cloud_page_id = *page_id;
    let user = self.user.clone();
    let cloud_service = self.cloud_service.clone();
    tokio::spawn(async move {
      if let Some(cloud_service) = cloud_service.upgrade() {
        if let Ok(details) = cloud_service
          .get_shared_page_details(&cloud_workspace_id, &cloud_page_id)
          .await
        {
          if let Ok(mut conn) = user.sqlite_connection(uid) {
            let shared_users = details
              .shared_with
              .iter()
              .enumerate()
              .map(|(order, user)| {
                WorkspaceSharedUserTable::new(
                  cloud_workspace_id.to_string(),
                  cloud_page_id.to_string(),
                  user.email.clone(),
                  user.name.clone(),
                  user.avatar_url.clone().unwrap_or_default(),
                  user.role.clone() as i32,
                  user.access_level as i32,
                  order as i32,
                  user
                    .user_id
                    .as_ref()
                    .map(|id| id.to_string())
                    .unwrap_or_default(),
                )
              })
              .collect::<Vec<_>>();

            let _ = replace_all_workspace_shared_users(
              &mut conn,
              &cloud_workspace_id.to_string(),
              &cloud_page_id.to_string(),
              &shared_users,
            );

            // Notify UI to refresh the shared page details
            folder_notification_builder(
              cloud_page_id.to_string(),
              FolderNotification::DidUpdateSharedUsers,
            )
            .payload(RepeatedSharedUserPB {
              items: details
                .shared_with
                .into_iter()
                .map(|user| user.into())
                .collect(),
            })
            .send();
          }
        }
      }
    });

    if let Some(local_shared_details) = local_shared_details {
      Ok(local_shared_details)
    } else {
      Err(FlowyError::new(
        ErrorCode::Internal,
        "Failed to get shared page details".to_string(),
      ))
    }
  }

  /// Publishes a view identified by the given `view_id`.
  ///
  /// If `publish_name` is `None`, a default name will be generated using the view name and view id.
  #[tracing::instrument(level = "debug", skip(self), err)]
  pub async fn publish_view(
    &self,
    view_id: &str,
    publish_name: Option<String>,
    selected_view_ids: Option<Vec<String>>,
  ) -> FlowyResult<()> {
    let view = {
      let lock = match self.mutex_folder.load_full() {
        None => {
          return Err(
            FlowyError::record_not_found()
              .with_context(format!("Can't find the view with ID: {}", view_id)),
          );
        },
        Some(lock) => lock,
      };
      let read_guard = lock.read().await;
      read_guard.get_view(view_id).ok_or_else(|| {
        FlowyError::record_not_found()
          .with_context(format!("Can't find the view with ID: {}", view_id))
      })?
    };

    if view.layout == ViewLayout::Chat {
      return Err(FlowyError::new(
        ErrorCode::NotSupportYet,
        "The chat view is not supported to publish.".to_string(),
      ));
    }

    let mut payload = self
      .get_publish_payload(&Uuid::from_str(view_id)?, publish_name, view.layout.clone())
      .await?;
    if let (PublishPayload::Database(database), Some(selected)) = (&mut payload, selected_view_ids) {
      database.data.visible_database_view_ids = selected;
    }

    let workspace_id = self.user.workspace_id()?;
    self
      .cloud_service()?
      .publish_view(&workspace_id, vec![payload])
      .await?;
    Ok(())
  }

  /// Unpublish the view with the given view id.
  #[tracing::instrument(level = "debug", skip(self), err)]
  pub async fn unpublish_views(&self, view_ids: Vec<Uuid>) -> FlowyResult<()> {
    let workspace_id = self.user.workspace_id()?;
    self
      .cloud_service()?
      .unpublish_views(&workspace_id, view_ids)
      .await?;
    Ok(())
  }

  /// Get the publish info of the view with the given view id.
  /// The publish info contains the namespace and publish_name of the view.
  #[tracing::instrument(level = "debug", skip(self))]
  pub async fn get_publish_info(&self, view_id: &Uuid) -> FlowyResult<PublishInfo> {
    let publish_info = self.cloud_service()?.get_publish_info(view_id).await?;
    Ok(publish_info)
  }

  /// Sets the publish name of the view with the given view id.
  #[tracing::instrument(level = "debug", skip(self))]
  pub async fn set_publish_name(&self, view_id: Uuid, new_name: String) -> FlowyResult<()> {
    let workspace_id = self.user.workspace_id()?;
    self
      .cloud_service()?
      .set_publish_name(&workspace_id, view_id, new_name)
      .await?;
    Ok(())
  }

  /// Get the namespace of the current workspace.
  /// The namespace is used to generate the URL of the published view.
  #[tracing::instrument(level = "debug", skip(self), err)]
  pub async fn set_publish_namespace(&self, new_namespace: String) -> FlowyResult<()> {
    let workspace_id = self.user.workspace_id()?;
    self
      .cloud_service()?
      .set_publish_namespace(&workspace_id, new_namespace)
      .await?;
    Ok(())
  }

  /// Get the namespace of the current workspace.
  #[tracing::instrument(level = "debug", skip(self), err)]
  pub async fn get_publish_namespace(&self) -> FlowyResult<String> {
    let workspace_id = self.user.workspace_id()?;
    let namespace = self
      .cloud_service()?
      .get_publish_namespace(&workspace_id)
      .await?;
    Ok(namespace)
  }

  /// List all published views of the current workspace.
  #[tracing::instrument(level = "debug", skip(self), err)]
  pub async fn list_published_views(&self) -> FlowyResult<Vec<PublishInfoView>> {
    let workspace_id = self.user.workspace_id()?;
    let published_views = self
      .cloud_service()?
      .list_published_views(&workspace_id)
      .await?;
    Ok(published_views)
  }

  /// List all published views (not limited to current workspace)
  /// Used for sidebar to display all published documents
  #[tracing::instrument(level = "debug", skip(self), err)]
  pub async fn list_all_published_views(&self) -> FlowyResult<ListAllPublishedCollabResponse> {
    let response = self.cloud_service()?.list_all_published_views().await?;
    Ok(response)
  }

  #[tracing::instrument(level = "debug", skip(self), err)]
  pub async fn get_default_published_view_info(&self) -> FlowyResult<PublishInfo> {
    let workspace_id = self.user.workspace_id()?;
    let default_published_view_info = self
      .cloud_service()?
      .get_default_published_view_info(&workspace_id)
      .await?;
    Ok(default_published_view_info)
  }

  #[tracing::instrument(level = "debug", skip(self), err)]
  pub async fn set_default_published_view(&self, view_id: uuid::Uuid) -> FlowyResult<()> {
    let workspace_id = self.user.workspace_id()?;
    self
      .cloud_service()?
      .set_default_published_view(&workspace_id, view_id)
      .await?;
    Ok(())
  }

  #[tracing::instrument(level = "debug", skip(self), err)]
  pub async fn remove_default_published_view(&self) -> FlowyResult<()> {
    let workspace_id = self.user.workspace_id()?;
    self
      .cloud_service()?
      .remove_default_published_view(&workspace_id)
      .await?;
    Ok(())
  }

  async fn build_publish_views(&self, view_id: &str) -> Option<PublishViewInfo> {
    let view_pb = self.get_view_pb(view_id).await.ok()?;

    let mut child_views_futures = vec![];

    for child in &view_pb.child_views {
      let future = self.build_publish_views(&child.id);
      child_views_futures.push(future);
    }

    let child_views = future::join_all(child_views_futures)
      .await
      .into_iter()
      .flatten()
      .collect::<Vec<PublishViewInfo>>();

    let view_child_views = if child_views.is_empty() {
      None
    } else {
      Some(child_views)
    };

    let view = view_pb_to_publish_view(&view_pb);

    let view = PublishViewInfo {
      child_views: view_child_views,
      ..view
    };

    Some(view)
  }

  async fn get_publish_payload(
    &self,
    view_id: &Uuid,
    publish_name: Option<String>,
    layout: ViewLayout,
  ) -> FlowyResult<PublishPayload> {
    let handler = self.get_handler(&layout)?;
    let encoded_collab_wrapper: GatherEncodedCollab = handler
      .gather_publish_encode_collab(&self.user, view_id)
      .await?;

    let view_str_id = view_id.to_string();
    let view = self.get_view_pb(&view_str_id).await?;

    let publish_name = publish_name.unwrap_or_else(|| generate_publish_name(&view.id, &view.name));

    let child_views = self
      .build_publish_views(&view_str_id)
      .await
      .and_then(|v| v.child_views)
      .unwrap_or_default();

    let ancestor_views = self
      .get_view_ancestors_pb(&view_str_id)
      .await?
      .iter()
      .map(view_pb_to_publish_view)
      .collect::<Vec<PublishViewInfo>>();

    let metadata = PublishViewMetaData {
      view: view_pb_to_publish_view(&view),
      child_views,
      ancestor_views,
    };
    let meta = PublishViewMeta {
      view_id: view.id.clone(),
      publish_name,
      metadata,
    };

    let payload = match encoded_collab_wrapper {
      GatherEncodedCollab::Database(v) => {
        let database_collab = v.database_encoded_collab.doc_state.to_vec();
        let database_relations = v.database_relations;
        let database_row_collabs = v
        .database_row_encoded_collabs
        .into_iter()
        .map(|v| (v.0, v.1.doc_state.to_vec())) // Convert to HashMap
        .collect::<HashMap<String, Vec<u8>>>();
        let database_row_document_collabs = v
          .database_row_document_encoded_collabs
          .into_iter()
          .map(|v| (v.0, v.1.doc_state.to_vec())) // Convert to HashMap
          .collect::<HashMap<String, Vec<u8>>>();

        let data = PublishDatabaseData {
          database_collab,
          database_row_collabs,
          database_relations,
          database_row_document_collabs,
          ..Default::default()
        };
        PublishPayload::Database(PublishDatabasePayload { meta, data })
      },
      GatherEncodedCollab::Document(v) => {
        let data = v.doc_state.to_vec();
        PublishPayload::Document(PublishDocumentPayload { meta, data })
      },
      GatherEncodedCollab::Unknown => PublishPayload::Unknown,
    };

    Ok(payload)
  }

  // Used by toggle_favorites to send notification to frontend, after the favorite status of view has been changed.It sends two distinct notifications: one to correctly update the concerned view's is_favorite status, and another to update the list of favorites that is to be displayed.
  async fn send_toggle_favorite_notification(&self, view_id: &str) {
    if let Ok(view) = self.get_view_pb(view_id).await {
      let notification_type = if view.is_favorite {
        FolderNotification::DidFavoriteView
      } else {
        FolderNotification::DidUnfavoriteView
      };
      folder_notification_builder("favorite", notification_type)
        .payload(RepeatedViewPB {
          items: vec![view.clone()],
        })
        .send();

      folder_notification_builder(&view.id, FolderNotification::DidUpdateView)
        .payload(view)
        .send()
    }
  }

  async fn send_update_recent_views_notification(&self) {
    let recent_views = self.get_my_recent_sections().await;
    folder_notification_builder("recent_views", FolderNotification::DidUpdateRecentViews)
      .payload(RepeatedViewIdPB {
        items: recent_views.into_iter().map(|item| item.id).collect(),
      })
      .send();
  }

  #[tracing::instrument(level = "trace", skip(self))]
  pub(crate) async fn get_all_favorites(&self) -> Vec<SectionItem> {
    self.get_sections(Section::Favorite).await
  }

  pub async fn get_all_views(&self) -> FlowyResult<Vec<Arc<View>>> {
    let lock = self
      .mutex_folder
      .load_full()
      .ok_or_else(folder_not_init_error)?;
    let views = lock
      .read()
      .await
      .get_all_views()
      .into_iter()
      .collect::<Vec<_>>();
    Ok(views)
  }

  #[tracing::instrument(level = "debug", skip(self))]
  pub(crate) async fn get_my_recent_sections(&self) -> Vec<SectionItem> {
    self.get_sections(Section::Recent).await
  }

  #[tracing::instrument(level = "trace", skip(self))]
  pub(crate) async fn get_my_trash_info(&self) -> Vec<TrashInfo> {
    match self.mutex_folder.load_full() {
      None => Vec::default(),
      Some(folder) => folder.read().await.get_my_trash_info(),
    }
  }

  #[tracing::instrument(level = "trace", skip(self))]
  pub(crate) async fn restore_all_trash(&self) {
    if let Some(lock) = self.mutex_folder.load_full() {
      let mut folder = lock.write().await;

      // Save favorite status and IDs before removing from trash
      let trash_ids = folder.get_my_trash_info();
      let items_to_restore: Vec<(String, bool)> = trash_ids
        .iter()
        .filter_map(|trash| {
          folder
            .get_view(&trash.id)
            .map(|v| (trash.id.clone(), v.is_favorite))
        })
        .collect();

      // Remove all from trash
      folder.remove_all_my_trash_sections();

      // Re-add favorited views
      let favorited_ids: Vec<String> = items_to_restore
        .iter()
        .filter(|(_, was_favorite)| *was_favorite)
        .map(|(id, _)| id.clone())
        .collect();
      if !favorited_ids.is_empty() {
        folder.add_favorite_view_ids(favorited_ids);
      }

      drop(folder);

      // Send DidRestoreView for each restored view
      for (trash_id, was_favorite) in &items_to_restore {
        if let Ok(view_pb) = self.get_view_pb(trash_id).await {
          folder_notification_builder("favorite", FolderNotification::DidRestoreView)
            .payload(view_pb)
            .send();

          if *was_favorite {
            if let Ok(view_pb) = self.get_view_pb(trash_id).await {
              folder_notification_builder("favorite", FolderNotification::DidFavoriteView)
                .payload(RepeatedViewPB {
                  items: vec![view_pb],
                })
                .send();
            }
          }
        }
      }

      folder_notification_builder("trash", FolderNotification::DidUpdateTrash)
        .payload(RepeatedTrashPB { items: vec![] })
        .send();
    }
  }

  #[tracing::instrument(level = "trace", skip(self))]
  pub(crate) async fn restore_trash(&self, trash_id: &str) {
    if let Some(lock) = self.mutex_folder.load_full() {
      let mut folder = lock.write().await;

      let was_favorite_key = format!("trash_fav_{}", trash_id);
      let was_favorite = self
        .store_preferences
        .get_bool_or_default(&was_favorite_key);

      folder.delete_trash_view_ids(vec![trash_id.to_string()]);

      if was_favorite {
        folder.add_favorite_view_ids(vec![trash_id.to_string()]);
      }

      drop(folder);

      let _ = self.store_preferences.remove(&was_favorite_key);

      if let Ok(view_pb) = self.get_view_pb(trash_id).await {
        folder_notification_builder("favorite", FolderNotification::DidRestoreView)
          .payload(view_pb)
          .send();

        if was_favorite {
          if let Ok(view_pb) = self.get_view_pb(trash_id).await {
            folder_notification_builder("favorite", FolderNotification::DidFavoriteView)
              .payload(RepeatedViewPB {
                items: vec![view_pb],
              })
              .send();
          }
        }
      }
    }
  }

  /// Delete all the trash permanently.
  #[tracing::instrument(level = "trace", skip(self))]
  pub(crate) async fn delete_my_trash(&self) {
    if let Some(lock) = self.mutex_folder.load_full() {
      let deleted_trash = lock.read().await.get_my_trash_info();

      // Explicitly drop the folder lock to avoid deadlock when following calls contains 'self'
      drop(lock);

      for trash in deleted_trash {
        let _ = self.delete_trash(&trash.id).await;
      }
      folder_notification_builder("trash", FolderNotification::DidUpdateTrash)
        .payload(RepeatedTrashPB { items: vec![] })
        .send();
    }
  }

  /// Delete the trash permanently.
  /// Delete the view will delete all the resources that the view holds. For example, if the view
  /// is a database view. Then the database will be deleted as well.
  #[tracing::instrument(level = "debug", skip(self, view_id), err)]
  pub async fn delete_trash(&self, view_id: &str) -> FlowyResult<()> {
    if let Some(lock) = self.mutex_folder.load_full() {
      let view = {
        let mut folder = lock.write().await;
        let view = folder.get_view(view_id);
        folder.delete_trash_view_ids(vec![view_id.to_string()]);
        folder.delete_views(vec![view_id]);
        view
      };

      if let Some(view) = view {
        let view_id = Uuid::from_str(view_id)?;
        let layout_pb = crate::entities::view_layout_pb_from_view(&view);
        if let Ok(handler) = self.get_handler_for_layout_pb(&layout_pb) {
          handler.delete_view(&view_id).await?;
        }
      }
    }
    let _ = self
      .store_preferences
      .remove(&format!("trash_fav_{}", view_id));
    Ok(())
  }

  /// Imports a single file to the folder and returns the encoded collab for immediate cloud sync.
  #[allow(clippy::type_complexity)]
  #[instrument(level = "debug", skip_all, err)]
  pub(crate) async fn import_single_file(
    &self,
    parent_view_id: Uuid,
    import_data: ImportItem,
  ) -> FlowyResult<(View, Vec<(String, CollabType, EncodedCollab)>)> {
    let handler = self.get_handler(&import_data.view_layout)?;
    let view_id = gen_view_id();
    let uid = self.user.user_id()?;
    let mut encoded_collab = vec![];

    info!("import single file from:{}", import_data.data);
    match import_data.data {
      ImportData::FilePath { file_path } => {
        handler
          .import_from_file_path(&view_id.to_string(), &import_data.name, file_path)
          .await?;
      },
      ImportData::Bytes { bytes } => {
        encoded_collab = handler
          .import_from_bytes(
            uid,
            &view_id,
            &import_data.name,
            import_data.import_type,
            bytes,
          )
          .await?;
      },
    }

    let params = CreateViewParams {
      parent_view_id,
      name: import_data.name,
      layout: import_data.view_layout.clone().into(),
      initial_data: ViewData::Empty,
      view_id,
      meta: Default::default(),
      set_as_current: false,
      index: Some(0),
      section: None,
      extra: None,
      icon: None,
    };

    let view = create_view(self.user.user_id()?, params, import_data.view_layout);

    // Insert the new view into the folder at the beginning (index 0)
    if let Some(lock) = self.mutex_folder.load_full() {
      let mut folder = lock.write().await;
      folder.insert_view(view.clone(), Some(0));
    }

    Ok((view, encoded_collab))
  }

  pub(crate) async fn import_zip_file(&self, zip_file_path: &str) -> FlowyResult<String> {
    let workspace_id = self.user.workspace_id()?;
    self.cloud_service()?.import_zip(&workspace_id, zip_file_path).await
  }

  pub(crate) async fn get_import_status(&self, task_id: &str) -> FlowyResult<ImportTaskDetail> {
    self.cloud_service()?.get_import_status(task_id).await
  }

  /// Import function to handle the import of data.
  pub(crate) async fn import(&self, import_data: ImportParams) -> FlowyResult<RepeatedViewPB> {
    let workspace_id = self.user.workspace_id()?;
    let mut objects = vec![];
    let mut views = vec![];
    for data in import_data.items {
      // Import a single file and get the view and encoded collab data
      let (view, encoded_collabs) = self
        .import_single_file(import_data.parent_view_id, data)
        .await?;
      views.push(view_pb_without_child_views(view));

      for (object_id, collab_type, encode_collab) in encoded_collabs {
        if let Ok(object_id) = Uuid::from_str(&object_id) {
          match self.get_folder_collab_params(object_id, collab_type, encode_collab) {
            Ok(params) => objects.push(params),
            Err(e) => {
              error!("import error {}", e);
            },
          }
        }
      }
    }

    info!("Syncing the imported {} collab to the cloud", objects.len());
    self
      .cloud_service()?
      .batch_create_folder_collab_objects(&workspace_id, objects)
      .await?;

    // Notify that the parent view has changed
    if let Some(lock) = self.mutex_folder.load_full() {
      let folder = lock.read().await;
      notify_parent_view_did_change(workspace_id, &folder, vec![import_data.parent_view_id]);
    }

    Ok(RepeatedViewPB { items: views })
  }

  /// Update the view with the provided view_id using the specified function.
  ///
  /// If the check_locked is true, it will check the lock status of the view. If the view is locked,
  /// it will return an error.
  async fn update_view<F>(&self, view_id: &str, check_locked: bool, f: F) -> FlowyResult<()>
  where
    F: FnOnce(ViewUpdate) -> Option<View>,
  {
    let workspace_id = self.user.workspace_id()?;
    let value = match self.mutex_folder.load_full() {
      None => None,
      Some(lock) => {
        let mut folder = lock.write().await;
        let old_view = folder.get_view(view_id);

        // Check if the view is locked
        if check_locked && old_view.as_ref().and_then(|v| v.is_locked).unwrap_or(false) {
          return Err(FlowyError::view_is_locked());
        }

        let new_view = folder.update_view(view_id, f);

        Some((old_view, new_view))
      },
    };

    if let Some((Some(old_view), Some(new_view))) = value {
      let layout_pb = crate::entities::view_layout_pb_from_view(&old_view);
      if let Ok(handler) = self.get_handler_for_layout_pb(&layout_pb) {
        handler.did_update_view(&old_view, &new_view).await?;
      }
    }

    if let Ok(view_pb) = self.get_view_pb(view_id).await {
      folder_notification_builder(&view_pb.id, FolderNotification::DidUpdateView)
        .payload(view_pb)
        .send();

      if let Some(lock) = self.mutex_folder.load_full() {
        let folder = lock.read().await;
        notify_did_update_workspace(&workspace_id, &folder);
      }
    }

    Ok(())
  }

  /// Returns a handler that implements the [FolderOperationHandler] trait
  fn get_handler(&self, view_layout: &ViewLayout) -> FlowyResult<Arc<dyn FolderOperationHandler>> {
    match self.operation_handlers.get(view_layout) {
      None => Err(FlowyError::internal().with_context(format!(
        "Get data processor failed. Unknown layout type: {:?}",
        view_layout
      ))),
      Some(processor) => Ok(processor.clone()),
    }
  }

  fn get_handler_for_layout_pb(
    &self,
    layout_pb: &ViewLayoutPB,
  ) -> FlowyResult<Arc<dyn FolderOperationHandler>> {
    // Special handling for Whiteboard, Folder, and Notebook types
    // These types are mapped to ViewLayout::Document in the conversion, but we want to find
    // their dedicated handlers by checking extra_handlers
    // Note: Folder and Notebook views reuse DocumentFolderOperationHandler (just different icons in UI)
    if matches!(
      layout_pb,
      ViewLayoutPB::Whiteboard | ViewLayoutPB::Folder | ViewLayoutPB::Notebook
    ) {
      // Determine the target handler name
      let target_handler_name = match layout_pb {
        ViewLayoutPB::Whiteboard => "WhiteboardFolderOperationHandler",
        // Folder and Notebook views reuse Document handler - only icons differ in UI
        ViewLayoutPB::Folder => "DocumentFolderOperationHandler",
        ViewLayoutPB::Notebook => "DocumentFolderOperationHandler",
        _ => unreachable!(),
      };

      // Search in extra_handlers first
      {
        let extra_handlers_guard = self.extra_handlers.read();
        for handler in extra_handlers_guard.iter() {
          if handler.name() == target_handler_name {
            return Ok(handler.clone());
          }
        }
      }

      // If not found in extra_handlers, try operation_handlers (for Document handler)
      if matches!(layout_pb, ViewLayoutPB::Folder | ViewLayoutPB::Notebook) {
        if let Some(handler) = self.operation_handlers.get(&ViewLayout::Document) {
          return Ok(handler.clone());
        }
      }

      // If no dedicated handler found, log a warning and fall back to Document handler
      tracing::warn!(
        "[FolderManager] No dedicated handler found for {:?}, falling back to Document handler",
        layout_pb
      );
    }

    let view_layout: ViewLayout = layout_pb.clone().into();
    self.get_handler(&view_layout)
  }

  pub(crate) fn get_folder_collab_params(
    &self,
    object_id: Uuid,
    collab_type: CollabType,
    encoded_collab: EncodedCollab,
  ) -> FlowyResult<FolderCollabParams> {
    // Try to encode the collaboration data to bytes
    let encoded_collab_v1: Result<Vec<u8>, FlowyError> =
      encoded_collab.encode_to_bytes().map_err(internal_error);
    encoded_collab_v1.map(|encoded_collab_v1| FolderCollabParams {
      object_id,
      encoded_collab_v1,
      collab_type,
    })
  }

  /// Returns the relation of the view. The relation is a tuple of (is_workspace, parent_view_id,
  /// child_view_ids). If the view is a workspace, then the parent_view_id is the workspace id.
  /// Otherwise, the parent_view_id is the parent view id of the view. The child_view_ids is the
  /// child view ids of the view.
  async fn get_view_relation(&self, view_id: &str) -> Option<(bool, String, Vec<String>)> {
    let workspace_id = self.user.workspace_id().ok()?;
    let lock = self.mutex_folder.load_full()?;
    let folder = lock.read().await;
    let view = folder.get_view(view_id)?;
    match folder.get_view(&view.parent_view_id) {
      None => folder
        .get_workspace_info(&workspace_id.to_string())
        .map(|workspace| {
          (
            true,
            workspace.id,
            workspace
              .child_views
              .items
              .into_iter()
              .map(|view| view.id)
              .collect::<Vec<String>>(),
          )
        }),
      Some(parent_view) => Some((
        false,
        parent_view.id.clone(),
        parent_view
          .children
          .items
          .clone()
          .into_iter()
          .map(|view| view.id)
          .collect::<Vec<String>>(),
      )),
    }
  }

  pub async fn get_folder_snapshots(
    &self,
    workspace_id: &str,
    limit: usize,
  ) -> FlowyResult<Vec<FolderSnapshotPB>> {
    let snapshots = self
      .cloud_service()?
      .get_folder_snapshots(workspace_id, limit)
      .await?
      .into_iter()
      .map(|snapshot| FolderSnapshotPB {
        snapshot_id: snapshot.snapshot_id,
        snapshot_desc: "".to_string(),
        created_at: snapshot.created_at,
        data: snapshot.data,
      })
      .collect::<Vec<_>>();

    Ok(snapshots)
  }

  pub async fn set_views_visibility(&self, view_ids: Vec<String>, is_public: bool) {
    if let Some(lock) = self.mutex_folder.load_full() {
      let mut folder = lock.write().await;
      if is_public {
        folder.delete_private_view_ids(view_ids);
      } else {
        folder.add_private_view_ids(view_ids);
      }
    }
  }

  /// 把当前私有空间的视图集合发布到共享登记表。
  ///
  /// folder 是这份信息的唯一来源，而创建同步插件的 ServerProvider 拿不到 folder
  /// （反向注入会与 folder manager 对 server provider 的依赖成环），故用登记表转交。
  ///
  /// 需要在 folder 装载完成、以及任何改动私有区的操作之后调用；漏调的后果是该视图
  /// 暂时按非私有处理 —— 只是失去静默推送优化，不会误伤协作内容，也不会丢数据。
  pub(crate) async fn publish_private_views(&self) {
    if let Some(lock) = self.mutex_folder.load_full() {
      let folder = lock.read().await;
      let ids: std::collections::HashSet<String> = folder
        .get_my_private_sections()
        .into_iter()
        .map(|section| section.id)
        .collect();
      let count = ids.len();
      self.private_views.replace(ids);
      tracing::debug!("[私有登记表] 已发布 {} 个私有视图", count);
    }
  }

  /// Clean up duplicate private view IDs and invalid views
  pub async fn cleanup_duplicate_private_views(&self) -> FlowyResult<usize> {
    let workspace_id = self.user.workspace_id()?;
    let mut cleaned_count = 0;

    if let Some(lock) = self.mutex_folder.load_full() {
      let mut folder = lock.write().await;

      // Get all private view IDs
      let private_view_ids = folder
        .get_my_private_sections()
        .into_iter()
        .map(|section| section.id)
        .collect::<Vec<String>>();

      // Get all actual views that exist in the workspace
      let existing_views = folder.get_views_belong_to(&workspace_id.to_string());
      let existing_view_ids: std::collections::HashSet<String> =
        existing_views.iter().map(|view| view.id.clone()).collect();

      // Find duplicate and invalid private view IDs
      let mut seen_ids = std::collections::HashSet::new();
      let mut valid_private_view_ids = Vec::new();

      for view_id in private_view_ids {
        // Skip if already seen (duplicate)
        if seen_ids.contains(&view_id) {
          cleaned_count += 1;
          info!("Found duplicate private view ID: {}", view_id);
          continue;
        }

        // Skip if view doesn't actually exist
        if !existing_view_ids.contains(&view_id) {
          cleaned_count += 1;
          info!("Found orphaned private view ID: {}", view_id);
          continue;
        }

        seen_ids.insert(view_id.clone());
        valid_private_view_ids.push(view_id);
      }

      // Clear all private view IDs and re-add only the valid ones
      if cleaned_count > 0 {
        // First get all private section IDs
        let private_section_ids: Vec<String> = folder
          .get_my_private_sections()
          .into_iter()
          .map(|section| section.id)
          .collect();

        // Then remove all private view IDs
        folder.delete_private_view_ids(private_section_ids);

        // Then add back only the valid ones
        if !valid_private_view_ids.is_empty() {
          folder.add_private_view_ids(valid_private_view_ids);
        }

        // Notify workspace update
        notify_did_update_workspace(&workspace_id, &folder);

        info!(
          "Cleaned up {} duplicate/invalid private view entries",
          cleaned_count
        );
      }
    }

    Ok(cleaned_count)
  }

  /// Only support getting the Favorite and Recent sections.
  async fn get_sections(&self, section_type: Section) -> Vec<SectionItem> {
    match self.mutex_folder.load_full() {
      None => Vec::default(),
      Some(lock) => {
        let folder = lock.read().await;
        let views = match section_type {
          Section::Favorite => folder.get_my_favorite_sections(),
          Section::Recent => folder.get_my_recent_sections(),
          _ => vec![],
        };
        let view_ids_should_be_filtered = Self::get_view_ids_should_be_filtered(&folder);
        views
          .into_iter()
          .filter(|view| !view_ids_should_be_filtered.contains(&view.id))
          .collect()
      },
    }
  }

  /// Get all the view that are in the trash, including the child views of the child views.
  /// For example, if A view which is in the trash has a child view B, this function will return
  /// both A and B.
  fn get_all_trash_ids(folder: &Folder) -> Vec<String> {
    let trash_ids = folder
      .get_all_trash_sections()
      .into_iter()
      .map(|trash| trash.id)
      .collect::<Vec<String>>();
    let mut all_trash_ids = trash_ids.clone();
    for trash_id in trash_ids {
      all_trash_ids.extend(get_all_child_view_ids(folder, &trash_id));
    }
    all_trash_ids
  }

  /// Filter the views that are in the trash and belong to the other private sections.
  fn get_view_ids_should_be_filtered(folder: &Folder) -> Vec<String> {
    let trash_ids = Self::get_all_trash_ids(folder);
    let other_private_view_ids = Self::get_other_private_view_ids(folder);
    [trash_ids, other_private_view_ids].concat()
  }

  fn get_other_private_view_ids(folder: &Folder) -> Vec<String> {
    let my_private_view_ids = folder
      .get_my_private_sections()
      .into_iter()
      .map(|view| view.id)
      .collect::<Vec<String>>();

    let all_private_view_ids = folder
      .get_all_private_sections()
      .into_iter()
      .map(|view| view.id)
      .collect::<Vec<String>>();

    all_private_view_ids
      .into_iter()
      .filter(|id| !my_private_view_ids.contains(id))
      .collect()
  }

  /// Get the shared views of the workspace.
  ///
  /// This function will return the first level of the shared views. If the shared view has child
  /// views, this function will not return the child views.
  pub async fn get_shared_pages(&self) -> FlowyResult<RepeatedSharedViewResponsePB> {
    let uid = self.user.user_id()?;
    let workspace_id = self.user.workspace_id()?;
    let mut local_shared_views = vec![];

    let all_views: Vec<Arc<View>> = self.get_all_views().await?;
    let lock = self
      .mutex_folder
      .load_full()
      .ok_or_else(folder_not_init_error)?;
    // 【2026-08-13 修复：folder 读锁与 SQLite 连接必须错开，不能重叠持有】
    //
    // folder 读锁在这里只用于算出 trash_ids，算完就不再需要，因此立刻 drop。
    //
    // 这一步是必须的：下面的 `sqlite_connection()` 底层是 r2d2 的
    // `Pool::get_timeout`，它是【同步阻塞】的（最长阻塞 connection_timeout，
    // 当前配置为 10 秒），且 FFI 请求跑在 lib_dispatch 的 LocalSet 单线程上。
    // 若在持有 folder 读锁时去取连接，一旦连接池被占满，就会：
    //   1. 持着 folder 读锁同步阻塞最多 10 秒；
    //   2. 期间任何 folder 写锁申请都会排队，而 tokio RwLock 是写优先的，
    //      于是后续所有 folder 读操作（get_view_pb 等）一并被挡住；
    //   3. 同时堵死 LocalSet 线程，整个 Dart↔Rust 通道停摆。
    //
    // 注：本函数上一版曾把取连接的位置从函数开头移到此处，本意是缩短连接占用
    // 时间，却恰好把它挪进了读锁的作用域内，反而制造了上述叠加阻塞。现在改为
    // 「先释放锁，再取连接」，两者不再重叠 —— 既不长时间占用连接，也不会持锁阻塞。
    let trash_ids = {
      let folder = lock.read().await;
      Self::get_all_trash_ids(&folder)
    };

    let all_views = all_views
      .into_iter()
      .filter(|view| !trash_ids.contains(&view.id))
      .collect::<Vec<Arc<View>>>();

    let conn = self.user.sqlite_connection(uid)?;

    // 1. Get ALL shared views for this uid from local DB (not filtered by workspace_id,
    //    because cross-workspace shared views are stored with the source workspace's ID)
    if let Ok(shared_views) = select_all_shared_views_for_uid(conn, uid) {
      local_shared_views = shared_views
        .into_iter()
        .map(|shared_view| {
          // Try to find the view in local folder first
          if let Some(view) = all_views.iter().find(|v| v.id == shared_view.view_id) {
            let mut view_pb = view_pb_with_all_child_views(view.clone(), &|parent_id| {
              all_views
                .iter()
                .filter(|v| v.parent_view_id == *parent_id)
                .cloned()
                .collect()
            });
            view_pb.workspace_id = Some(shared_view.workspace_id.clone());
            SharedViewPB {
              view: view_pb,
              access_level: AFAccessLevelPB::from(shared_view.permission_id),
              workspace_id: Some(shared_view.workspace_id),
            }
          } else {
            // Cross-workspace view: construct a minimal ViewPB from stored metadata
            let layout = ViewLayoutPB::from(shared_view.view_layout);
            let view_pb = ViewPB {
              id: shared_view.view_id.clone(),
              name: shared_view.view_name.clone(),
              layout,
              workspace_id: Some(shared_view.workspace_id.clone()),
              ..Default::default()
            };
            SharedViewPB {
              view: view_pb,
              access_level: AFAccessLevelPB::from(shared_view.permission_id),
              workspace_id: Some(shared_view.workspace_id),
            }
          }
        })
        .collect();
    }

    // 2. Fetch from cloud in background and persist to local DB
    let cloud_workspace_id = workspace_id;
    let user = self.user.clone();
    let cloud_service = self.cloud_service.clone();
    tokio::spawn(async move {
      if let Some(cloud_service) = cloud_service.upgrade() {
        if let Ok(resp) = cloud_service.get_shared_views(&cloud_workspace_id).await {
          if let Ok(mut conn) = user.sqlite_connection(uid) {
            let shared_views: Vec<WorkspaceSharedViewTable> = resp
              .shared_views
              .iter()
              .map(|shared_view| {
                let doc_workspace_id = shared_view
                  .workspace_id
                  .as_ref()
                  .map(|id| id.to_string())
                  .unwrap_or_else(|| cloud_workspace_id.to_string());

                let access_level = shared_view
                  .shared_users
                  .iter()
                  .map(|u| u.access_level as i32)
                  .max()
                  .unwrap_or(AFAccessLevel::ReadOnly as i32);

                WorkspaceSharedViewTable {
                  uid,
                  workspace_id: doc_workspace_id,
                  view_id: shared_view.view_id.to_string(),
                  permission_id: access_level,
                  created_at: None,
                  view_name: shared_view.view_name.clone(),
                  view_layout: 0, // will be resolved below or from invite records
                }
              })
              .collect();
            let _ = replace_all_workspace_shared_views(
              &mut conn,
              &cloud_workspace_id.to_string(),
              uid,
              &shared_views,
            );

            // Build notification payload for UI
            let notification_views: Vec<SharedViewPB> = resp
              .shared_views
              .into_iter()
              .map(|shared_view| {
                let access_level = shared_view
                  .shared_users
                  .iter()
                  .map(|u| u.access_level)
                  .max()
                  .unwrap_or(AFAccessLevel::ReadOnly);

                let workspace_id_str = shared_view
                  .workspace_id
                  .as_ref()
                  .map(|id| id.to_string())
                  .unwrap_or_else(|| cloud_workspace_id.to_string());

                // Use local folder view if available, otherwise create minimal ViewPB
                if let Some(view) = all_views
                  .iter()
                  .find(|v| v.id == shared_view.view_id.to_string())
                {
                  let mut view_pb = view_pb_with_all_child_views(view.clone(), &|parent_id| {
                    all_views
                      .iter()
                      .filter(|v| v.parent_view_id == *parent_id)
                      .cloned()
                      .collect()
                  });
                  view_pb.workspace_id = Some(workspace_id_str.clone());
                  SharedViewPB {
                    view: view_pb,
                    access_level: AFAccessLevelPB::from(access_level),
                    workspace_id: Some(workspace_id_str),
                  }
                } else {
                  let view_pb = ViewPB {
                    id: shared_view.view_id.to_string(),
                    name: shared_view.view_name.clone(),
                    workspace_id: Some(workspace_id_str.clone()),
                    ..Default::default()
                  };
                  SharedViewPB {
                    view: view_pb,
                    access_level: AFAccessLevelPB::from(access_level),
                    workspace_id: Some(workspace_id_str),
                  }
                }
              })
              .collect();

            let repeated_shared_view_response = RepeatedSharedViewResponsePB {
              shared_views: notification_views,
            };

            folder_notification_builder(workspace_id, FolderNotification::DidUpdateSharedViews)
              .payload(repeated_shared_view_response)
              .send();
          }
        }
      }
    });

    let local_result = RepeatedSharedViewResponsePB {
      shared_views: local_shared_views,
    };

    tracing::debug!(
      "get shared pages: {} items (including cross-workspace)",
      local_result.shared_views.len()
    );

    Ok(local_result)
  }

  /// Get all the shared views of the workspace.
  ///
  /// This function will return all the shared views of the workspace, including the child views of the shared views.
  pub async fn get_flatten_shared_pages(&self) -> FlowyResult<Vec<ViewPB>> {
    let shared_pages = self.get_shared_pages().await?;
    let mut flattened_views = Vec::new();

    for shared_view in shared_pages.shared_views {
      // Add the parent view
      let parent_view = shared_view.view;
      let child_views = parent_view.child_views.clone();
      flattened_views.push(ViewPB {
        child_views: vec![], // Remove child views to flatten the structure
        ..parent_view
      });

      // Recursively add all child views
      Self::flatten_child_views(&child_views, &mut flattened_views);
    }

    Ok(flattened_views)
  }

  pub async fn get_shared_view_section(&self, view_id: &str) -> FlowyResult<SharedViewSectionPB> {
    const MAX_LOOP_COUNT: usize = 20;
    let mut loop_count = 0;
    let mut current_view_id = view_id.to_string();

    // 【2026-08-17 修复：folder 读锁重入导致整个 folder RwLock 永久死锁】
    //
    // 原实现先取 folder 读锁，再在【持锁期间】调用 get_flatten_shared_pages()，
    // 而后者内部会对同一把 mutex_folder 再取两次读锁
    // （get_all_views() 里一次，算 trash_ids 时又一次）。
    //
    // tokio 的 RwLock 是【写优先】的：只要期间有任何一个写者来排队
    // （folder 同步在断线重连后批量应用远端更新，必然产生写者），就会形成
    //
    //     外层读锁(本函数持有) ← 写者排队 ← 内层读锁(本函数正在等)
    //
    // 的环：外层读锁要等内层拿到才会释放，内层要等写者过去，写者要等外层释放。
    // 三者互等，mutex_folder 从此永久死锁，之后【所有】folder 事件
    // （get_view_pb / getChildViews 等）全部无限期 pending。
    //
    // 这正是长时间运行后"中间栏一直转圈、断网无效、连本地私有空间也打不开"的
    // 根因；且因为是 async pending 而非线程阻塞，sample 采样里进程表现为完全
    // 空闲，前两轮排查因此都没定位到。
    //
    // 修复：把「取共享页列表」挪到取锁之前完成，锁只在后面纯内存的循环里持有，
    // 两者不再重叠，彻底消除重入。语义不变（循环只读 folder，不依赖二者顺序）。
    let flattened_shared_views = self.get_flatten_shared_pages().await?;

    if flattened_shared_views.iter().any(|view| view.id == view_id) {
      return Ok(SharedViewSectionPB::SharedSection);
    }

    let lock = self
      .mutex_folder
      .load_full()
      .ok_or_else(folder_not_init_error)?;
    let folder = lock.read().await;

    loop {
      if loop_count >= MAX_LOOP_COUNT {
        return Ok(SharedViewSectionPB::PublicSection);
      }
      loop_count += 1;

      let view = match folder.get_view(&current_view_id) {
        Some(v) => v,
        None => return Ok(SharedViewSectionPB::PublicSection),
      };

      if let Some(space_info) = view.space_info() {
        let result = match space_info.space_permission {
          SpacePermission::PublicToAll => SharedViewSectionPB::PublicSection,
          _ => SharedViewSectionPB::PrivateSection,
        };
        return Ok(result);
      }

      let parent_view_id = view.parent_view_id.clone();

      if parent_view_id == current_view_id {
        return Ok(SharedViewSectionPB::PublicSection);
      }

      current_view_id = parent_view_id;
    }
  }

  /// Save shared view metadata to local SQLite.
  /// Called by the deep link handler to ensure cross-workspace shared view
  /// metadata is available before opening the view.
  pub async fn save_shared_view_meta(&self, params: SaveSharedViewMetaPB) -> FlowyResult<()> {
    let uid = self.user.user_id()?;
    let mut conn = self.user.sqlite_connection(uid)?;

    let shared_view = WorkspaceSharedViewTable {
      uid,
      workspace_id: params.workspace_id.clone(),
      view_id: params.view_id.clone(),
      permission_id: params.permission_id,
      created_at: None,
      view_name: params.view_name.clone(),
      view_layout: params.view_layout,
    };

    use flowy_folder_pub::sql::workspace_shared_view_sql::upsert_workspace_shared_view;
    upsert_workspace_shared_view(&mut conn, shared_view)?;

    Ok(())
  }

  fn flatten_child_views(views: &[ViewPB], flattened_views: &mut Vec<ViewPB>) {
    for view in views {
      let child_views = view.child_views.clone();
      flattened_views.push(ViewPB {
        child_views: vec![],
        ..view.clone()
      });

      if !child_views.is_empty() {
        Self::flatten_child_views(&child_views, flattened_views);
      }
    }
  }

  /// Start the auto-cleanup task that runs every hour to remove expired trash items (older than 7 days)
  async fn start_auto_cleanup_task(manager: Arc<Self>) {
    use std::time::Duration;
    use tokio::time::interval;

    let mut interval = interval(Duration::from_secs(3600)); // Run every hour

    loop {
      interval.tick().await;

      let _ = manager.cleanup_expired_trash().await;
    }
  }

  /// Start the auto-cleanup task with necessary components instead of the full manager
  async fn start_auto_cleanup_task_with_components(
    _user: Arc<dyn FolderUser>,
    _store_preferences: Arc<KVStorePreferences>,
  ) {
    use std::time::Duration;
    use tokio::time::interval;

    let mut interval = interval(Duration::from_secs(3600)); // Run every hour

    loop {
      interval.tick().await;
    }
  }

  /// Clean up trash items that have been in trash for more than 7 days
  async fn cleanup_expired_trash(&self) -> FlowyResult<()> {
    const SEVEN_DAYS_IN_SECONDS: i64 = 7 * 24 * 60 * 60;
    let current_timestamp = lib_infra::util::timestamp();
    let cutoff_timestamp = current_timestamp - SEVEN_DAYS_IN_SECONDS;

    if let Some(lock) = self.mutex_folder.load_full() {
      let expired_trash_ids = {
        let folder = lock.read().await;
        let trash_info = folder.get_my_trash_info();

        // Filter out trash items that are older than 7 days
        // created_at represents when the item was moved to trash
        trash_info
          .into_iter()
          .filter(|trash| trash.created_at < cutoff_timestamp)
          .map(|trash| trash.id)
          .collect::<Vec<String>>()
      };

      if !expired_trash_ids.is_empty() {
        for trash_id in expired_trash_ids {
          let _ = self.delete_trash(&trash_id).await;
        }

        // Get updated trash info and notify frontend
        let updated_trash = {
          let folder = lock.read().await;
          folder.get_my_trash_info()
        };

        let repeated_trash: RepeatedTrashPB = updated_trash.into();
        folder_notification_builder("trash", FolderNotification::DidUpdateTrash)
          .payload(repeated_trash)
          .send();
      }
    }

    Ok(())
  }
}

/// Return the views that belong to the workspace. The views are filtered by the trash and all the private views.
pub(crate) fn get_workspace_public_view_pbs(workspace_id: &Uuid, folder: &Folder) -> Vec<ViewPB> {
  // get the trash ids
  let trash_ids = folder
    .get_all_trash_sections()
    .into_iter()
    .map(|trash| trash.id)
    .collect::<Vec<String>>();

  // get the private view ids
  let private_view_ids = folder
    .get_all_private_sections()
    .into_iter()
    .map(|view| view.id)
    .collect::<Vec<String>>();

  let mut views = folder.get_views_belong_to(&workspace_id.to_string());
  // filter the views that are in the trash and all the private views
  views.retain(|view| !trash_ids.contains(&view.id) && !private_view_ids.contains(&view.id));

  views
    .into_iter()
    .map(|view| {
      // Get child views
      let mut child_views: Vec<Arc<View>> =
        folder.get_views_belong_to(&view.id).into_iter().collect();
      child_views.retain(|view| !trash_ids.contains(&view.id));
      view_pb_with_child_views(view, child_views)
    })
    .collect()
}

/// Get all the child views belong to the view id, including the child views of the child views.
fn get_all_child_view_ids(folder: &Folder, view_id: &str) -> Vec<String> {
  folder
    .get_view_recursively(view_id)
    .iter()
    .map(|view| view.id.clone())
    .collect()
}

/// Get the current private views of the user.
pub(crate) fn get_workspace_private_view_pbs(workspace_id: &Uuid, folder: &Folder) -> Vec<ViewPB> {
  // get the trash ids
  let trash_ids = folder
    .get_all_trash_sections()
    .into_iter()
    .map(|trash| trash.id)
    .collect::<Vec<String>>();

  // get the private view ids
  let private_view_ids = folder
    .get_my_private_sections()
    .into_iter()
    .map(|view| view.id)
    .collect::<Vec<String>>();

  let root = workspace_id.to_string();
  let mut views = folder.get_views_belong_to(&root);
  // filter the views that are in the trash and not in the private view ids
  views.retain(|view| {
    view.parent_view_id == root && !trash_ids.contains(&view.id) && private_view_ids.contains(&view.id)
  });

  views
    .into_iter()
    .map(|view| {
      // Get child views
      let mut child_views: Vec<Arc<View>> =
        folder.get_views_belong_to(&view.id).into_iter().collect();
      child_views.retain(|child| child.parent_view_id == view.id && !trash_ids.contains(&child.id));
      view_pb_with_child_views(view, child_views)
    })
    .collect()
}

#[allow(clippy::large_enum_variant)]
#[derive(Debug)]
pub enum FolderInitDataSource {
  /// It means using the data stored on local disk to initialize the folder
  LocalDisk { create_if_not_exist: bool },
  /// If there is no data stored on local disk, we will use the data from the server to initialize the folder
  Cloud(Vec<u8>),
}

impl Display for FolderInitDataSource {
  fn fmt(&self, f: &mut Formatter<'_>) -> std::fmt::Result {
    match self {
      FolderInitDataSource::LocalDisk { .. } => f.write_fmt(format_args!("LocalDisk")),
      FolderInitDataSource::Cloud(_) => f.write_fmt(format_args!("Cloud")),
    }
  }
}

#[cfg(test)]
mod duplicate_relation_tests {
  use super::{
    apply_cloud_folder_update, cleanup_duplicate_view_relations, move_local_view,
    should_sync_collab_to_cloud,
  };
  use collab::core::collab::DataSource;
  use collab::core::collab_plugin::{CollabPlugin, CollabPluginType};
  use collab::core::origin::{CollabClient, CollabOrigin};
  use collab::preclude::Collab;
  use collab_folder::{Folder, FolderData, FolderNotify, View, ViewLayout, Workspace};
  use crate::entities::ViewLayoutPB;
  use std::sync::atomic::{AtomicUsize, Ordering};
  use std::sync::Arc;

  struct LocalUpdateCounter(Arc<AtomicUsize>);

  impl CollabPlugin for LocalUpdateCounter {
    fn receive_local_update(&self, _origin: &CollabOrigin, _object_id: &str, _update: &[u8]) {
      self.0.fetch_add(1, Ordering::SeqCst);
    }

    fn plugin_type(&self) -> CollabPluginType {
      CollabPluginType::Other("local-update-counter".to_string())
    }
  }

  fn folder_with_movable_view(uid: i64, workspace_id: &str) -> Folder {
    let collab = Collab::new_with_origin(CollabOrigin::Server, workspace_id, vec![], false);
    let workspace = Workspace::new(workspace_id.to_string(), "Workspace".to_string(), uid);
    let mut folder = Folder::create(uid, collab, None, FolderData::new(workspace));
    for (id, parent_id, name) in [
      ("old-parent", workspace_id, "Old"),
      ("new-parent", workspace_id, "New"),
      ("moved", "old-parent", "Moved"),
    ] {
      folder.insert_view(
        View::new(
          id.to_string(),
          parent_id.to_string(),
          name.to_string(),
          ViewLayout::Document,
          Some(uid),
        ),
        None,
      );
    }
    folder
  }

  #[test]
  fn whiteboard_collab_is_not_sent_to_folder_cloud_endpoint() {
    assert!(!should_sync_collab_to_cloud(&ViewLayoutPB::Whiteboard));
    assert!(should_sync_collab_to_cloud(&ViewLayoutPB::Document));
    assert!(should_sync_collab_to_cloud(&ViewLayoutPB::Grid));
  }

  #[test]
  fn stale_root_reference_does_not_show_a_nested_private_note_twice() {
    let uid = 1;
    let workspace = uuid::Uuid::new_v4();
    let root = workspace.to_string();
    let mut folder = folder_with_movable_view(uid, &root);
    folder.add_private_view_ids(vec!["old-parent".to_owned(), "moved".to_owned()]);
    {
      let (collab, body) = (&mut folder.collab, &folder.body);
      let mut txn = collab.transact_mut();
      body.views.associate_parent_child_with_txn(&mut txn, &root, "moved", None);
    }
    let views = super::get_workspace_private_view_pbs(&workspace, &folder);
    assert_eq!(views.len(), 1);
    assert_eq!(views[0].id, "old-parent");
    assert_eq!(views[0].child_views[0].id, "moved");
  }

  #[test]
  fn repairs_duplicate_and_stale_parent_relations() {
    let uid = 1;
    let workspace_id = "workspace";
    let collab = Collab::new_with_origin(CollabOrigin::Empty, workspace_id, vec![], false);
    let workspace = Workspace::new(workspace_id.to_string(), "Workspace".to_string(), uid);
    let mut folder = Folder::create(uid, collab, None, FolderData::new(workspace));

    folder.insert_view(
      View::new(
        "old-parent".to_string(),
        workspace_id.to_string(),
        "Old".to_string(),
        ViewLayout::Document,
        Some(uid),
      ),
      None,
    );
    folder.insert_view(
      View::new(
        "new-parent".to_string(),
        workspace_id.to_string(),
        "New".to_string(),
        ViewLayout::Document,
        Some(uid),
      ),
      None,
    );
    folder.insert_view(
      View::new(
        "moved".to_string(),
        "new-parent".to_string(),
        "Moved".to_string(),
        ViewLayout::Document,
        Some(uid),
      ),
      None,
    );

    {
      let (collab, body) = (&mut folder.collab, &folder.body);
      let mut txn = collab.transact_mut();
      body
        .views
        .associate_parent_child_with_txn(&mut txn, "new-parent", "moved", None);
      body
        .views
        .associate_parent_child_with_txn(&mut txn, "old-parent", "moved", None);
    }

    assert_eq!(folder.get_views_belong_to("old-parent").len(), 1);
    assert_eq!(folder.get_views_belong_to("new-parent").len(), 2);
    assert_eq!(cleanup_duplicate_view_relations(&mut folder), 2);
    assert!(folder.get_views_belong_to("old-parent").is_empty());
    assert_eq!(folder.get_views_belong_to("new-parent").len(), 1);
    assert_eq!(cleanup_duplicate_view_relations(&mut folder), 0);
  }

  #[test]
  fn local_move_first_and_after_preserve_unique_sibling_order() {
    let mut folder = folder_with_movable_view(1, "workspace");
    for id in ["a", "b"] {
      folder.insert_view(
        View::new(id.into(), "new-parent".into(), id.into(), ViewLayout::Document, Some(1)),
        None,
      );
    }
    let order = |folder: &Folder| folder.get_views_belong_to("new-parent")
      .into_iter().map(|view| view.id.clone()).collect::<Vec<_>>();
    move_local_view(&mut folder, "moved", "old-parent", "new-parent", None, None).unwrap();
    assert!(folder.get_views_belong_to("old-parent").is_empty());
    assert_eq!(folder.get_view("moved").unwrap().parent_view_id, "new-parent");
    assert_eq!(order(&folder), ["moved", "a", "b"]);
    for (anchor, expected) in [
      (Some("b"), ["a", "b", "moved"]),
      (Some("a"), ["a", "moved", "b"]),
      (None, ["moved", "a", "b"]),
      (None, ["moved", "a", "b"]),
    ] {
      move_local_view(&mut folder, "moved", "new-parent", "new-parent", anchor, None).unwrap();
      assert_eq!(order(&folder), expected);
    }
    assert!(move_local_view(&mut folder, "b", "new-parent", "new-parent", Some("missing"), None).is_err());
    assert!(move_local_view(&mut folder, "new-parent", "workspace", "moved", None, None).is_err());
    assert_eq!(order(&folder), ["moved", "a", "b"]);
  }

  #[test]
  fn applies_cloud_move_idempotently_without_local_upload() {
    let uid = 1;
    let workspace_id = "workspace";
    let mut cloud_folder = folder_with_movable_view(uid, workspace_id);
    let initial_state = cloud_folder.encode_collab().unwrap().doc_state.to_vec();
    let local_updates = Arc::new(AtomicUsize::new(0));
    let collab = Collab::new_with_source(
      CollabOrigin::Client(CollabClient::new(uid, "test-device")),
      workspace_id,
      DataSource::DocStateV1(initial_state),
      vec![Box::new(LocalUpdateCounter(local_updates.clone()))],
      false,
    )
    .unwrap();
    let (view_change_tx, _view_change_rx) = tokio::sync::broadcast::channel(100);
    let (section_change_tx, _section_change_rx) = tokio::sync::broadcast::channel(100);
    let mut local_folder = Folder::open(
      uid,
      collab,
      Some(FolderNotify {
        view_change_tx,
        section_change_tx,
      }),
    )
    .unwrap();
    local_folder.collab.initialize();

    let folder_update = {
      let (collab, body) = (&mut cloud_folder.collab, &cloud_folder.body);
      let mut txn = collab.transact_mut();
      assert!(body
        .move_nested_view(&mut txn, "moved", "new-parent", None)
        .is_some());
      body
        .views
        .update_view(&mut txn, "moved", |update| update.set_private(true).done());
      txn.encode_update_v1()
    };

    let notified_parents =
      apply_cloud_folder_update(&mut local_folder, "moved", &folder_update).unwrap();
    assert_eq!(
      notified_parents,
      vec!["new-parent".to_string(), "old-parent".to_string()]
    );
    assert!(local_folder.get_views_belong_to("old-parent").is_empty());
    assert_eq!(local_folder.get_views_belong_to("new-parent").len(), 1);
    assert_eq!(
      local_folder.get_view("moved").unwrap().parent_view_id,
      "new-parent"
    );
    assert!(local_folder
      .get_my_private_sections()
      .iter()
      .any(|item| item.id == "moved"));
    assert_eq!(local_updates.load(Ordering::SeqCst), 0);

    apply_cloud_folder_update(&mut local_folder, "moved", &folder_update).unwrap();
    assert_eq!(local_folder.get_views_belong_to("new-parent").len(), 1);
    assert_eq!(local_updates.load(Ordering::SeqCst), 0);
  }
}
