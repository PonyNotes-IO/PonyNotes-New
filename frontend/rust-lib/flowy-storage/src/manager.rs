use crate::entities::FileStatePB;
use crate::file_cache::FileTempStorage;
use crate::notification::{make_notification, StorageNotification};
use crate::sqlite_sql::{
  batch_select_upload_file, batch_select_upload_file_by_parent_dir, delete_upload_file_by_file_id,
  insert_upload_file, insert_upload_part, is_upload_file_exist, mark_upload_failed,
  select_upload_file, select_upload_parts, update_upload_file_completed,
  update_upload_file_upload_id, UploadFilePartTable, UploadFileTable,
};
use crate::uploader::{FileUploader, FileUploaderRunner, Signal, UploadTask, UploadTaskQueue};
use allo_isolate::Isolate;
use async_trait::async_trait;
use collab_importer::util::FileId;
use dashmap::DashMap;
use flowy_error::{ErrorCode, FlowyError, FlowyResult};
use flowy_sqlite::DBConnection;
use flowy_storage_pub::chunked_byte::{calculate_offsets, ChunkedBytes, MIN_CHUNK_SIZE};
use flowy_storage_pub::cloud::StorageCloudService;
use flowy_storage_pub::storage::{
  CompletedPartRequest, CreatedUpload, FileProgress, FileProgressReceiver, FileUploadState,
  ProgressNotifier, StorageService, UploadPartResponse,
};
use lib_infra::box_any::BoxAny;
use lib_infra::isolate_stream::{IsolateSink, SinkExt};
use lib_infra::util::timestamp;
use std::path::{Path, PathBuf};
use std::str::FromStr;
use std::sync::atomic::AtomicBool;
use std::sync::Arc;
use tokio::io::AsyncWriteExt;
use tokio::sync::{broadcast, watch};
use tracing::{debug, error, info, instrument, trace};
use uuid::Uuid;

pub trait StorageUserService: Send + Sync + 'static {
  fn user_id(&self) -> Result<i64, FlowyError>;
  fn workspace_id(&self) -> Result<Uuid, FlowyError>;
  fn sqlite_connection(&self, uid: i64) -> Result<DBConnection, FlowyError>;
  fn get_application_root_dir(&self) -> &str;
}

type GlobalNotifier = broadcast::Sender<FileProgress>;
pub struct StorageManager {
  pub storage_service: Arc<dyn StorageService>,
  cloud_service: Arc<dyn StorageCloudService>,
  user_service: Arc<dyn StorageUserService>,
  uploader: Arc<FileUploader>,
  progress_notifiers: Arc<DashMap<String, ProgressNotifier>>,
  global_notifier: GlobalNotifier,
  network_reachable: Arc<AtomicBool>,
}

impl Drop for StorageManager {
  fn drop(&mut self) {
    info!("[File] StorageManager is dropped");
  }
}

impl StorageManager {
  pub fn new(
    cloud_service: Arc<dyn StorageCloudService>,
    user_service: Arc<dyn StorageUserService>,
  ) -> Self {
    let is_exceed_storage_limit = Arc::new(AtomicBool::new(false));
    let network_reachable = Arc::new(AtomicBool::new(true));
    let temp_storage_path = PathBuf::from(format!(
      "{}/cache_files",
      user_service.get_application_root_dir()
    ));
    let (global_notifier, _) = broadcast::channel(2000);
    let temp_storage = Arc::new(FileTempStorage::new(temp_storage_path));
    let (notifier, notifier_rx) = watch::channel(Signal::Proceed);
    let task_queue = Arc::new(UploadTaskQueue::new(notifier));
    let progress_notifiers = Arc::new(DashMap::new());
    let storage_service = Arc::new(StorageServiceImpl {
      cloud_service: cloud_service.clone(),
      user_service: user_service.clone(),
      temp_storage,
      task_queue: task_queue.clone(),
      is_exceed_storage_limit: is_exceed_storage_limit.clone(),
      progress_notifiers: progress_notifiers.clone(),
      global_notifier: global_notifier.clone(),
      network_reachable: network_reachable.clone(),
    });

    let uploader = Arc::new(FileUploader::new(
      storage_service.clone(),
      task_queue,
      is_exceed_storage_limit,
    ));
    tokio::spawn(FileUploaderRunner::run(
      Arc::downgrade(&uploader),
      notifier_rx,
    ));

    let weak_uploader = Arc::downgrade(&uploader);
    let cloned_user_service = user_service.clone();
    tokio::spawn(async move {
      if let Some(uploader) = weak_uploader.upgrade() {
        if let Err(err) = prepare_upload_task(uploader, cloned_user_service).await {
          error!("prepare upload task failed: {}", err);
        }
      }
    });

    let mut rx = global_notifier.subscribe();
    let weak_notifier = Arc::downgrade(&progress_notifiers);
    tokio::spawn(async move {
      while let Ok(progress) = rx.recv().await {
        if let Some(notifiers) = weak_notifier.upgrade() {
          if let Some(mut notifier) = notifiers.get_mut(&progress.file_id) {
            if progress.progress >= 1.0 {
              let finish = FileUploadState::Finished {
                file_id: progress.file_id,
              };
              notifier.notify(finish).await;
            } else {
              let progress = FileUploadState::Uploading {
                progress: progress.progress,
              };
              notifier.notify(progress).await;
            }
          }
        } else {
          info!("progress notifiers is dropped");
          break;
        }
      }
    });

    Self {
      storage_service,
      cloud_service,
      user_service,
      uploader,
      progress_notifiers,
      global_notifier,
      network_reachable,
    }
  }

