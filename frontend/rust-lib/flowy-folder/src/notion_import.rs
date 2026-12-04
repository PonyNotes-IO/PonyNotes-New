use crate::entities::{ImportNotionArchivePB, ImportSummaryPB, NotionImportProgressPB};
use crate::manager::FolderManager;
use crate::manager_observer::notify_did_update_workspace;
use crate::notification::{FolderNotification, folder_notification_builder};
use collab_document::document::Document;
use collab_document::document_data::default_document_data;
use collab_entity::CollabType;
use collab_folder::hierarchy_builder::{NestedChildViewBuilder, ParentChildViews};
use collab_folder::{Folder, SpacePermission, View, ViewLayout};
use collab_importer::imported_collab::{ImportType, ImportedCollab};
use collab_importer::notion::{ImportedInfo, NotionImporter, page::NotionPage};
use collab_integrate::CollabKVAction;
use collab_plugins::local_storage::kv::KVTransactionDB;
use flowy_error::{ErrorCode, FlowyError, FlowyResult, internal_error};
use flowy_user_pub::entities::Role;
use serde_json::json;
use std::collections::{HashMap, HashSet};
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read};
use std::path::{Component, Path, PathBuf};
use uuid::Uuid;
use zip::ZipArchive;

// Match the existing ZIP upload limit; cap the expanded data as well.
const ZIP_LIMIT: u64 = 3 * 1024 * 1024 * 1024;
const EXPANDED_LIMIT: u64 = 12 * 1024 * 1024 * 1024;

