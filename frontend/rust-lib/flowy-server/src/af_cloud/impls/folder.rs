use client_api::entity::import_dto::ImportTaskDetail;
use client_api::entity::workspace_dto::{MovePageCrossSpaceParams, PublishInfoView};
use client_api::entity::{
  CollabParams, PublishCollabItem, PublishCollabMetadata, QueryCollab, QueryCollabParams,
};
use client_api::entity::{PatchPublishedCollab, PublishInfo};
use client_api::http_publish::{
  ListAllPublishedCollabResponse as ApiListResponse,
  ReceivePublishedCollabRequest as ApiReceiveRequest,
  ReceivePublishedCollabResponse as ApiReceiveResponse,
};
use collab_entity::CollabType;
use flowy_folder_pub::cloud::{
  AllPublishedCollabItem, FolderCloudService, FolderCollabParams, FolderSnapshot,
  FullSyncCollabParams, ListAllPublishedCollabResponse, ReceivePublishedCollabRequest,
  ReceivePublishedCollabResponse,
};

use crate::af_cloud::AFServer;
use crate::af_cloud::define::LoggedUser;
use crate::af_cloud::impls::util::check_request_workspace_id_is_match;
use flowy_error::FlowyError;
use flowy_folder_pub::entities::PublishPayload;
use flowy_server_pub::guest_dto::{
  ListSharedViewResponse, RevokeSharedViewAccessRequest, ShareViewWithGuestRequest,
  SharedViewDetails,
};
use lib_infra::async_trait::async_trait;
use serde_json::to_vec;
use std::path::PathBuf;
use std::sync::Weak;
use tracing::{instrument, trace};
use uuid::Uuid;

pub(crate) struct AFCloudFolderCloudServiceImpl<T> {
  pub inner: T,
  pub logged_user: Weak<dyn LoggedUser>,
}