  pub async fn register_file_progress_stream(&self, port: i64) {
    info!("register file progress stream: {}", port);
    let mut sink = IsolateSink::new(Isolate::new(port));
    let mut rx = self.global_notifier.subscribe();
    tokio::spawn(async move {
      while let Ok(progress) = rx.recv().await {
        if let Ok(s) = serde_json::to_string(&progress) {
          if let Err(err) = sink.send(s).await {
            error!("[File]: send file progress failed: {}", err);
          }
        }
      }
    });
  }

  pub async fn query_file_state(&self, url: &str) -> FlowyResult<FileStatePB> {
    let (workspace_id, parent_dir, file_id) = self
      .cloud_service
      .parse_object_url_v1(url)
      .await
      .ok_or_else(|| FlowyError::invalid_data().with_context("Not a cloud attachment URL"))?;
    let record = {
      let mut conn = self
        .user_service
        .sqlite_connection(self.user_service.user_id()?)?;
      select_upload_file(&mut conn, &workspace_id.to_string(), &parent_dir, &file_id)?
    };
    let upload_failed = record
      .as_ref()
      .is_some_and(|record| record.upload_error.is_some());
    let (is_finish, error) = if let Some(record) = record {
      let error = record
        .upload_error
        .as_deref()
        .map(serde_json::from_str::<(ErrorCode, String)>)
        .transpose()?;
      (record.is_finish, error)
    } else {
      // Attachments synced from other devices have no local upload record.
      match self
        .cloud_service
        .check_object_exists(&workspace_id, &parent_dir, &file_id)
        .await
      {
        Ok(()) => (true, None),
        Err(err) if err.is_record_not_found() || err.code == ErrorCode::NotEnoughPermissions => {
          (false, Some((err.code, err.msg)))
        },
        Err(_) => (false, Some((ErrorCode::NetworkError, String::new()))),
      }
    };
    let (error_code, error_message) =
      error.map_or_else(|| (0, String::new()), |(code, msg)| (code.value(), msg));
    Ok(FileStatePB {
      file_id,
      is_finish,
      error_code,
      error_message,
      upload_failed,
    })
  }

  pub async fn initialize(&self, workspace_id: &str) {
    self.enable_storage_write_access();

    if let Err(err) = prepare_upload_task(self.uploader.clone(), self.user_service.clone()).await {
      error!("prepare {} upload task failed: {}", workspace_id, err);
    }
  }

  pub async fn initialize_after_open_workspace(&self, workspace_id: &Uuid) {
    self.enable_storage_write_access();

    if let Err(err) = prepare_upload_task(self.uploader.clone(), self.user_service.clone()).await {
      error!("prepare {} upload task failed: {}", workspace_id, err);
    }
  }

  pub fn update_network_reachable(&self, reachable: bool) {
    self
      .network_reachable
      .store(reachable, std::sync::atomic::Ordering::SeqCst);
    if reachable {
      self.uploader.resume();
    } else {
      self.uploader.pause();
    }
  }

  pub fn disable_storage_write_access(&self) {
    // when storage is purchased, resume the uploader
    self.uploader.disable_storage_write();
  }