impl FolderManager {
  pub(crate) async fn import_notion_archive(
    &self,
    request: ImportNotionArchivePB,
  ) -> FlowyResult<ImportSummaryPB> {
    let uid = self.user.user_id()?;
    let workspace_id = self.user.workspace_id()?;
    let _guard = self.notion_import_lock.lock().await;
    let workspace = workspace_id.to_string();
    ensure_workspace(self, uid, workspace_id)?;
    if self.user.get_active_user_workspace()?.role == Some(Role::Guest) {
      return Err(FlowyError::new(
        ErrorCode::NotEnoughPermissions,
        "Cannot import into this workspace",
      ));
    }
    let root_id = Uuid::parse_str(&request.task_id)
      .map_err(|_| FlowyError::invalid_data().with_context("Invalid import task ID"))?;
    let path = Path::new(&request.file_path);
    let title = path
      .file_stem()
      .and_then(|name| name.to_str())
      .unwrap_or("Notion");
    let staging = tempfile::Builder::new()
      .prefix("notion-import-")
      .tempdir_in(self.user.application_root_dir()?)
      .map_err(internal_error)?;
    let source = extract_notion_archive(path, staging.path()).map_err(internal_error)?;
    let cloud = self.cloud_service()?;
    let host = cloud.attachment_host();
    let parsed = NotionImporter::new(uid, &source, &workspace, host.clone())
      .map_err(internal_error)?
      .import()
      .await
      .map_err(internal_error)?;
    let pages = normalize_pages(parsed.views().to_vec());
    let imported = ImportedInfo::new(uid, workspace.clone(), host, title.to_string(), pages)
      .map_err(internal_error)?;
    let total = source_pages(imported.views())
      .filter(|p| p.notion_file.file_path().is_some())
      .count() as u32;
    if total == 0 {
      return Err(
        FlowyError::invalid_data().with_context("No Notion Markdown or CSV pages in this ZIP"),
      );
    }

    let lock = self
      .mutex_folder
      .load_full()
      .ok_or_else(FlowyError::ref_drop)?;
    let existing = {
      let folder = lock.read().await;
      ensure_workspace(self, uid, workspace_id)?;
      if folder.get_workspace_id().as_deref() != Some(&workspace) {
        return Err(FlowyError::invalid_data().with_context("Workspace changed during import"));
      }
      if folder.get_view(&root_id.to_string()).is_some() {
        return Err(FlowyError::invalid_data().with_context("Import task ID already exists"));
      }
      active_notion_views(&folder, &workspace)
    };
    let mut progress = NotionImportProgressPB {
      total,
      ..Default::default()
    };
    report(&request.task_id, &progress);
    let mut summary = ImportSummaryPB::default();
    let mut kept = HashSet::new();
    let mut notion_ids = HashMap::new();
    let mut objects = Vec::<ImportedCollab>::new();
    let mut database_views = HashMap::new();
    let mut row_documents = HashSet::new();
    let mut resources = HashSet::new();
    let mut matched = existing.keys().cloned().collect::<HashSet<_>>();

    for page in source_pages(imported.views()) {
      let is_source = page.notion_file.file_path().is_some();
      // Empty directory shells are structural, never a duplicate of a real page.
      let id = is_source.then(|| notion_id(page)).flatten();
      if is_source {
        progress.current_page.clone_from(&page.notion_name);
        report(&request.task_id, &progress);
      }
      if id.as_ref().is_some_and(|id| matched.contains(id)) {
        summary.skipped += u32::from(is_source);
      } else {
        let mut page = page.clone();
        retarget_links(&mut page, &existing);
        match page.build_imported_collab().await {
          Ok(Some(info)) => {
            kept.insert(page.view_id.clone());
            if let Some(id) = id {
              matched.insert(id.clone());
              notion_ids.insert(page.view_id.clone(), id);
            }
            summary.imported += u32::from(is_source);
            objects.extend(info.imported_collabs);
            for resource in info.resources {
              for file in resource.files {
                resources.insert((resource.object_id.clone(), file));
              }
            }
            if let ImportType::Database {
              database_id,
              view_ids,
              row_document_ids,
            } = info.import_type
            {
              kept.extend(view_ids.iter().cloned());
              database_views.insert(database_id, view_ids);
              row_documents.extend(row_document_ids);
            }
          },
          Ok(None) => summary.failed += u32::from(is_source),
          Err(error) => {
            tracing::warn!(%error, view_id = %page.view_id, "Notion page conversion failed");
            summary.failed += u32::from(is_source);
          },
        }
      }
      if is_source {
        progress.prepared += 1;
        progress.last_page.clone_from(&progress.current_page);
        progress.current_page.clear();
        report(&request.task_id, &progress);
      }
    }

    if summary.imported == 0 {
      return Ok(summary);
    }
    progress.saving = true;
    report(&request.task_id, &progress);

    let mut views = imported.build_nested_views().await.into_inner();
    if !imported.views().iter().any(|page| page.is_dir) {
      views = views
        .pop()
        .map(|wrapper| wrapper.children)
        .unwrap_or_default();
    }
    let parent = root_id.to_string();
    let views = attach_imported_views(views, &parent, &kept, &notion_ids);
    let root = NestedChildViewBuilder::new(uid, workspace.clone())
      .with_view_id(&parent)
      .with_name(title)
      .with_extra(|extra| {
        extra
          .is_space(true)
          .with_space_permission(SpacePermission::Private)
          .build()
      })
      .with_children(views)
      .build();
    let document =
      Document::create(&parent, default_document_data(&parent)).map_err(internal_error)?;
    objects.push(ImportedCollab {
      object_id: parent.clone(),
      collab_type: CollabType::Document,
      encoded_collab: document.encode_collab().map_err(internal_error)?,
    });

    // The standard storage queue takes its own copy before the extraction directory is removed.
    if !resources.is_empty() {
      let document = self
        .operation_handlers
        .get(&ViewLayout::Document)
        .map(|handler| handler.clone())
        .ok_or_else(FlowyError::not_support)?;
      let extracted = staging.path().canonicalize().map_err(internal_error)?;
      for (object_id, file) in resources {
        ensure_workspace(self, uid, workspace_id)?;
        let path = Path::new(&file).canonicalize().map_err(internal_error)?;
        if !path.starts_with(&extracted) {
          return Err(FlowyError::invalid_data().with_context("Attachment is outside the ZIP"));
        }
        document
          .queue_import_attachment(&workspace, &object_id, &file)
          .await?;
        summary.attachments += 1;
      }
    }

    ensure_workspace(self, uid, workspace_id)?;
    let db = self
      .user
      .collab_db(uid)?
      .upgrade()
      .ok_or_else(FlowyError::ref_drop)?;
    let params = objects
      .iter()
      .map(|object| {
        self.get_folder_collab_params(
          Uuid::parse_str(&object.object_id).map_err(internal_error)?,
          object.collab_type.clone(),
          object.encoded_collab.clone(),
        )
      })
      .collect::<FlowyResult<Vec<_>>>()?;
    // Upload native documents and rows, not the ZIP. The Local provider accepts the
    // same collabs below without a network write.
    cloud
      .batch_create_folder_collab_objects(&workspace_id, params)
      .await?;
    db.with_write_txn(|txn| {
      for object in objects {
        txn.flush_doc(
          uid,
          &workspace,
          &object.object_id,
          object.encoded_collab.state_vector.to_vec(),
          object.encoded_collab.doc_state.to_vec(),
        )?;
      }
      Ok(())
    })
    .map_err(internal_error)?;

    ensure_workspace(self, uid, workspace_id)?;
    if !database_views.is_empty() {
      let grid = self
        .operation_handlers
        .get(&ViewLayout::Grid)
        .map(|handler| handler.clone())
        .ok_or_else(FlowyError::not_support)?;
      grid.index_imported_databases(database_views).await?;
    }

    ensure_workspace(self, uid, workspace_id)?;
    {
      let lock = self
        .mutex_folder
        .load_full()
        .ok_or_else(FlowyError::ref_drop)?;
      let mut folder = lock.write().await;
      ensure_workspace(self, uid, workspace_id)?;
      if folder.get_workspace_id().as_deref() != Some(&workspace) {
        return Err(FlowyError::invalid_data().with_context("Workspace changed during import"));
      }
      folder.insert_nested_views(vec![root]);
      folder.add_private_view_ids(vec![parent.clone()]);
      for id in row_documents {
        folder.insert_view(
          View::orphan_view(&id, ViewLayout::Document, Some(uid)),
          None,
        );
        folder.update_view(&id, |update| update.set_bid(&parent).done());
      }
      notify_did_update_workspace(&workspace_id, &folder);
    }
    self.publish_private_views().await;
    Ok(summary)
  }
}

