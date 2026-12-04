use crate::entities::parser::empty_str::NotEmptyStr;
use crate::entities::ViewLayoutPB;
use crate::share::{ImportData, ImportItem, ImportParams, ImportType};
use client_api::entity::import_dto::ImportTaskDetail;
use flowy_derive::{ProtoBuf, ProtoBuf_Enum};
use flowy_error::FlowyError;
use lib_infra::validator_fn::required_not_empty_str;
use std::str::FromStr;
use uuid::Uuid;
use validator::Validate;

#[derive(Clone, Debug, ProtoBuf_Enum)]
pub enum ImportTypePB {
  HistoryDocument = 0,
  HistoryDatabase = 1,
  Markdown = 2,
  AFDatabase = 3,
  CSV = 4,
}

impl From<ImportTypePB> for ImportType {
  fn from(pb: ImportTypePB) -> Self {
    match pb {
      ImportTypePB::HistoryDocument => ImportType::HistoryDocument,
      ImportTypePB::HistoryDatabase => ImportType::HistoryDatabase,
      ImportTypePB::Markdown => ImportType::Markdown,
      ImportTypePB::AFDatabase => ImportType::AFDatabase,
      ImportTypePB::CSV => ImportType::CSV,
    }
  }
}

impl Default for ImportTypePB {
  fn default() -> Self {
    Self::Markdown
  }
}

#[derive(Clone, Debug, ProtoBuf, Default)]
pub struct ImportItemPayloadPB {
  // the name of the import page
  #[pb(index = 1)]
  pub name: String,

  // the data of the import page
  // if the data is empty, the file_path must be provided
  #[pb(index = 2, one_of)]
  pub data: Option<Vec<u8>>,

  // the file path of the import page
  // if the file_path is empty, the data must be provided
  #[pb(index = 3, one_of)]
  pub file_path: Option<String>,

  // the layout of the import page
  #[pb(index = 4)]
  pub view_layout: ViewLayoutPB,

  // the type of the import page
  #[pb(index = 5)]
  pub import_type: ImportTypePB,
}

#[derive(Clone, Debug, Validate, ProtoBuf, Default)]
pub struct ImportPayloadPB {
  #[pb(index = 1)]
  #[validate(custom(function = "required_not_empty_str"))]
  pub parent_view_id: String,

  #[pb(index = 2)]
  pub items: Vec<ImportItemPayloadPB>,
}

impl TryInto<ImportParams> for ImportPayloadPB {
  type Error = FlowyError;

  fn try_into(self) -> Result<ImportParams, Self::Error> {
    let parent_view_id = NotEmptyStr::parse(self.parent_view_id)
      .map_err(|_| FlowyError::invalid_view_id())?
      .0;

    let parent_view_id = Uuid::from_str(&parent_view_id)?;

    let items = self
      .items
      .into_iter()
      .map(|item| {
        let name = if item.name.is_empty() {
          "Untitled".to_string()
        } else {
          item.name
        };

        let data = match (item.file_path, item.data) {
          (Some(file_path), None) => ImportData::FilePath { file_path },
          (None, Some(bytes)) => ImportData::Bytes { bytes },
          (None, None) => {
            return Err(FlowyError::invalid_data().with_context("The import data is empty"));
          },
          (Some(_), Some(_)) => {
            return Err(FlowyError::invalid_data().with_context("The import data is ambiguous"));
          },
        };

        Ok(ImportItem {
          name,
          data,
          view_layout: item.view_layout.into(),
          import_type: item.import_type.into(),
        })
      })
      .collect::<Result<Vec<_>, _>>()?;

    Ok(ImportParams {
      parent_view_id,
      items,
    })
  }
}

#[derive(Clone, Debug, Validate, ProtoBuf, Default)]
pub struct ImportZipPB {
  #[pb(index = 1)]
  #[validate(custom(function = "required_not_empty_str"))]
  pub file_path: String,
}

#[derive(Clone, Debug, Validate, ProtoBuf, Default)]
pub struct ImportNotionArchivePB {
  #[pb(index = 1)]
  #[validate(custom(function = "required_not_empty_str"))]
  pub file_path: String,
  #[pb(index = 2)]
  #[validate(custom(function = "required_not_empty_str"))]
  pub task_id: String,
}

#[derive(Clone, Debug, Validate, ProtoBuf, Default)]
pub struct ImportZipTaskPB {
  #[pb(index = 1)]
  #[validate(custom(function = "required_not_empty_str"))]
  pub task_id: String,
}

#[derive(Clone, Debug, ProtoBuf, Default)]
pub struct ImportZipStatusPB {
  #[pb(index = 1)]
  pub status: ImportZipStatePB,
  #[pb(index = 2, one_of)]
  pub summary: Option<ImportSummaryPB>,
  #[pb(index = 3, one_of)]
  pub progress: Option<NotionImportProgressPB>,
}