  pub fn enable_storage_write_access(&self) {
    // when storage is purchased, resume the uploader
    self.uploader.enable_storage_write();
  }

  pub async fn subscribe_file_state(
    &self,
    parent_dir: &str,
    file_id: &str,
  ) -> Result<Option<FileProgressReceiver>, FlowyError> {
    self
      .storage_service
      .subscribe_file_progress(parent_dir, file_id)
      .await
  }

  /// Returns None if the file with given file_id is not exist
  /// When delete a file, the progress notifier for given file_id will be deleted too
  pub async fn get_file_state(&self, file_id: &str) -> Option<FileUploadState> {
    self
      .progress_notifiers
      .get(file_id)
      .and_then(|notifier| notifier.value().current_value.clone())
  }

  pub async fn get_all_tasks(&self) -> FlowyResult<Vec<UploadTask>> {
    let tasks = self.uploader.all_tasks().await;
    Ok(tasks)
  }

  pub async fn delete_all_files_for_view(&self, parent_dir: &str) -> FlowyResult<()> {
    let uid = self.user_service.user_id()?;
    let workspace_id = self.user_service.workspace_id()?;
    let conn = self.user_service.sqlite_connection(uid)?;

    let upload_files =
      batch_select_upload_file_by_parent_dir(conn, &workspace_id.to_string(), parent_dir)?;

    info!(
      "[File] Cleaning up {} files for view: {}",
      upload_files.len(),
      parent_dir
    );

    for file in upload_files {
      let url = self
        .cloud_service
        .get_object_url_v1(&workspace_id, &file.parent_dir, &file.file_id)
        .await;
      match url {
        Ok(url) => {
          if let Err(err) = self.storage_service.delete_object(url).await {
            error!(
              "[File] Failed to delete cloud file {}: {}",
              file.file_id, err
            );
          }
        },
        Err(err) => {
          error!(
            "[File] Failed to get URL for file {}: {}",
            file.file_id, err
          );
        },
      }
    }

    Ok(())
  }
}

async fn prepare_upload_task(
  uploader: Arc<FileUploader>,
  user_service: Arc<dyn StorageUserService>,
) -> FlowyResult<()> {
  if let Ok(uid) = user_service.user_id() {
    let workspace_id = user_service.workspace_id()?;
    let conn = user_service.sqlite_connection(uid)?;
    let upload_files = batch_select_upload_file(conn, &workspace_id.to_string(), 100, false)?;
    let tasks = upload_files
      .into_iter()
      .map(|upload_file| UploadTask::BackgroundTask {
        workspace_id: upload_file.workspace_id,
        file_id: upload_file.file_id,
        parent_dir: upload_file.parent_dir,
        created_at: upload_file.created_at,
        retry_count: 0,
      })
      .collect::<Vec<_>>();
    info!("[File] prepare upload task: {}", tasks.len());
    uploader.queue_tasks(tasks).await;
  }
  Ok(())
}

pub struct StorageServiceImpl {
  cloud_service: Arc<dyn StorageCloudService>,
  user_service: Arc<dyn StorageUserService>,
  temp_storage: Arc<FileTempStorage>,
  task_queue: Arc<UploadTaskQueue>,
  is_exceed_storage_limit: Arc<AtomicBool>,
  progress_notifiers: Arc<DashMap<String, ProgressNotifier>>,
  global_notifier: GlobalNotifier,
  network_reachable: Arc<AtomicBool>,
}

#[async_trait]
impl StorageService for StorageServiceImpl {
  async fn delete_object(&self, url: String) -> FlowyResult<()> {
    if let Some((workspace_id, parent_dir, file_id)) =
      self.cloud_service.parse_object_url_v1(&url).await
    {
      info!(
        "[File] delete object: workspace: {}, parent_dir: {}, file_id: {}",
        workspace_id, parent_dir, file_id
      );

      self
        .task_queue
        .remove_task(&workspace_id.to_string(), &parent_dir, &file_id)
        .await;

      trace!("[File] delete progress notifier: {}", file_id);
      self.progress_notifiers.remove(&file_id);
      match delete_upload_file_by_file_id(
        self
          .user_service
          .sqlite_connection(self.user_service.user_id()?)?,
        &workspace_id.to_string(),
        &parent_dir,
        &file_id,
      ) {
        Ok(Some(file)) => {
          let file_path = file.local_file_path;
          match tokio::fs::remove_file(&file_path).await {
            Ok(_) => debug!("[File] deleted file from local disk: {}", file_path),
            Err(err) => {
              error!("[File] delete file at {} failed: {}", file_path, err);
            },
          }
        },
        Ok(None) => {
          info!(
            "[File]: can not find file record for url: {} when delete",
            url
          );
        },
        Err(err) => {
          error!("[File] delete upload file failed: {}", err);
        },
      }
    }

    let _ = self.cloud_service.delete_object(&url).await;
    Ok(())
  }

