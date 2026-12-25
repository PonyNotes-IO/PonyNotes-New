use event_integration_test::event_builder::EventBuilder;
use event_integration_test::EventIntegrationTest;
use flowy_folder::entities::{
  ImportNotionArchivePB, ImportSummaryPB, NotionImportProgressPB, ViewIdPB, ViewLayoutPB, ViewPB,
};
use flowy_folder::event_map::FolderEvent;
use flowy_folder::notification::FolderNotification;
use std::io::Write;
use std::path::Path;
use uuid::Uuid;
use zip::write::SimpleFileOptions;

async fn read_view(test: &EventIntegrationTest, id: &str) -> ViewPB {
  EventBuilder::new(test.clone())
    .event(FolderEvent::GetView)
    .payload(ViewIdPB {
      value: id.to_string(),
    })
    .async_send()
    .await
    .parse_or_panic::<ViewPB>()
}

async fn import_notion_zip(test: &EventIntegrationTest, file: &Path) -> (String, ImportSummaryPB) {
  let task_id = Uuid::new_v4().to_string();
  let mut saving = test
    .notification_sender
    .subscribe_with_condition(&task_id, |progress: &NotionImportProgressPB| {
      progress.saving
    });
  let mut first_page = test
    .notification_sender
    .subscribe::<NotionImportProgressPB>(&task_id, FolderNotification::NotionImportProgress);
  let summary = EventBuilder::new(test.clone())
    .event(FolderEvent::ImportNotionArchive)
    .payload(ImportNotionArchivePB {
      task_id: task_id.clone(),
      file_path: file.to_string_lossy().into_owned(),
    })
    .async_send()
    .await
    .parse_or_panic::<ImportSummaryPB>();
  let initial = tokio::time::timeout(std::time::Duration::from_secs(2), first_page.recv())
    .await
    .unwrap()
    .unwrap();
  assert_eq!(initial.prepared, 0);
  assert_eq!(
    initial.total,
    summary.imported + summary.skipped + summary.failed
  );
  if summary.imported > 0 {
    let saved = tokio::time::timeout(std::time::Duration::from_secs(2), saving.recv())
      .await
      .unwrap()
      .unwrap();
    assert_eq!(saved.prepared, initial.total);
  }
  (task_id, summary)
}

#[tokio::test]
async fn notion_zip_imports_local_docs_and_databases_and_reimports_deleted_pages() {
  let test = EventIntegrationTest::new_anon().await;
  let app_path = test.user_data_path();
  let path = Path::new(&app_path).join("Notion.zip");
  let mut zip = zip::ZipWriter::new(std::fs::File::create(&path).unwrap());
  for (name, contents) in [
    (
      "Parent 11111111111111111111111111111111.md",
      "# Parent

Top-level content

![图片](Parent/%E5%9B%BE%20%E7%89%87.webp)

[附件](Parent/%E9%99%84%E4%BB%B6.zip)

[Child](Parent/Child%2022222222222222222222222222222222.md)",
    ),
    (
      "Parent/Child 22222222222222222222222222222222.md",
      "# Child

Nested content",
    ),
    ("Parent/图 片.webp", "image bytes"),
    ("Parent/附件.zip", "attachment bytes"),
    (
      "Second 44444444444444444444444444444444.md",
      "# Keep this heading\n\nSecond page",
    ),
    (
      "Tasks 33333333333333333333333333333333_all.csv",
      "Name,Status
One,Done
Two,Todo
",
    ),
  ] {
    zip.start_file(name, SimpleFileOptions::default()).unwrap();
    zip.write_all(contents.as_bytes()).unwrap();
  }
  zip.finish().unwrap();

  let (root_id, first) = import_notion_zip(&test, &path).await;
  assert_eq!(
    (
      first.imported,
      first.skipped,
      first.failed,
      first.attachments
    ),
    (4, 0, 0, 2)
  );
  let root = read_view(&test, &root_id).await;
  let parent = root
    .child_views
    .iter()
    .find(|v| v.name == "Parent")
    .unwrap();
  let parent = read_view(&test, &parent.id).await;
  let child = parent
    .child_views
    .iter()
    .find(|v| v.name == "Child")
    .unwrap();
  let document = test.get_document_data(&child.id).await;
  assert!(format!("{document:?}").contains("Nested content"));
  let document = test.get_document_data(&parent.id).await;
  let children = &document.meta.children_map[&document.blocks[&document.page_id].children];
  let blocks: Vec<_> = children.iter().map(|id| &document.blocks[id]).collect();
  assert_eq!(
    blocks
      .iter()
      .map(|block| block.ty.as_str())
      .collect::<Vec<_>>(),
    ["paragraph", "image", "file", "paragraph"]
  );
  assert_eq!(blocks[1].data["image_type"], 0);
  assert_eq!(blocks[1].data["name"], "图 片.webp");
  assert_eq!(blocks[2].data["url_type"], 0);
  assert_eq!(blocks[2].data["name"], "附件.zip");
  for (block, bytes) in [(blocks[1], "image bytes"), (blocks[2], "attachment bytes")] {
    assert_eq!(
      std::fs::read_to_string(block.data["url"].as_str().unwrap()).unwrap(),
      bytes
    );
  }
  assert_eq!(blocks[3].data["view_id"], child.id);
  let second = root
    .child_views
    .iter()
    .find(|v| v.name == "Second")
    .unwrap();
  let document = test.get_document_data(&second.id).await;
  assert!(document.blocks.values().any(|block| block.ty == "heading"));
  let grid = root
    .child_views
    .iter()
    .find(|v| v.layout == ViewLayoutPB::Grid)
    .unwrap();
  assert_eq!(test.get_database(&grid.id).await.rows.len(), 2);

  let (_, second) = import_notion_zip(&test, &path).await;
  assert_eq!(
    (
      second.imported,
      second.skipped,
      second.failed,
      second.attachments
    ),
    (0, 4, 0, 0)
  );
  test.delete_view(&root_id).await;
  let (new_root, after_trash) = import_notion_zip(&test, &path).await;
  assert_eq!(
    (
      after_trash.imported,
      after_trash.skipped,
      after_trash.failed
    ),
    (4, 0, 0)
  );
  test.delete_view(&new_root).await;
  EventBuilder::new(test.clone())
    .event(FolderEvent::PermanentlyDeleteAllTrashItem)
    .async_send()
    .await;
  let (_, after_purge) = import_notion_zip(&test, &path).await;
  assert_eq!(
    (
      after_purge.imported,
      after_purge.skipped,
      after_purge.failed
    ),
    (4, 0, 0)
  );
}

#[tokio::test]
#[ignore = "Run locally with PONYNOTES_NOTION_TEST_ZIP pointing to the user's 15-page export"]
async fn supplied_notion_export_imports_and_reimports_after_deletion() {
  let path = std::env::var_os("PONYNOTES_NOTION_TEST_ZIP").expect("set PONYNOTES_NOTION_TEST_ZIP");
  let path = Path::new(&path);
  let test = EventIntegrationTest::new_anon().await;
  let (root_id, first) = import_notion_zip(&test, path).await;
  assert_eq!((first.imported, first.skipped, first.failed), (15, 0, 0));
  let (_, second) = import_notion_zip(&test, path).await;
  assert_eq!((second.imported, second.skipped, second.failed), (0, 15, 0));
  test.delete_view(&root_id).await;
  let (_, third) = import_notion_zip(&test, path).await;
  assert_eq!((third.imported, third.skipped, third.failed), (15, 0, 0));
}