fn ensure_workspace(manager: &FolderManager, uid: i64, id: Uuid) -> FlowyResult<()> {
  if manager.user.workspace_id()? != id || manager.user.user_id()? != uid {
    return Err(FlowyError::invalid_data().with_context("Workspace changed during import"));
  }
  Ok(())
}

fn report(task: &str, progress: &NotionImportProgressPB) {
  folder_notification_builder(task, FolderNotification::NotionImportProgress)
    .payload(progress.clone())
    .send();
}

fn normalize_pages(pages: Vec<NotionPage>) -> Vec<NotionPage> {
  let mut pages = pages
    .into_iter()
    .map(|mut page| {
      // Mixed root exports can give the generated space and its real page the same ID.
      if page.notion_file.file_path().is_none()
        && page.children.len() == 1
        && page.children[0].view_id == page.view_id
      {
        page = page.children.pop().unwrap();
      }
      page
    })
    .map(Some)
    .collect::<Vec<_>>();

  // Some exports put children in a title-only companion directory. Match only
  // unambiguous sibling names, never merge two real pages with the same title.
  let mut markdown = HashMap::new();
  for (index, page) in pages.iter().enumerate() {
    if let Some(page) = page.as_ref().filter(|page| page.notion_file.is_markdown()) {
      markdown
        .entry(page.notion_name.clone())
        .and_modify(|index| *index = None)
        .or_insert(Some(index));
    }
  }
  for index in 0..pages.len() {
    let target = pages[index]
      .as_ref()
      .filter(|page| {
        page.is_dir && page.notion_file.file_path().is_none() && notion_id(page).is_none()
      })
      .and_then(|page| markdown.get(&page.notion_name).copied().flatten());
    if let Some(target) = target {
      let mut directory = pages[index].take().unwrap();
      pages[target]
        .as_mut()
        .unwrap()
        .children
        .append(&mut directory.children);
    }
  }
  pages
    .into_iter()
    .flatten()
    .map(|mut page| {
      page.children = normalize_pages(page.children);
      page
    })
    .collect()
}