  fn download_object(&self, url: String, local_file_path: String) -> FlowyResult<()> {
    let cloud_service = self.cloud_service.clone();
    tokio::spawn(async move {
      if tokio::fs::metadata(&local_file_path).await.is_ok() {
        tracing::warn!("file already exist in user local disk: {}", local_file_path);
        return Ok(());
      }
      let object_value = cloud_service.get_object(url).await?;
      let mut file = tokio::fs::OpenOptions::new()
        .create(true)
        .truncate(true)
        .write(true)
        .open(&local_file_path)
        .await?;

      match file.write(&object_value.raw).await {
        Ok(n) => {
          info!("downloaded {} bytes to file: {}", n, local_file_path);
        },
        Err(err) => {
          error!("write file failed: {}", err);
        },
      }
      Ok::<_, FlowyError>(())
    });
    Ok(())
  }

  async fn create_upload(
    &self,
    workspace_id: &str,
    parent_dir: &str,
    file_path: &str,
  ) -> Result<(CreatedUpload, Option<FileProgressReceiver>), FlowyError> {
    if workspace_id.is_empty() {
      return Err(FlowyError::internal().with_context("workspace id is empty"));
    }

    if parent_dir.is_empty() {
      return Err(FlowyError::internal().with_context("parent dir is empty"));
    }

    if file_path.is_empty() {
      return Err(FlowyError::internal().with_context("local file path is empty"));
    }

    let workspace_id = workspace_id.to_string();
    let parent_dir = parent_dir.to_string();
    let file_path = file_path.to_string();

    // Reset the storage limit flag on each new explicit upload attempt.
    // The server is the source of truth — if the limit is still exceeded,
    // start_upload will report the real error and disable background uploads again.
    if self
      .is_exceed_storage_limit
      .swap(false, std::sync::atomic::Ordering::SeqCst)
    {
      info!("[File] Resetting storage limit flag for new upload attempt");
    }

    let local_file_path = self
      .temp_storage
      .create_temp_file_from_existing(Path::new(&file_path))
      .await
      .map_err(|err| {
        error!("[File] create temp file failed: {}", err);
        FlowyError::internal()
          .with_context(format!("create temp file for upload file failed: {}", err))
      })?;

    // Reuse the actual multipart admission request: a quota rejection must be
    // returned before exposing a URL or adding this task to the local queue.
    let result = async {
      let mut record =
        create_upload_record(workspace_id, parent_dir, local_file_path.clone()).await?;
      let workspace_id = Uuid::from_str(&record.workspace_id)?;
      let url = self
        .cloud_service
        .get_object_url_v1(&workspace_id, &record.parent_dir, &record.file_id)
        .await?;
      let existing = {
        let mut conn = self
          .user_service
          .sqlite_connection(self.user_service.user_id()?)?;
        select_upload_file(
          &mut conn,
          &record.workspace_id,
          &record.parent_dir,
          &record.file_id,
        )?
      };
      if let Some(previous) = existing.filter(|file| file.upload_error.is_none()) {
        if !previous.is_finish {
          return Ok::<_, FlowyError>((record, url, true));
        }
        // A library deletion can leave the completed local upload record behind.
        if self.network_reachable() {
          match self
            .cloud_service
            .check_object_exists(&workspace_id, &record.parent_dir, &record.file_id)
            .await
          {
            Ok(()) => return Ok((record, url, true)),
            Err(err) if err.is_record_not_found() => {},
            Err(err) if err.is_network_unavailable() => return Ok((record, url, false)),
            Err(err) => return Err(err),
          }
        }
      }
      if self.network_reachable() {
        let file_size = tokio::fs::metadata(&record.local_file_path).await?.len();
        let admission = self
          .cloud_service
          .create_upload(
            &workspace_id,
            &record.parent_dir,
            &record.file_id,
            &record.content_type,
            file_size,
          )
          .await;
        record.upload_id = admitted_upload_id(admission)?;
      }
      Ok((record, url, false))
    }
    .await;
    let (record, url, exists) = match result {
      Ok(result) => result,
      Err(err) => {
        let _ = self.temp_storage.delete_temp_file(&local_file_path).await;
        return Err(err);
      },
    };
    let file_id = record.file_id.clone();
    if exists {
      let _ = self.temp_storage.delete_temp_file(&local_file_path).await;
      return Ok((CreatedUpload { url, file_id }, None));
    }
    let inserted = self
      .user_service
      .user_id()
      .and_then(|uid| self.user_service.sqlite_connection(uid))
      .and_then(|conn| insert_upload_file(conn, &record));
    match inserted {
      Ok(previous) => {
        if let Some(previous) = previous {
          let _ = self
            .temp_storage
            .delete_temp_file(&previous.local_file_path)
            .await;
          let _ = self.global_notifier.send(FileProgress::new_progress(
            url.clone(),
            file_id.clone(),
            0.0,
          ));
        }
        // 3. generate url for given file
        self
          .task_queue
          .queue_task(UploadTask::Task {
            local_file_path,
            record,
            retry_count: 3,
          })
          .await;

        let notifier = ProgressNotifier::new(file_id.to_string());
        let receiver = notifier.subscribe();
        trace!("[File] create upload progress notifier: {}", file_id);
        self
          .progress_notifiers
          .insert(file_id.to_string(), notifier);
        Ok::<_, FlowyError>((CreatedUpload { url, file_id }, Some(receiver)))
      },
      Err(err) => {
        let _ = self.temp_storage.delete_temp_file(&local_file_path).await;
        if matches!(err.code, ErrorCode::DuplicateSqliteRecord) {
          info!("[File] upload record already exists, skip creating new upload task");
          Ok::<_, FlowyError>((CreatedUpload { url, file_id }, None))
        } else {
          Err(err)
        }
      },
    }
  }