#[derive(Clone, Debug, ProtoBuf, Default)]
pub struct NotionImportProgressPB {
  #[pb(index = 1)]
  pub prepared: u32,
  #[pb(index = 2)]
  pub total: u32,
  #[pb(index = 3)]
  pub last_page: String,
  #[pb(index = 4)]
  pub saving: bool,
  #[pb(index = 5)]
  pub current_page: String,
}

#[derive(Clone, Debug, ProtoBuf, Default)]
pub struct ImportSummaryPB {
  #[pb(index = 1)]
  pub imported: u32,
  #[pb(index = 2)]
  pub failed: u32,
  #[pb(index = 3)]
  pub attachments: u32,
  /// Source pages that were already in the workspace and were not imported again.
  #[pb(index = 4)]
  pub skipped: u32,
}

impl From<ImportTaskDetail> for ImportZipStatusPB {
  fn from(task: ImportTaskDetail) -> Self {
    Self {
      status: task.status.into(),
      summary: task.summary.map(|summary| ImportSummaryPB {
        imported: summary.imported,
        failed: summary.failed,
        attachments: summary.attachments,
        skipped: summary.skipped,
      }),
      progress: task.progress.map(|progress| NotionImportProgressPB {
        prepared: progress.prepared,
        total: progress.total,
        last_page: progress.last_page,
        saving: progress.saving,
        current_page: progress.current_page,
      }),
    }
  }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, ProtoBuf_Enum)]
pub enum ImportZipStatePB {
  #[default]
  ZipImportUnknown = 0,
  ZipImportProcessing = 1,
  ZipImportCompleted = 2,
  ZipImportFailed = 3,
  ZipImportExpired = 4,
  ZipImportCancelled = 5,
}

impl From<i16> for ImportZipStatePB {
  fn from(cloud_status: i16) -> Self {
    // GET /api/import returns the cloud database's ImportTaskState values.
    match cloud_status {
      0 => Self::ZipImportProcessing,
      1 => Self::ZipImportCompleted,
      2 => Self::ZipImportFailed,
      3 => Self::ZipImportExpired,
      4 => Self::ZipImportCancelled,
      _ => Self::ZipImportUnknown,
    }
  }
}

#[cfg(test)]
mod tests {
  use super::{ImportZipStatePB, ImportZipStatusPB};
  use client_api::entity::import_dto::{
    ImportSummary, ImportTaskDetail, NotionImportProgress,
  };

  fn task(progress: Option<NotionImportProgress>, summary: Option<ImportSummary>) -> ImportTaskDetail {
    ImportTaskDetail {
      task_id: "task-1".to_string(),
      file_size: 42,
      created_at: 1,
      status: 0,
      summary,
      progress,
    }
  }

  #[test]
  fn running_task_keeps_the_cloud_progress() {
    let pb: ImportZipStatusPB = task(
      Some(NotionImportProgress {
        prepared: 37,
        total: 128,
        last_page: "Previous.md".to_string(),
        current_page: "Weekly notes.md".to_string(),
        saving: false,
      }),
      None,
    )
    .into();

    let progress = pb.progress.expect("progress must survive the conversion");
    assert_eq!(pb.status, ImportZipStatePB::ZipImportProcessing);
    assert_eq!(progress.prepared, 37);
    assert_eq!(progress.total, 128);
    assert_eq!(progress.current_page, "Weekly notes.md");
    assert_eq!(progress.last_page, "Previous.md");
    assert!(!progress.saving);
    assert!(pb.summary.is_none());
  }

  #[test]
  fn finished_task_keeps_the_cloud_summary() {
    let pb: ImportZipStatusPB = task(
      None,
      Some(ImportSummary {
        imported: 300,
        skipped: 12,
        failed: 1,
        attachments: 8,
      }),
    )
    .into();

    assert_eq!(pb.status, ImportZipStatePB::ZipImportProcessing);
    assert!(pb.progress.is_none());
    let summary = pb.summary.expect("summary must survive the conversion");
    assert_eq!(summary.imported, 300);
    assert_eq!(summary.skipped, 12);
    assert_eq!(summary.failed, 1);
    assert_eq!(summary.attachments, 8);
  }

  /// The desktop app reads this struct across the FFI boundary, so the encoded
  /// bytes must still carry progress and every counter after a round trip.
  #[test]
  fn encoded_status_round_trips_through_protobuf() {
    use lib_dispatch::prelude::{AFPluginFromBytes, ToBytes};

    let pb: ImportZipStatusPB = task(
      Some(NotionImportProgress {
        prepared: 37,
        total: 128,
        last_page: "Previous.md".to_string(),
        current_page: "Weekly notes.md".to_string(),
        saving: false,
      }),
      None,
    )
    .into();

    let bytes = pb.into_bytes().expect("encode status");
    let decoded = ImportZipStatusPB::parse_from_bytes(bytes).expect("decode status");

    assert_eq!(decoded.status, ImportZipStatePB::ZipImportProcessing);
    let progress = decoded.progress.expect("progress lost in encoding");
    assert_eq!(progress.prepared, 37);
    assert_eq!(progress.total, 128);
    assert_eq!(progress.current_page, "Weekly notes.md");
    assert_eq!(progress.last_page, "Previous.md");
  }
}
