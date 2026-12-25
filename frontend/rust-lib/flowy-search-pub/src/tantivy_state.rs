use collab_folder::ViewIcon;
use std::fs;
use std::path::PathBuf;
use tantivy::directory::MmapDirectory;
use tantivy::query::{BooleanQuery, BoostQuery, Occur, Query, RegexQuery};
use tantivy::schema::Value;
use tantivy::{Index, IndexReader, IndexWriter, TantivyDocument, Term};
use tracing::{error, trace, warn};
use uuid::Uuid;

use crate::entities::{ResultIcon, TanvitySearchResponseItem};
use crate::schema::LocalSearchTantivySchema;
use flowy_error::{FlowyError, FlowyResult};

/// Holds the Tantivy index state for a workspace's documents.
pub struct DocumentTantivyState {
  pub path: PathBuf,
  pub index: Index,
  pub schema: LocalSearchTantivySchema,
  pub writer: IndexWriter,
  pub reader: IndexReader,
  pub workspace_id: Uuid,
  // Cached fields for better performance
  field_workspace_id: tantivy::schema::Field,
  field_object_id: tantivy::schema::Field,
  field_content: tantivy::schema::Field,
  field_name: tantivy::schema::Field,
  field_icon: tantivy::schema::Field,
  field_icon_type: tantivy::schema::Field,
}

impl DocumentTantivyState {
  pub fn new(workspace_id: &Uuid, path: PathBuf) -> FlowyResult<Self> {
    let index_path = path.join(workspace_id.to_string()).join("documents");
    if !index_path.exists() {
      fs::create_dir_all(&index_path).map_err(|e| {
        error!("Failed to create index directory: {:?}", e);
        FlowyError::internal().with_context("Failed to create folder index")
      })?;
    }

    let schema = LocalSearchTantivySchema::new();
    let dir = MmapDirectory::open(&index_path)?;
    let index = Index::open_or_create(dir, schema.0.clone())?;
    let writer = index.writer(15_000_000)?; // 15 MB buffer
    let reader = index.reader()?;

    // Cache field lookups
    let field_workspace_id = schema
      .0
      .get_field(LocalSearchTantivySchema::WORKSPACE_ID)
      .map_err(|_| FlowyError::internal().with_context("workspace_id field missing"))?;
    let field_object_id = schema
      .0
      .get_field(LocalSearchTantivySchema::OBJECT_ID)
      .map_err(|_| FlowyError::internal().with_context("object_id field missing"))?;
    let field_content = schema
      .0
      .get_field(LocalSearchTantivySchema::CONTENT)
      .map_err(|_| FlowyError::internal().with_context("content field missing"))?;
    let field_name = schema
      .0
      .get_field(LocalSearchTantivySchema::NAME)
      .map_err(|_| FlowyError::internal().with_context("name field missing"))?;
    let field_icon = schema
      .0
      .get_field(LocalSearchTantivySchema::ICON)
      .map_err(|_| FlowyError::internal().with_context("icon field missing"))?;
    let field_icon_type = schema
      .0
      .get_field(LocalSearchTantivySchema::ICON_TYPE)
      .map_err(|_| FlowyError::internal().with_context("icon_type field missing"))?;

    Ok(Self {
      path,
      index,
      schema,
      writer,
      reader,
      workspace_id: *workspace_id,
      field_workspace_id,
      field_object_id,
      field_content,
      field_name,
      field_icon,
      field_icon_type,
    })
  }

  pub fn add_document(
    &mut self,
    id: &str,
    content: Option<String>,
    name: Option<String>,
    icon: Option<ViewIcon>,
  ) -> FlowyResult<()> {
    match content {
      None => {
        self.add_document_metadata(id, name, icon)?;
      },
      Some(content) => {
        self.add_document_content(id, content, name, icon)?;
      },
    }
    Ok(())
  }