  async fn start_upload(&self, record: &BoxAny) -> Result<(), FlowyError> {
    let file_record = record.downcast_ref::<UploadFileTable>().ok_or_else(|| {
      FlowyError::internal().with_context("failed to downcast record to UploadFileTable")
    })?;

    self
      .resume_upload(
        &file_record.workspace_id,
        &file_record.parent_dir,
        &file_record.file_id,
      )
      .await
  }

  async fn resume_upload(
    &self,
    workspace_id: &str,
    parent_dir: &str,
    file_id: &str,
  ) -> Result<(), FlowyError> {
    let record = {
      let mut conn = self
        .user_service
        .sqlite_connection(self.user_service.user_id()?)?;
      select_upload_file(&mut conn, workspace_id, parent_dir, file_id)?
    };
    if let Some(record) = record.filter(|file| !file.is_finish && file.upload_error.is_none()) {
      start_upload(self, &record).await?;
    }
    Ok(())
  }

  async fn subscribe_file_progress(
    &self,
    parent_idr: &str,
    file_id: &str,
  ) -> Result<Option<FileProgressReceiver>, FlowyError> {
    trace!("[File]: subscribe file progress: {}", file_id);

    let is_completed = {
      let mut conn = self
        .user_service
        .sqlite_connection(self.user_service.user_id()?)?;
      let workspace_id = self.user_service.workspace_id()?;
      select_upload_file(&mut conn, &workspace_id.to_string(), parent_idr, file_id)?
        .is_some_and(|file| file.is_finish)
    };

    if is_completed {
      return Ok(None);
    }

    let notifier = self
      .progress_notifiers
      .entry(file_id.to_string())
      .or_insert_with(|| ProgressNotifier::new(file_id.to_string()));
    Ok(Some(notifier.subscribe()))
  }
}

impl StorageServiceImpl {
  pub(crate) fn network_reachable(&self) -> bool {
    self
      .network_reachable
      .load(std::sync::atomic::Ordering::SeqCst)
  }