fn source_pages(pages: &[NotionPage]) -> impl Iterator<Item = &NotionPage> {
  let mut pending = pages.iter().rev().collect::<Vec<_>>();
  std::iter::from_fn(move || {
    let page = pending.pop()?;
    pending.extend(page.children.iter().rev());
    Some(page)
  })
}

fn notion_id(page: &NotionPage) -> Option<String> {
  page
    .notion_id
    .as_deref()
    .filter(|id| id.len() == 32 && id.bytes().all(|b| b.is_ascii_hexdigit()))
    .map(str::to_ascii_lowercase)
}

fn active_notion_views(folder: &Folder, workspace: &str) -> HashMap<String, String> {
  let own = folder
    .get_my_private_sections()
    .into_iter()
    .map(|item| item.id)
    .collect::<HashSet<_>>();
  let mut visited = folder
    .get_all_trash_sections()
    .into_iter()
    .map(|item| item.id)
    .collect::<HashSet<_>>();
  visited.extend(
    folder
      .get_all_private_sections()
      .into_iter()
      .filter(|item| !own.contains(&item.id))
      .map(|item| item.id),
  );
  let mut stack = folder.get_views_belong_to(workspace);
  stack.retain(|view| view.parent_view_id == workspace);
  let mut ids = HashMap::new();
  while let Some(view) = stack.pop() {
    if !visited.insert(view.id.clone()) {
      continue;
    }
    if let Some(id) = view
      .extra
      .as_deref()
      .and_then(|extra| serde_json::from_str::<serde_json::Value>(extra).ok())
      .and_then(|extra| {
        extra
          .get("notion_id")?
          .as_str()
          .map(str::to_ascii_lowercase)
      })
    {
      ids.insert(id, view.id.clone());
    }
    stack.extend(
      folder
        .get_views_belong_to(&view.id)
        .into_iter()
        .filter(|child| child.parent_view_id == view.id),
    );
  }
  ids
}

fn retarget_links(page: &mut NotionPage, existing: &HashMap<String, String>) {
  for child in &mut page.children {
    retarget_links(child, existing);
    if let Some(view) = notion_id(child).and_then(|id| existing.get(&id)) {
      child.view_id.clone_from(view);
    }
  }
}

fn attach_imported_views(
  views: Vec<ParentChildViews>,
  parent: &str,
  kept: &HashSet<String>,
  notion_ids: &HashMap<String, String>,
) -> Vec<ParentChildViews> {
  views
    .into_iter()
    .flat_map(|mut node| {
      if kept.contains(&node.view.id) {
        node.view.parent_view_id = parent.to_string();
        // Notion's generated public space flags do not belong under our private space.
        node.view.extra = notion_ids
          .get(&node.view.id)
          .map(|id| json!({"notion_id": id}).to_string());
        node.children = attach_imported_views(node.children, &node.view.id, kept, notion_ids);
        vec![node]
      } else {
        attach_imported_views(node.children, parent, kept, notion_ids)
      }
    })
    .collect()
}

fn extract_notion_archive(path: &Path, staging: &Path) -> io::Result<PathBuf> {
  if path.metadata()?.len() > ZIP_LIMIT {
    return Err(io::Error::new(
      io::ErrorKind::InvalidData,
      "Notion ZIP exceeds 3 GiB",
    ));
  }
  let content = staging.join("notion");
  fs::create_dir(&content)?;
  let mut remaining = EXPANDED_LIMIT;
  extract_zip(path, &content, &mut remaining)?;
  let items = fs::read_dir(&content)?
    .map(|item| item.map(|item| item.path()))
    .collect::<io::Result<Vec<_>>>()?;
  // Notion can wrap the export in one or more Export-… ZIPs.
  if !items.is_empty()
    && items.iter().all(|file| {
      file.is_file()
        && file
          .file_name()
          .and_then(|name| name.to_str())
          .is_some_and(|name| name.starts_with("Export-") && name.ends_with(".zip"))
    })
  {
    let nested = staging.join("export");
    fs::create_dir(&nested)?;
    for part in items {
      extract_zip(&part, &nested, &mut remaining)?;
    }
    return Ok(single_root(nested)?);
  }
  single_root(content)
}