  fn add_document_content(
    &mut self,
    id: &str,
    content: String,
    name: Option<String>,
    icon: Option<ViewIcon>,
  ) -> FlowyResult<()> {
    trace!("[Tantivy] Adding document with id:{}, name:{:?}", id, name);
    let term = Term::from_field_text(self.field_object_id, id);
    let searcher = self.reader.searcher();
    let query =
      tantivy::query::TermQuery::new(term.clone(), tantivy::schema::IndexRecordOption::Basic);
    let top_docs = searcher.search(&query, &tantivy::collector::TopDocs::with_limit(1))?;

    let (existing_name, existing_icon) = if let Some((_score, doc_address)) = top_docs.first() {
      let retrieved: TantivyDocument = searcher.doc(*doc_address)?;

      // Get existing name if needed
      let existing_name = if name.is_none() {
        retrieved
          .get_first(self.field_name)
          .and_then(|v| v.as_str())
          .map(|s| s.to_string())
      } else {
        None
      };

      // Get existing icon if needed
      let existing_icon = if icon.is_none() {
        let icon_value = retrieved
          .get_first(self.field_icon)
          .and_then(|v| v.as_str())
          .map(|s| s.to_string());

        if let Some(icon_value) = icon_value {
          let icon_type_str = retrieved
            .get_first(self.field_icon_type)
            .and_then(|v| v.as_str())
            .unwrap_or_default();

          let icon_type = icon_type_str.parse::<u8>().unwrap_or_default();

          // Recreate the ViewIcon from stored values
          Some(ViewIcon {
            value: icon_value,
            ty: icon_type.into(),
          })
        } else {
          None
        }
      } else {
        None
      };

      (existing_name, existing_icon)
    } else {
      (None, None)
    };

    // Delete existing document with same ID
    self.writer.delete_term(term);

    // Use existing values if new ones not provided
    let final_name = name.or(existing_name);
    let final_icon = icon.or(existing_icon);

    // Ensure we have a name
    let document_name = final_name.unwrap_or_else(|| String::from("Untitled"));

    // Create base document with required fields
    let mut doc_builder = tantivy::doc!(
        self.field_workspace_id => self.workspace_id.to_string(),
        self.field_object_id => id,
        self.field_content => content,
        self.field_name => document_name
    );

    // Only add icon fields if icon is present
    if let Some(view_icon) = final_icon {
      doc_builder.add_text(self.field_icon, view_icon.value);
      doc_builder.add_text(self.field_icon_type, (view_icon.ty as u8).to_string());
    }

    self.writer.add_document(doc_builder)?;
    self.writer.commit()?;
    // commit 只写入新 segment，已创建的 IndexReader 需要 reload 才能看到。
    self.reader.reload()?;

    Ok(())
  }

  pub fn add_document_metadata(
    &mut self,
    id: &str,
    name: Option<String>,
    icon: Option<ViewIcon>,
  ) -> FlowyResult<()> {
    let term = Term::from_field_text(self.field_object_id, id);
    let searcher = self.reader.searcher();
    let query =
      tantivy::query::TermQuery::new(term.clone(), tantivy::schema::IndexRecordOption::Basic);

    // Search for the document
    let top_docs = searcher.search(&query, &tantivy::collector::TopDocs::with_limit(1))?;

    let (existing_content, existing_name, existing_icon) =
      if let Some((_score, doc_address)) = top_docs.first() {
        let retrieved: TantivyDocument = searcher.doc(*doc_address)?;

        // Get existing content
        let content = retrieved
          .get_first(self.field_content)
          .and_then(|v| v.as_str())
          .unwrap_or_default()
          .to_string();

        // Get existing name if needed
        let existing_name = if name.is_none() {
          retrieved
            .get_first(self.field_name)
            .and_then(|v| v.as_str())
            .map(|s| s.to_string())
        } else {
          None
        };

        // Get existing icon if needed
        let existing_icon = if icon.is_none() {
          let icon_value = retrieved
            .get_first(self.field_icon)
            .and_then(|v| v.as_str())
            .map(|s| s.to_string());

          if let Some(icon_value) = icon_value {
            let icon_type_str = retrieved
              .get_first(self.field_icon_type)
              .and_then(|v| v.as_str())
              .unwrap_or_default();

            let icon_type = icon_type_str.parse::<u8>().unwrap_or_default();

            Some(ViewIcon {
              value: icon_value,
              ty: icon_type.into(),
            })
          } else {
            None
          }
        } else {
          None
        };

        (content, existing_name, existing_icon)
      } else {
        (String::new(), None, None)
      };

    // Use existing values if new ones not provided
    let final_name = name.or(existing_name);
    let final_icon = icon.or(existing_icon);

    // Ensure we have a name
    let document_name = final_name.unwrap_or_else(|| String::from("Untitled"));

    // Delete existing document
    self.writer.delete_term(term);

    // Create base document with required fields
    let mut doc_builder = tantivy::doc!(
        self.field_workspace_id => self.workspace_id.to_string(),
        self.field_object_id => id,
        self.field_content => existing_content,
        self.field_name => document_name
    );

    // Only add icon fields if icon is present
    if let Some(view_icon) = final_icon {
      doc_builder.add_text(self.field_icon, view_icon.value);
      doc_builder.add_text(self.field_icon_type, (view_icon.ty as u8).to_string());
    }

    self.writer.add_document(doc_builder)?;
    self.writer.commit()?;
    // commit 只写入新 segment，已创建的 IndexReader 需要 reload 才能看到。
    self.reader.reload()?;

    Ok(())
  }