  pub(crate) async fn publish_upload_state(
    &self,
    workspace_id: &str,
    parent_dir: &str,
    file_id: &str,
    err: &FlowyError,
    terminal: bool,
  ) {
    let result = async {
      let url = self
        .cloud_service
        .get_object_url_v1(&Uuid::from_str(workspace_id)?, parent_dir, file_id)
        .await?;
      let progress = if terminal {
        let saved_error = serde_json::to_string(&(&err.code, &err.msg))?;
        let conn = self
          .user_service
          .sqlite_connection(self.user_service.user_id()?)?;
        if !mark_upload_failed(conn, workspace_id, parent_dir, file_id, &saved_error)? {
          return Ok::<_, FlowyError>(());
        }
        FileProgress::new_error(url, file_id.to_string(), err)
      } else {
        let mut progress = FileProgress::new_progress(url, file_id.to_string(), 0.0);
        if err.is_network_unavailable() {
          progress.error_code = Some(ErrorCode::NetworkError.value());
        }
        progress
      };
      let _ = self.global_notifier.send(progress);
      if terminal {
        if err.is_single_file_limit_exceeded() {
          make_notification(StorageNotification::SingleFileLimitExceeded)
            .payload(err.clone())
            .send();
        } else if err.is_file_limit_exceeded() {
          make_notification(StorageNotification::FileStorageLimitExceeded)
            .payload(err.clone())
            .send();
        }
      }
      Ok(())
    }
    .await;
    if let Err(err) = result {
      error!("[File] failed to publish upload state for {file_id}: {err}");
    }
  }
}

fn admitted_upload_id(
  result: FlowyResult<flowy_storage_pub::storage::CreateUploadResponse>,
) -> FlowyResult<String> {
  match result {
    Ok(response) => Ok(response.upload_id),
    Err(err)
      if err.is_network_unavailable()
        && !err.is_file_limit_exceeded()
        && !err.is_single_file_limit_exceeded() =>
    {
      Ok(String::new())
    },
    Err(err) => Err(err),
  }
}

async fn create_upload_record(
  workspace_id: String,
  parent_dir: String,
  local_file_path: String,
) -> FlowyResult<UploadFileTable> {
  let file_path = Path::new(&local_file_path);
  let file = tokio::fs::File::open(&file_path).await?;
  let metadata = file.metadata().await?;
  let file_size = metadata.len() as usize;

  // Calculate the total number of chunks
  let num_chunk = calculate_offsets(file_size, MIN_CHUNK_SIZE).len();
  let content_type = mime_guess::from_path(file_path)
    .first_or_octet_stream()
    .to_string();
  let file_id = FileId::from_path(&file_path.to_path_buf()).await?;
  let record = UploadFileTable {
    workspace_id,
    file_id,
    // When the upload_id is empty string, we will create a new upload using [Self::start_upload] method
    upload_id: "".to_string(),
    parent_dir,
    local_file_path,
    content_type,
    chunk_size: MIN_CHUNK_SIZE as i32,
    num_chunk: num_chunk as i32,
    created_at: timestamp(),
    is_finish: false,
    upload_error: None,
  };
  Ok(record)
}