#[async_trait]
impl<T> FolderCloudService for AFCloudFolderCloudServiceImpl<T>
where
  T: AFServer,
{
  async fn get_folder_snapshots(
    &self,
    _workspace_id: &str,
    _limit: usize,
  ) -> Result<Vec<FolderSnapshot>, FlowyError> {
    Ok(vec![])
  }

  #[instrument(level = "debug", skip_all)]
  async fn get_folder_doc_state(
    &self,
    workspace_id: &Uuid,
    _uid: i64,
    collab_type: CollabType,
    object_id: &Uuid,
  ) -> Result<Vec<u8>, FlowyError> {
    let try_get_client = self.inner.try_get_client();
    let params = QueryCollabParams {
      workspace_id: *workspace_id,
      inner: QueryCollab::new(*object_id, collab_type),
    };
    let doc_state = try_get_client?
      .get_collab(params)
      .await
      .map_err(FlowyError::from)?
      .encode_collab
      .doc_state
      .to_vec();
    check_request_workspace_id_is_match(workspace_id, &self.logged_user, "get folder doc state")?;
    Ok(doc_state)
  }

  async fn full_sync_collab_object(
    &self,
    workspace_id: &Uuid,
    params: FullSyncCollabParams,
  ) -> Result<(), FlowyError> {
    let try_get_client = self.inner.try_get_client();
    try_get_client?
      .collab_full_sync(
        workspace_id,
        &params.object_id,
        params.collab_type,
        params.encoded_collab.doc_state.to_vec(),
        params.encoded_collab.state_vector.to_vec(),
      )
      .await?;
    Ok(())
  }

  async fn batch_create_folder_collab_objects(
    &self,
    workspace_id: &Uuid,
    objects: Vec<FolderCollabParams>,
  ) -> Result<(), FlowyError> {
    let try_get_client = self.inner.try_get_client();
    let params = objects
      .into_iter()
      .map(|object| CollabParams {
        object_id: object.object_id,
        collab_type: object.collab_type,
        encoded_collab_v1: object.encoded_collab_v1.into(),
        updated_at: None,
      })
      .collect::<Vec<_>>();
    try_get_client?
      .create_collab_list(workspace_id, params)
      .await?;
    Ok(())
  }

  async fn move_view_cross_space(
    &self,
    workspace_id: &Uuid,
    view_id: &Uuid,
    new_parent_view_id: String,
    prev_view_id: Option<String>,
    to_private: bool,
  ) -> Result<Option<Vec<u8>>, FlowyError> {
    check_request_workspace_id_is_match(
      workspace_id,
      &self.logged_user,
      "move view across workspace sections",
    )?;
    self
      .inner
      .try_get_client()?
      .move_workspace_page_view_cross_space(
        *workspace_id,
        view_id,
        &MovePageCrossSpaceParams {
          new_parent_view_id,
          prev_view_id,
          to_private,
          return_update: true,
        },
      )
      .await
      // 新 Cloud 直接返回 folder update，让发起设备在成功返回 Flutter 前
      // 即时应用；旧 Cloud 没有 data 时仍解析为 None，继续走 WebSocket 兜底。
      .map_err(FlowyError::from)
  }

  fn service_name(&self) -> String {
    "AppFlowy Cloud".to_string()
  }

  async fn publish_view(
    &self,
    workspace_id: &Uuid,
    payload: Vec<PublishPayload>,
  ) -> Result<(), FlowyError> {
    let try_get_client = self.inner.try_get_client();
    let params = payload
      .into_iter()
      .filter_map(|object| {
        let (meta, data) = match object {
          PublishPayload::Document(payload) => (payload.meta, payload.data),
          PublishPayload::Database(payload) => {
            (payload.meta, to_vec(&payload.data).unwrap_or_default())
          },
          PublishPayload::Unknown => return None,
        };
        Some(PublishCollabItem {
          meta: PublishCollabMetadata {
            view_id: Uuid::parse_str(&meta.view_id).unwrap_or(Uuid::nil()),
            publish_name: meta.publish_name,
            metadata: meta.metadata,
          },
          data,
          comments_enabled: true,
          duplicate_enabled: true,
        })
      })
      .collect::<Vec<_>>();
    try_get_client?
      .publish_collabs(workspace_id, params)
      .await?;
    Ok(())
  }

  async fn unpublish_views(
    &self,
    workspace_id: &Uuid,
    view_ids: Vec<Uuid>,
  ) -> Result<(), FlowyError> {
    let try_get_client = self.inner.try_get_client();
    try_get_client?
      .unpublish_collabs(workspace_id, &view_ids)
      .await?;
    Ok(())
  }

  async fn get_publish_info(&self, view_id: &Uuid) -> Result<PublishInfo, FlowyError> {
    let try_get_client = self.inner.try_get_client();
    let info = try_get_client?
      .get_published_collab_info(view_id)
      .await
      .map_err(FlowyError::from)?;
    Ok(info)
  }

  async fn set_publish_name(
    &self,
    workspace_id: &Uuid,
    view_id: Uuid,
    new_name: String,
  ) -> Result<(), FlowyError> {
    let try_get_client = self.inner.try_get_client()?;
    try_get_client
      .patch_published_collabs(
        workspace_id,
        &[PatchPublishedCollab {
          view_id,
          publish_name: Some(new_name),
          comments_enabled: Some(true),
          duplicate_enabled: Some(true),
        }],
      )
      .await
      .map_err(FlowyError::from)?;
    Ok(())
  }

  async fn set_publish_namespace(
    &self,
    workspace_id: &Uuid,
    new_namespace: String,
  ) -> Result<(), FlowyError> {
    let try_get_client = self.inner.try_get_client();
    try_get_client?
      .set_workspace_publish_namespace(workspace_id, new_namespace)
      .await?;
    Ok(())
  }

  async fn list_published_views(
    &self,
    workspace_id: &Uuid,
  ) -> Result<Vec<PublishInfoView>, FlowyError> {
    let published_views = self
      .inner
      .try_get_client()?
      .list_published_views(workspace_id)
      .await
      .map_err(FlowyError::from)?;
    Ok(published_views)
  }

  /// 获取所有发布的笔记列表（不限制 workspace_id）
  /// 用于侧边栏发布菜单显示所有发布的笔记
  async fn list_all_published_views(&self) -> Result<ListAllPublishedCollabResponse, FlowyError> {
    let response: ApiListResponse = self
      .inner
      .try_get_client()?
      .list_all_published_views()
      .await
      .map_err(FlowyError::from)?;
    // Convert from client_api type to flowy_folder_pub type
    let items = response
      .items
      .into_iter()
      .map(|item| AllPublishedCollabItem {
        published_view_id: item.published_view_id,
        view_id: item.view_id,
        workspace_id: item.workspace_id,
        name: item.name,
        publish_name: item.publish_name,
        publisher_email: item.publisher_email,
        published_at: item.published_at,
        is_received: item.is_received,
        is_readonly: item.is_readonly,
      })
      .collect();
    Ok(ListAllPublishedCollabResponse { items })
  }

  /// 接收发布的文档（复制到自己的工作区）
  /// 发布的文档对接收者默认是只读的，不能协作同步
  async fn receive_published_collab(
    &self,
    request: &ReceivePublishedCollabRequest,
  ) -> Result<ReceivePublishedCollabResponse, FlowyError> {
    // Convert from flowy_folder_pub type to client_api type
    let api_request = ApiReceiveRequest {
      published_view_id: request.published_view_id,
      dest_workspace_id: request.dest_workspace_id,
      dest_view_id: request.dest_view_id,
    };
    let response: ApiReceiveResponse = self
      .inner
      .try_get_client()?
      .receive_published_collab(&api_request)
      .await
      .map_err(FlowyError::from)?;
    // Convert from client_api type to flowy_folder_pub type
    Ok(ReceivePublishedCollabResponse {
      view_id: response.view_id,
      is_readonly: response.is_readonly,
    })
  }

  async fn get_default_published_view_info(
    &self,
    workspace_id: &Uuid,
  ) -> Result<PublishInfo, FlowyError> {
    let default_published_view_info = self
      .inner
      .try_get_client()?
      .get_default_publish_view_info(workspace_id)
      .await
      .map_err(FlowyError::from)?;
    Ok(default_published_view_info)
  }

  async fn set_default_published_view(
    &self,
    workspace_id: &Uuid,
    view_id: uuid::Uuid,
  ) -> Result<(), FlowyError> {
    self
      .inner
      .try_get_client()?
      .set_default_publish_view(workspace_id, view_id)
      .await
      .map_err(FlowyError::from)?;
    Ok(())
  }

  async fn remove_default_published_view(&self, workspace_id: &Uuid) -> Result<(), FlowyError> {
    self
      .inner
      .try_get_client()?
      .delete_default_publish_view(workspace_id)
      .await
      .map_err(FlowyError::from)?;
    Ok(())
  }

  async fn get_publish_namespace(&self, workspace_id: &Uuid) -> Result<String, FlowyError> {
    let namespace = self
      .inner
      .try_get_client()?
      .get_workspace_publish_namespace(workspace_id)
      .await?;
    Ok(namespace)
  }

  async fn import_zip(&self, workspace_id: &Uuid, file_path: &str) -> Result<String, FlowyError> {
    let file_path = PathBuf::from(file_path);
    let client = self.inner.try_get_client()?;
    let task = client
      .create_private_space_import(&file_path, workspace_id)
      .await?;
    client
      .upload_import_file(&file_path, &task.presigned_url)
      .await?;
    Ok(task.task_id)
  }

  async fn get_import_status(&self, task_id: &str) -> Result<ImportTaskDetail, FlowyError> {
    let tasks = self.inner.try_get_client()?.get_import_list().await?;
    tasks.tasks
      .into_iter()
      .find(|task| task.task_id == task_id)
      .ok_or_else(FlowyError::record_not_found)
  }

  async fn share_page_with_user(
    &self,
    workspace_id: &Uuid,
    params: ShareViewWithGuestRequest,
  ) -> Result<(), FlowyError> {
    let try_get_client = self.inner.try_get_client();
    try_get_client?
      .share_view_with_guest(workspace_id, &params)
      .await
      .map_err(FlowyError::from)?;
    Ok(())
  }

  async fn revoke_shared_page_access(
    &self,
    workspace_id: &Uuid,
    view_id: &Uuid,
    params: RevokeSharedViewAccessRequest,
  ) -> Result<(), FlowyError> {
    let try_get_client = self.inner.try_get_client();
    try_get_client?
      .revoke_shared_view_access(workspace_id, view_id, &params)
      .await
      .map_err(FlowyError::from)?;
    Ok(())
  }

  async fn get_shared_page_details(
    &self,
    workspace_id: &Uuid,
    view_id: &Uuid,
  ) -> Result<SharedViewDetails, FlowyError> {
    let try_get_client = self.inner.try_get_client();
    let details = try_get_client?
      .get_shared_view_details(workspace_id, view_id, &[])
      .await
      .map_err(FlowyError::from)?;
    Ok(details)
  }

  async fn get_shared_views(
    &self,
    workspace_id: &Uuid,
  ) -> Result<ListSharedViewResponse, FlowyError> {
    let try_get_client = self.inner.try_get_client();
    let resp = try_get_client?
      .get_shared_views(workspace_id)
      .await
      .map_err(FlowyError::from)?;
    Ok(resp)
  }
}