  pub fn delete_workspace(&mut self, workspace_id: &Uuid) -> FlowyResult<()> {
    let term = Term::from_field_text(self.field_workspace_id, &workspace_id.to_string());
    self.writer.delete_term(term);
    self.writer.commit()?;
    // commit 只写入新 segment，已创建的 IndexReader 需要 reload 才能看到。
    self.reader.reload()?;

    Ok(())
  }

  /// Delete a document (all fields) matching this `object_id`
  pub fn delete_document(&mut self, id: &str) -> FlowyResult<()> {
    trace!("[Tantivy] delete document with id: {}", id);
    let term = Term::from_field_text(self.field_object_id, id);
    self.writer.delete_term(term);
    self.writer.commit()?;
    // commit 只写入新 segment，已创建的 IndexReader 需要 reload 才能看到。
    self.reader.reload()?;

    Ok(())
  }

  pub fn delete_documents(&mut self, ids: &[String]) -> FlowyResult<()> {
    trace!("[Tantivy] delete documents with ids: {:?}", ids);
    for id in ids {
      let term = Term::from_field_text(self.field_object_id, id);
      self.writer.delete_term(term);
    }
    self.writer.commit()?;
    // commit 只写入新 segment，已创建的 IndexReader 需要 reload 才能看到。
    self.reader.reload()?;

    Ok(())
  }

  pub fn search(
    &self,
    workspace_id: &Uuid,
    query: &str,
    object_ids: Option<Vec<String>>,
    limit: usize,
    score_threshold: f32,
  ) -> FlowyResult<Vec<TanvitySearchResponseItem>> {
    let workspace_id = workspace_id.to_string();
    let reader = self.reader.clone();
    let searcher = reader.searcher();

    // Use cached fields for query parser
    let mut qp = tantivy::query::QueryParser::for_index(
      &self.index,
      vec![self.field_content, self.field_name],
    );
    // Enable fuzzy matching for name field (better user experience for typos)
    qp.set_field_fuzzy(self.field_name, true, 2, true);

    let parsed_query = qp.parse_query(query)?;
    let substring_pattern = format!(".*{}.*", regex::escape(&query.to_lowercase()));
    let substring_query = RegexQuery::from_pattern(&substring_pattern, self.field_name)?;
    let mut subqueries: Vec<(Occur, Box<dyn Query>)> = vec![
      (Occur::Should, Box::new(BoostQuery::new(parsed_query, 2.0))),
      (Occur::Should, Box::new(substring_query)),
    ];
    // Tantivy's default tokenizer treats an unspaced Chinese sentence as one term.
    if query.chars().any(|c| ('\u{3400}'..='\u{9fff}').contains(&c)) {
      let body = RegexQuery::from_pattern(&substring_pattern, self.field_content)?;
      subqueries.push((Occur::Should, Box::new(body)));
    }
    let query = BooleanQuery::new(subqueries);
    let top_docs = searcher.search(&query, &tantivy::collector::TopDocs::with_limit(limit))?;

    let mut results = Vec::with_capacity(top_docs.len());
    let mut seen_ids = std::collections::HashSet::new();

    // If object_ids is provided and not empty, create a lookup set for faster filtering
    let object_ids_filter = object_ids.and_then(|ids| {
      if ids.is_empty() {
        None
      } else {
        Some(ids.into_iter().collect::<std::collections::HashSet<_>>())
      }
    });

    for (score, doc_address) in top_docs {
      // Skip results that don't meet the score threshold
      if score < score_threshold {
        continue;
      }

      let retrieved: TantivyDocument = searcher.doc(doc_address)?;
      // Pull out each stored field using cached field references
      let workspace_id_str = retrieved
        .get_first(self.field_workspace_id)
        .and_then(|v| v.as_str())
        .unwrap_or_default()
        .to_string();

      if workspace_id != workspace_id_str {
        warn!(
          "[Tantivy] Document workspace_id mismatch: {} != {}",
          workspace_id, workspace_id_str
        );
        continue;
      }

      let object_id = retrieved
        .get_first(self.field_object_id)
        .and_then(|v| v.as_str())
        .unwrap_or_default()
        .to_string();

      // Skip records with empty object_id and workspace_id
      if object_id.is_empty() && workspace_id_str.is_empty() {
        continue;
      }

      // Apply object_ids filter if present
      if let Some(ref filter) = object_ids_filter {
        if !filter.contains(&object_id) {
          continue;
        }
      }

      // Skip duplicate records based on object_id
      if !seen_ids.insert(object_id.clone()) {
        continue;
      }

      let name = retrieved
        .get_first(self.field_name)
        .and_then(|v| v.as_str())
        .unwrap_or_default()
        .to_string();

      // Get icon value and type
      let icon = {
        let icon_value = retrieved
          .get_first(self.field_icon)
          .and_then(|v| v.as_str())
          .unwrap_or_default()
          .to_string();

        // Only proceed with creating an icon if we have an actual value
        if !icon_value.is_empty() {
          let icon_type_str = retrieved
            .get_first(self.field_icon_type)
            .and_then(|v| v.as_str())
            .unwrap_or_default();

          let icon_type = icon_type_str.parse::<u8>().unwrap_or(0);
          Some(ResultIcon {
            ty: icon_type,
            value: icon_value,
          })
        } else {
          None
        }
      };

      let content = retrieved
        .get_first(self.field_content)
        .and_then(|v| v.as_str())
        .unwrap_or_default()
        .to_string();

      results.push(TanvitySearchResponseItem {
        id: object_id,
        display_name: name,
        icon,
        workspace_id: workspace_id_str,
        content,
        score,
      });
    }

    Ok(results)
  }
}