#[instrument(level = "debug", skip_all, err)]
async fn start_upload(
  storage_service: &StorageServiceImpl,
  upload_file: &UploadFileTable,
) -> FlowyResult<()> {
  let temp_storage = &storage_service.temp_storage;
  let user_service = &storage_service.user_service;
  let global_notifier = storage_service.global_notifier.clone();
  let cloud_service = &storage_service.cloud_service;

  let file_path = Path::new(&upload_file.local_file_path);
  let file_size = tokio::fs::metadata(file_path)
    .await
    .map_err(|err| {
      if err.kind() == std::io::ErrorKind::NotFound {
        FlowyError::invalid_data().with_context("Local upload file is missing")
      } else {
        err.into()
      }
    })?
    .len();

  // 调试日志：打印本地文件大小
  info!(
    "[RUST_SDK_DEBUG] Local file size: {} bytes ({:.2} GB), path: {}",
    file_size,
    file_size as f64 / (1024.0 * 1024.0 * 1024.0),
    upload_file.local_file_path
  );

  let workspace_id = Uuid::from_str(&upload_file.workspace_id)?;
  let file_url = cloud_service
    .get_object_url_v1(&workspace_id, &upload_file.parent_dir, &upload_file.file_id)
    .await?;
  let mut upload_file = upload_file.clone();
  if upload_file.upload_id.is_empty() {
    let response = cloud_service
      .create_upload(
        &workspace_id,
        &upload_file.parent_dir,
        &upload_file.file_id,
        &upload_file.content_type,
        file_size,
      )
      .await?;
    if !is_upload_record_alive(user_service, &upload_file)? {
      cleanup_cancelled_upload(
        storage_service,
        &upload_file,
        &file_url,
        "after create_upload",
      )
      .await;
      return Ok(());
    }
    upload_file.upload_id = response.upload_id;
    let conn = user_service.sqlite_connection(user_service.user_id()?)?;
    update_upload_file_upload_id(
      conn,
      &upload_file.workspace_id,
      &upload_file.parent_dir,
      &upload_file.file_id,
      &upload_file.upload_id,
    )?;
  }

  let mut completed_parts = {
    let mut conn = user_service.sqlite_connection(user_service.user_id()?)?;
    select_upload_parts(&mut conn, &upload_file.upload_id)?
      .into_iter()
      .map(|part| CompletedPartRequest {
        e_tag: part.e_tag,
        part_number: part.part_num,
      })
      .collect::<Vec<_>>()
  };
  let upload_offset = completed_parts.len() as u64;
  let mut chunked_bytes =
    ChunkedBytes::from_file(&upload_file.local_file_path, MIN_CHUNK_SIZE).await?;
  let total_parts = chunked_bytes.total_chunks();
  chunked_bytes
    .set_offset((upload_offset * MIN_CHUNK_SIZE as u64).min(file_size))
    .await?;

  // 3. start uploading parts
  info!(
    "[File] {} start uploading parts:{}, offset:{}",
    upload_file.file_id,
    chunked_bytes.total_chunks(),
    upload_offset,
  );

  let mut part_number = upload_offset + 1;
  loop {
    if !is_upload_record_alive(user_service, &upload_file)? {
      cleanup_cancelled_upload(
        storage_service,
        &upload_file,
        &file_url,
        "before upload_part",
      )
      .await;
      return Ok(());
    }

    let Some(chunk_result) = chunked_bytes.next_chunk().await else {
      break;
    };

    match chunk_result {
      Ok(chunk_bytes) => {
        info!(
          "[File] {} uploading {}th part, size:{}KB",
          upload_file.file_id,
          part_number,
          chunk_bytes.len() / 1000,
        );

        if !is_upload_record_alive(user_service, &upload_file)? {
          cleanup_cancelled_upload(
            storage_service,
            &upload_file,
            &file_url,
            "before sending part",
          )
          .await;
          return Ok(());
        }

        // start uploading parts
        match upload_part(
          cloud_service,
          user_service,
          &workspace_id,
          &upload_file.parent_dir,
          &upload_file.upload_id,
          &upload_file.file_id,
          part_number as i32,
          chunk_bytes.to_vec(),
        )
        .await
        {
          Ok(resp) => {
            if !is_upload_record_alive(user_service, &upload_file)? {
              cleanup_cancelled_upload(
                storage_service,
                &upload_file,
                &file_url,
                "after upload_part",
              )
              .await;
              return Ok(());
            }

            trace!(
              "[File] {} part {} uploaded",
              upload_file.file_id,
              part_number
            );
            let mut progress_value = (part_number as f64 / total_parts as f64).clamp(0.0, 1.0);
            // The 0.1 is reserved for the complete_upload progress
            if progress_value >= 0.9 {
              progress_value = 0.9;
            }
            let progress = FileProgress::new_progress(
              file_url.clone(),
              upload_file.file_id.clone(),
              progress_value,
            );
            trace!("[File] upload progress: {}", progress);

            if let Err(err) = global_notifier.send(progress) {
              error!("[File] send global notifier failed: {}", err);
            }

            // gather completed part
            completed_parts.push(CompletedPartRequest {
              e_tag: resp.e_tag,
              part_number: resp.part_num,
            });
          },
          Err(err) => {
            error!(
              "[File] {} failed to upload part: {}",
              upload_file.file_id, err
            );
            return Err(err);
          },
        }
        part_number += 1; // Increment part number
      },
      Err(e) => {
        error!(
          "[File] {} failed to read chunk: {:?}",
          upload_file.file_id, e
        );
        return Err(e.into());
      },
    }
  }

  if !is_upload_record_alive(user_service, &upload_file)? {
    cleanup_cancelled_upload(
      storage_service,
      &upload_file,
      &file_url,
      "before complete_upload",
    )
    .await;
    return Ok(());
  }

  // mark it as completed
  let complete_upload_result = complete_upload(
    cloud_service,
    user_service,
    temp_storage,
    &upload_file,
    completed_parts,
    &global_notifier,
  )
  .await;
  if let Err(err) = complete_upload_result {
    return Err(err);
  }

  Ok(())
}