fn single_root(directory: PathBuf) -> io::Result<PathBuf> {
  let mut entries = fs::read_dir(&directory)?;
  if let Some(first) = entries.next().transpose()? {
    if entries.next().transpose()?.is_none() && first.file_type()?.is_dir() {
      return Ok(first.path());
    }
  }
  Ok(directory)
}

fn extract_zip(path: &Path, out: &Path, remaining: &mut u64) -> io::Result<()> {
  let mut zip = ZipArchive::new(File::open(path)?)?;
  for index in 0..zip.len() {
    let mut entry = zip.by_index(index)?;
    let relative = entry
      .enclosed_name()
      .filter(|name| {
        name
          .components()
          .all(|part| matches!(part, Component::Normal(_)))
      })
      .filter(|_| !entry.name().contains(['\\', ':']) && !entry.is_symlink())
      .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidData, "Unsafe path in Notion ZIP"))?;
    if relative
      .components()
      .next()
      .is_some_and(|part| part.as_os_str() == "__MACOSX")
      || relative.file_name().is_some_and(|name| name == ".DS_Store")
    {
      continue;
    }
    let path = out.join(relative);
    if entry.is_dir() {
      fs::create_dir_all(path)?;
      continue;
    }
    if entry.size() > *remaining {
      return Err(io::Error::new(
        io::ErrorKind::InvalidData,
        "Notion ZIP expands beyond 12 GiB",
      ));
    }
    fs::create_dir_all(
      path
        .parent()
        .expect("entry path is inside the staging directory"),
    )?;
    let mut file = OpenOptions::new().write(true).create_new(true).open(path)?;
    let size = io::copy(&mut (&mut entry).take(*remaining + 1), &mut file)?;
    *remaining = remaining.checked_sub(size).ok_or_else(|| {
      io::Error::new(
        io::ErrorKind::InvalidData,
        "Notion ZIP expands beyond 12 GiB",
      )
    })?;
  }
  Ok(())
}

#[cfg(test)]
mod tests {
  use super::*;
  use std::io::Write;
  use zip::write::SimpleFileOptions;

  #[tokio::test]
  async fn extracted_image_is_preserved_as_a_document_attachment() {
    let temp = tempfile::tempdir().unwrap();
    let archive = temp.path().join("Notion.zip");
    let mut zip = zip::ZipWriter::new(File::create(&archive).unwrap());
    zip
      .start_file(
        "Page 11111111111111111111111111111111.md",
        SimpleFileOptions::default(),
      )
      .unwrap();
    zip
      .write_all(
        b"# Page

![Screenshot](screenshot.png)",
      )
      .unwrap();
    zip
      .start_file("screenshot.png", SimpleFileOptions::default())
      .unwrap();
    let image = &[137u8, 80, 78, 71, 13, 10, 26, 10];
    zip.write_all(image).unwrap();
    zip.finish().unwrap();
    let root = extract_notion_archive(&archive, temp.path()).unwrap();
    let workspace_id = Uuid::new_v4().to_string();
    let export = NotionImporter::new(1, &root, &workspace_id, "https://cloud.example".to_string())
      .unwrap()
      .import()
      .await
      .unwrap();
    let page = &export.views()[0];
    let info = page.build_imported_collab().await.unwrap().unwrap();
    let resource = &info.resources[0];
    assert_eq!(resource.object_id, page.view_id);
    assert_eq!(resource.files.len(), 1);
    assert_eq!(fs::read(&resource.files[0]).unwrap(), image);
    let document = Document::open_with_options(
      collab::core::origin::CollabOrigin::Empty,
      info.imported_collabs[0].encoded_collab.clone().into(),
      &page.view_id,
      vec![],
    )
    .unwrap();
    let prefix = format!(
      "https://cloud.example/api/file_storage/{workspace_id}/v1/blob/{}/",
      page.view_id
    );
    assert!(
      document
        .get_document_data()
        .unwrap()
        .blocks
        .values()
        .any(|block| block
          .data
          .get("url")
          .and_then(|url| url.as_str())
          .is_some_and(|url| url.starts_with(&prefix)))
    );
  }
}