#[cfg(test)]
mod tests {
  use super::DocumentTantivyState;
  use uuid::Uuid;

  fn state_with_chinese_title() -> (tempfile::TempDir, Uuid, DocumentTantivyState) {
    let temp_dir = tempfile::tempdir().unwrap();
    let workspace_id = Uuid::new_v4();
    let mut state =
      DocumentTantivyState::new(&workspace_id, temp_dir.path().to_path_buf()).unwrap();
    for index in 0..20 {
      state
        .add_document(
          &format!("distractor-{index}"),
          Some("unrelated body content".to_string()),
          Some(format!("干扰文档{index}")),
          None,
        )
        .unwrap();
    }
    state
      .add_document(
        "doc-1",
        Some("unrelated body content".to_string()),
        Some("可乐本地文档".to_string()),
        None,
      )
      .unwrap();
    state.reader.reload().unwrap();
    (temp_dir, workspace_id, state)
  }

  #[test]
  fn title_search_ranks_chinese_middle_substring_within_result_limit() {
    let (_temp_dir, workspace_id, state) = state_with_chinese_title();

    let results = state.search(&workspace_id, "本地", None, 10, 0.4).unwrap();

    assert_eq!(results.first().map(|item| item.id.as_str()), Some("doc-1"));
  }

  #[test]
  fn title_search_ranks_chinese_prefix_substring_first() {
    let (_temp_dir, workspace_id, state) = state_with_chinese_title();

    let results = state.search(&workspace_id, "可乐", None, 10, 0.4).unwrap();

    assert_eq!(results.first().map(|item| item.id.as_str()), Some("doc-1"));
  }

  #[test]
  fn title_search_does_not_match_unrelated_long_text() {
    let (_temp_dir, workspace_id, state) = state_with_chinese_title();

    let results = state
      .search(&workspace_id, "完全无关", None, 10, 0.4)
      .unwrap();

    assert!(results.is_empty());
  }

  #[test]
  fn title_search_finds_pages_without_indexable_content() {
    let temp_dir = tempfile::tempdir().unwrap();
    let workspace_id = Uuid::new_v4();
    let mut state =
      DocumentTantivyState::new(&workspace_id, temp_dir.path().to_path_buf()).unwrap();

    for (id, title) in [
      ("grid-1", "客户跟进表格"),
      ("board-1", "研发任务看板"),
      ("calendar-1", "产品发布日历"),
      ("chat-1", "产品讨论聊天"),
    ] {
      state
        .add_document(id, None, Some(title.to_string()), None)
        .unwrap();
    }
    state.reader.reload().unwrap();

    for (query, expected_id) in [
      ("表格", "grid-1"),
      ("看板", "board-1"),
      ("日历", "calendar-1"),
      ("聊天", "chat-1"),
    ] {
      let results = state.search(&workspace_id, query, None, 10, 0.4).unwrap();
      assert_eq!(
        results.first().map(|item| item.id.as_str()),
        Some(expected_id)
      );
    }
  }

  #[test]
  fn content_is_searchable_right_after_add_without_manual_reload() {
    let temp_dir = tempfile::tempdir().unwrap();
    let workspace_id = Uuid::new_v4();
    let mut state =
      DocumentTantivyState::new(&workspace_id, temp_dir.path().to_path_buf()).unwrap();

    state
      .add_document(
        "doc-content",
        Some("马同学 和 小马笔记团队喜欢苹果".to_string()),
        Some("无关标题".to_string()),
        None,
      )
      .unwrap();

    // 不手动 reload：生产环境依赖 add_document 内部的 reader.reload()
    let substring = state.search(&workspace_id, "苹果", None, 10, 0.4).unwrap();
    assert_eq!(substring.first().unwrap().id, "doc-content");
    let results = state
      .search(&workspace_id, "马同学", None, 10, 0.4)
      .unwrap();

    assert_eq!(
      results.first().map(|item| item.id.as_str()),
      Some("doc-content")
    );
  }
}
