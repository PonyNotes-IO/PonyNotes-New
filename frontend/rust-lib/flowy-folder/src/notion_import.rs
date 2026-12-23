use crate::entities::{ImportNotionArchivePB, ImportSummaryPB, NotionImportProgressPB};
use crate::manager::FolderManager;
use crate::manager_observer::notify_did_update_workspace;
use crate::notification::{FolderNotification, folder_notification_builder};
use collab_document::blocks::DocumentData;
use collab_document::document::Document;
use collab_document::document_data::default_document_data;
use collab_entity::CollabType;
use collab_folder::hierarchy_builder::{NestedChildViewBuilder, ParentChildViews};
use collab_folder::{Folder, SpacePermission, View, ViewLayout};
use collab_importer::imported_collab::{ImportType, ImportedCollab};
use collab_importer::notion::{ImportedInfo, NotionImporter, file::NotionFile, page::NotionPage};
use collab_integrate::CollabKVAction;
use collab_plugins::local_storage::kv::KVTransactionDB;
use flowy_error::{ErrorCode, FlowyError, FlowyResult, internal_error};
use flowy_user_pub::entities::Role;
use futures::future::Either;
use percent_encoding::percent_decode_str;
use serde_json::{Value, json};
use std::collections::{HashMap, HashSet, hash_map::Entry};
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
    let application_root = self.user.application_root_dir()?;
    let staging = tempfile::Builder::new()
      .prefix("notion-import-")
      .tempdir_in(&application_root)
      .map_err(internal_error)?;
    let source = extract_notion_archive(path, staging.path()).map_err(internal_error)?;
    let cloud = self.cloud_service()?;
    let host = cloud.attachment_host();
    let is_cloud = !host.is_empty();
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
    let extracted = source.canonicalize().map_err(internal_error)?;
    let mut local_files = None;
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
        let mut converted_page = page.clone();
        retarget_links(&mut converted_page, &existing);
        let converted =
          if let NotionFile::Markdown { resources, .. } = &mut converted_page.notion_file {
            // Keep the original asset targets; our storage layer supplies the final URLs.
            resources.clear();
            converted_page
              .as_document()
              .await
              .map(|(doc, _)| Some(Either::Left(doc)))
          } else {
            converted_page
              .build_imported_collab()
              .await
              .map(|info| info.map(Either::Right))
          };
        match converted {
          Ok(Some(converted)) => {
            kept.insert(page.view_id.clone());
            if let Some(id) = id {
              matched.insert(id.clone());
              notion_ids.insert(page.view_id.clone(), id);
            }
            summary.imported += u32::from(is_source);
            match converted {
              Either::Left(document) => {
                let mut data = document.get_document_data().map_err(internal_error)?;
                drop(document);
                let parent = page.notion_file.file_path().unwrap().parent().unwrap();
                let parent = parent.canonicalize().map_err(internal_error)?;
                remove_exported_title(&mut data, &page.notion_name);
                summary.attachments +=
                  rewrite_assets(&mut data, &extracted, &parent, is_cloud, async |file| {
                    ensure_workspace(self, uid, workspace_id)?;
                    if is_cloud {
                      let handler = self
                        .operation_handlers
                        .get(&ViewLayout::Document)
                        .map(|handler| handler.clone())
                        .ok_or_else(FlowyError::not_support)?;
                      let path = file.to_str().ok_or_else(FlowyError::invalid_data)?;
                      handler
                        .queue_import_attachment(&workspace, &page.view_id, path)
                        .await
                    } else {
                      store_local_attachment(&application_root, &mut local_files, file).await
                    }
                  })
                  .await?;
                let document = Document::create(&page.view_id, data).map_err(internal_error)?;
                objects.push(ImportedCollab {
                  object_id: page.view_id.clone(),
                  collab_type: CollabType::Document,
                  encoded_collab: document.encode_collab().map_err(internal_error)?,
                });
              },
              Either::Right(info) => {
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
    if let Some(files) = local_files {
      let _ = files.keep();
    }
    self.publish_private_views().await;
    Ok(summary)
  }
}

fn remove_exported_title(data: &mut DocumentData, title: &str) {
  let root_children = &data.blocks[&data.page_id].children;
  let Some(id) = data
    .meta
    .children_map
    .get(root_children)
    .and_then(|children| children.first())
  else {
    return;
  };
  let heading = &data.blocks[id];
  if heading.ty != "heading"
    || heading.data.get("level").and_then(Value::as_u64) != Some(1)
    || data
      .meta
      .children_map
      .get(&heading.children)
      .is_some_and(|children| !children.is_empty())
  {
    return;
  }
  let Some((text_map, text_id)) = data
    .meta
    .text_map
    .as_mut()
    .zip(heading.external_id.as_ref())
  else {
    return;
  };
  let Some(delta) = text_map
    .get(text_id)
    .and_then(|text| serde_json::from_str::<Vec<Value>>(text).ok())
  else {
    return;
  };
  let text: String = delta
    .iter()
    .filter_map(|op| op.get("insert")?.as_str())
    .collect();
  if text.trim() == title {
    text_map.remove(text_id);
    let id = data
      .meta
      .children_map
      .get_mut(root_children)
      .unwrap()
      .remove(0);
    data.blocks.remove(&id);
  }
}

async fn rewrite_assets(
  data: &mut DocumentData,
  root: &Path,
  parent: &Path,
  is_cloud: bool,
  mut store: impl AsyncFnMut(&Path) -> FlowyResult<String>,
) -> FlowyResult<u32> {
  let mut stored = HashMap::new();
  let text_map = &mut data.meta.text_map;
  for block in data.blocks.values_mut() {
    let image = block.ty == "image";
    let file = if image {
      block
        .data
        .get("url")
        .and_then(Value::as_str)
        .and_then(|url| archive_asset(root, parent, url))
    } else if block.ty == "paragraph"
      && data
        .meta
        .children_map
        .get(&block.children)
        .is_none_or(Vec::is_empty)
    {
      block.external_id.as_ref()
        .and_then(|id| text_map.as_ref()?.get(id))
        .and_then(|text| archive_asset(root, parent, &standalone_link(text)?))
        // A local page link is not an attachment, even if the importer did not recognise it.
        .filter(|path| !matches!(path.extension().and_then(|ext| ext.to_str()), Some("md" | "csv")))
    } else {
      None
    };
    let Some(file) = file else { continue };
    let name = file.file_name().unwrap().to_string_lossy().into_owned();
    let url = match stored.entry(file) {
      Entry::Occupied(entry) => entry.into_mut(),
      Entry::Vacant(entry) => {
        let url = store(entry.key()).await?;
        entry.insert(url)
      },
    };
    if image {
      block.data.insert("url".into(), json!(url));
      block.data.insert("name".into(), json!(name));
      // The editor uses 0 for a local image, 1 for an authenticated cloud image.
      block
        .data
        .insert("image_type".into(), json!(i32::from(is_cloud)));
    } else {
      if let Some((text_map, id)) = text_map.as_mut().zip(block.external_id.take()) {
        text_map.remove(&id);
      }
      block.external_type = None;
      block.ty = "file".into();
      block.data = HashMap::from([
        ("url".into(), json!(url)),
        ("name".into(), json!(name)),
        ("url_type".into(), json!(if is_cloud { 2 } else { 0 })),
      ]);
    }
  }
  Ok(stored.len() as u32)
}

fn standalone_link(text: &str) -> Option<String> {
  if !text.contains("\"href\"") {
    return None;
  }
  let delta: Vec<Value> = serde_json::from_str(text).ok()?;
  let href = "/attributes/href";
  let first = delta.first()?.pointer(href)?;
  if delta.iter().all(|op| op.pointer(href) == Some(first)) {
    return first.as_str().map(str::to_owned);
  }
  None
}

fn archive_asset(root: &Path, parent: &Path, target: &str) -> Option<PathBuf> {
  if target.contains(['#', '?']) {
    return None;
  }
  let decoded = percent_decode_str(target).decode_utf8().ok()?;
  if decoded.contains([':', '\\']) || !parent.starts_with(root) {
    return None;
  }
  let mut path = parent.to_path_buf();
  for component in Path::new(decoded.as_ref()).components() {
    match component {
      Component::Normal(name) => path.push(name),
      Component::CurDir => {},
      Component::ParentDir if path != root => {
        path.pop();
      },
      _ => return None,
    }
  }
  path.is_file().then_some(path)
}

async fn store_local_attachment(
  application_root: &Path,
  files: &mut Option<tempfile::TempDir>,
  source: &Path,
) -> FlowyResult<String> {
  let folder = match files {
    Some(folder) => folder,
    None => {
      let directory = application_root.join("files");
      fs::create_dir_all(&directory).map_err(internal_error)?;
      files.insert(
        tempfile::Builder::new()
          .prefix("notion-")
          .tempdir_in(directory)
          .map_err(internal_error)?,
      )
    },
  };
  let mut path = folder.path().join(Uuid::new_v4().to_string());
  if let Some(ext) = source.extension() {
    path.set_extension(ext);
  }
  tokio::fs::copy(source, &path)
    .await
    .map_err(internal_error)?;
  Ok(path.to_string_lossy().into_owned())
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
  async fn notion_archive_rewrites_cloud_media_but_keeps_other_links_and_headings() {
    let temp = tempfile::tempdir().unwrap();
    let archive = temp.path().join("Notion.zip");
    let mut zip = zip::ZipWriter::new(File::create(&archive).unwrap());
    for (name, body) in [
      (
        "Page 11111111111111111111111111111111.md",
        "# Page\n\n# Section\n\n![Screenshot](media/%E5%9B%BE%20%E7%89%87.png)\n\n[Download](media/archive.zip)\n\n[Download again](./media/archive.zip)\n\nKeep [this inline](media/archive.zip).\n\n[Missing](missing.zip)\n\n[Remote](https://example.com/archive.zip)\n\n[Outside](%2e%2e/Notion.zip)",
      ),
      ("media/图 片.png", "image bytes"),
      ("media/archive.zip", "attachment bytes"),
    ] {
      zip.start_file(name, SimpleFileOptions::default()).unwrap();
      zip.write_all(body.as_bytes()).unwrap();
    }
    zip.finish().unwrap();
    let root = extract_notion_archive(&archive, temp.path()).unwrap();
    let workspace_id = Uuid::new_v4().to_string();
    let host = "https://cloud.example";
    let export = NotionImporter::new(1, &root, &workspace_id, host.to_string())
      .unwrap()
      .import()
      .await
      .unwrap();
    let page = source_pages(export.views())
      .find(|page| page.notion_file.is_markdown())
      .unwrap();
    let (document, _) = page.as_document().await.unwrap();
    let mut data = document.get_document_data().unwrap();
    remove_exported_title(&mut data, &page.notion_name);
    let root = root.canonicalize().unwrap();
    let prefix = format!(
      "{host}/api/file_storage/{workspace_id}/v1/blob/{}/",
      page.view_id
    );
    let count = rewrite_assets(&mut data, &root, &root, true, async |path| {
      let contents = fs::read_to_string(path).unwrap();
      Ok(format!(
        "{prefix}{}",
        if contents == "image bytes" {
          "image.png"
        } else {
          assert_eq!(contents, "attachment bytes");
          "archive.zip"
        }
      ))
    })
    .await
    .unwrap();
    assert_eq!(count, 2);
    let root_children = &data.meta.children_map[&data.blocks[&data.page_id].children];
    let blocks: Vec<_> = root_children.iter().map(|id| &data.blocks[id]).collect();
    assert_eq!(
      blocks
        .iter()
        .map(|block| block.ty.as_str())
        .collect::<Vec<_>>(),
      [
        "heading",
        "image",
        "file",
        "file",
        "paragraph",
        "paragraph",
        "paragraph",
        "paragraph"
      ]
    );
    assert_eq!(blocks[1].data["image_type"], 1);
    assert_eq!(blocks[1].data["name"], "图 片.png");
    assert_eq!(blocks[1].data["url"], format!("{prefix}image.png"));
    for block in &blocks[2..4] {
      assert_eq!(block.data["url_type"], 2);
      assert_eq!(block.data["name"], "archive.zip");
      assert_eq!(block.data["url"], format!("{prefix}archive.zip"));
    }
    let text = |index: usize| {
      &data.meta.text_map.as_ref().unwrap()[blocks[index].external_id.as_ref().unwrap()]
    };
    assert!(text(0).contains("Section"));
    assert!(text(4).contains("this inline"));
    assert!(text(5).contains("missing.zip"));
    assert!(text(6).contains("https://example.com/archive.zip"));
    assert!(text(7).contains("%2e%2e/Notion.zip"));
  }
}