fn is_upload_record_alive(
  user_service: &Arc<dyn StorageUserService>,
  upload_file: &UploadFileTable,
) -> FlowyResult<bool> {
  let mut conn = user_service.sqlite_connection(user_service.user_id()?)?;
  is_upload_file_exist(
    &mut conn,
    &upload_file.workspace_id,
    &upload_file.parent_dir,
    &upload_file.file_id,
  )
}

async fn cleanup_cancelled_upload(
  storage_service: &StorageServiceImpl,
  upload_file: &UploadFileTable,
  file_url: &str,
  stage: &str,
) {
  info!(
    "[File] upload cancelled {}, workspace: {}, parent_dir: {}, file_id: {}",
    stage, upload_file.workspace_id, upload_file.parent_dir, upload_file.file_id
  );

  if let Err(err) = storage_service.cloud_service.delete_object(file_url).await {
    error!(
      "[File] cleanup cancelled upload cloud object failed: {}, file_id: {}",
      err, upload_file.file_id
    );
  }

  if let Err(err) = storage_service
    .temp_storage
    .delete_temp_file(&upload_file.local_file_path)
    .await
  {
    trace!(
      "[File] cleanup cancelled upload temp file failed: {}, file_id: {}",
      err,
      upload_file.file_id
    );
  }
}

async fn upload_part(
  cloud_service: &Arc<dyn StorageCloudService>,
  user_service: &Arc<dyn StorageUserService>,
  workspace_id: &Uuid,
  parent_dir: &str,
  upload_id: &str,
  file_id: &str,
  part_number: i32,
  body: Vec<u8>,
) -> Result<UploadPartResponse, FlowyError> {
  let resp = cloud_service
    .upload_part(
      workspace_id,
      parent_dir,
      upload_id,
      file_id,
      part_number,
      body,
    )
    .await?;

  // save uploaded part to sqlite
  let conn = user_service.sqlite_connection(user_service.user_id()?)?;
  insert_upload_part(
    conn,
    &UploadFilePartTable {
      upload_id: upload_id.to_string(),
      e_tag: resp.e_tag.clone(),
      part_num: resp.part_num,
    },
  )?;

  Ok(resp)
}

async fn complete_upload(
  cloud_service: &Arc<dyn StorageCloudService>,
  user_service: &Arc<dyn StorageUserService>,
  temp_storage: &Arc<FileTempStorage>,
  upload_file: &UploadFileTable,
  parts: Vec<CompletedPartRequest>,
  global_notifier: &GlobalNotifier,
) -> Result<(), FlowyError> {
  let workspace_id = Uuid::from_str(&upload_file.workspace_id)?;
  let file_url = cloud_service
    .get_object_url_v1(&workspace_id, &upload_file.parent_dir, &upload_file.file_id)
    .await?;

  info!(
    "[File]: completing file upload: {}, num parts: {}, url:{}",
    upload_file.file_id,
    parts.len(),
    file_url
  );
  match cloud_service
    .complete_upload(
      &workspace_id,
      &upload_file.parent_dir,
      &upload_file.upload_id,
      &upload_file.file_id,
      parts,
    )
    .await
  {
    Ok(_) => {
      let conn = user_service.sqlite_connection(user_service.user_id()?)?;
      update_upload_file_completed(conn, &upload_file.upload_id)?;
      info!("[File] completed upload file: {}", upload_file.file_id);
      let progress = FileProgress::new_progress(file_url, upload_file.file_id.clone(), 1.0);
      info!(
        "[File]: notify upload progress:{}, {}",
        upload_file.file_id, progress
      );

      if let Err(err) = global_notifier.send(progress) {
        error!("[File] send global notifier failed: {}", err);
      }

      if let Err(err) = temp_storage
        .delete_temp_file(&upload_file.local_file_path)
        .await
      {
        trace!("[File] delete temp file failed: {}", err);
      }
    },
    Err(err) => {
      error!("[File] complete upload failed: {}", err);

      return Err(err);
    },
  }
  Ok(())
}
