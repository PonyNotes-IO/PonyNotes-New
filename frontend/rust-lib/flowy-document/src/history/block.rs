use collab::preclude::{Map, MapExt, MapRef, TransactionMut};
use collab_document::blocks::{Block, DocumentData, TextDelta};
use collab_document::document::DocumentBody;
use flowy_error::{FlowyError, FlowyResult};
use std::collections::HashSet;
use uuid::Uuid;

pub(super) struct BlockPatch {
  update: bool,
  blocks: Vec<(Block, Option<String>, Option<Vec<TextDelta>>)>,
}

fn conflict() -> FlowyError {
  FlowyError::invalid_data().with_context("history_block_conflict")
}

fn children<'a>(doc: &'a DocumentData, block: &Block) -> &'a [String] {
  doc
    .meta
    .children_map
    .get(&block.children)
    .map_or(&[], Vec::as_slice)
}

impl BlockPatch {
  // Validate the entire change before starting a Yrs transaction: dropping it commits.
  pub(super) fn prepare(
    current: &DocumentData,
    source: &DocumentData,
    id: &str,
  ) -> FlowyResult<Self> {
    let selected = source.blocks.get(id).ok_or_else(conflict)?;
    if id == source.page_id || id == current.page_id || id.is_empty() {
      return Err(conflict());
    }
    let parent = source.blocks.get(&selected.parent).ok_or_else(conflict)?;
    let siblings = children(source, parent);
    let index = siblings.iter().position(|s| s == id).ok_or_else(conflict)?;
    let mut block = selected.clone();
    let live = current.blocks.get(id);
    let previous = if let Some(live) = live {
      // Keep this block's current position and all its independently edited children.
      block.parent.clone_from(&live.parent);
      block.children.clone_from(&live.children);
      None
    } else {
      if parent.id == source.page_id {
        block.parent.clone_from(&current.page_id);
      }
      let destination = current.blocks.get(&block.parent).ok_or_else(conflict)?;
      let anchors = children(current, destination);
      siblings[..index]
        .iter()
        .rev()
        .find(|s| anchors.contains(s))
        .cloned()
    };
    let mut blocks = Vec::new();
    let mut pending = vec![(block, previous)];
    let mut visited = HashSet::new();
    while let Some((mut block, previous)) = pending.pop() {
      if block.ty == "page" || block.id.is_empty() || !visited.insert(block.id.clone()) {
        return Err(conflict());
      }
      if live.is_none() {
        if current.blocks.contains_key(&block.id) {
          return Err(conflict());
        }
        let nested = children(source, &block);
        for (i, child) in nested.iter().enumerate().rev() {
          let child = source.blocks.get(child).ok_or_else(conflict)?;
          if child.parent != block.id {
            return Err(conflict());
          }
          pending.push((child.clone(), i.checked_sub(1).map(|i| nested[i].clone())));
        }
        block.children = Uuid::new_v4().to_string();
      }
      let delta = if block.external_type.as_deref() == Some("text") {
        let text = block
          .external_id
          .as_ref()
          .and_then(|key| source.meta.text_map.as_ref()?.get(key))
          .ok_or_else(conflict)?;
        let delta: Vec<TextDelta> = serde_json::from_str(text).map_err(|_| conflict())?;
        if !delta.iter().all(|op| matches!(op, TextDelta::Inserted(..))) {
          return Err(conflict());
        }
        let reusable = live
          .filter(|b| b.external_type.as_deref() == Some("text"))
          .and_then(|b| b.external_id.as_ref())
          .filter(|key| {
            !current
              .blocks
              .values()
              .any(|b| b.id != id && b.external_id.as_ref() == Some(key))
          });
        block.external_id = Some(
          reusable
            .cloned()
            .unwrap_or_else(|| Uuid::new_v4().to_string()),
        );
        Some(delta)
      } else {
        None
      };
      blocks.push((block, previous, delta));
    }
    Ok(Self {
      update: live.is_some(),
      blocks,
    })
  }

  pub(super) fn apply(self, body: &DocumentBody, txn: &mut TransactionMut) -> FlowyResult<()> {
    for (block, previous, delta) in self.blocks {
      let text_id = block.external_id.clone();
      if self.update {
        let blocks: MapRef = body.root.get_with_txn(txn, "blocks").ok_or_else(conflict)?;
        let map: MapRef = blocks.get_with_txn(txn, &block.id).ok_or_else(conflict)?;
        // The high-level update API cannot change type or clear an external reference.
        map.try_update(txn, "ty", block.ty);
        map.try_update(txn, "data", serde_json::to_string(&block.data)?);
        map.try_update(txn, "external_id", block.external_id);
        map.try_update(txn, "external_type", block.external_type);
      } else {
        body.insert_block(txn, block, previous)?;
      }
      if let (Some(text_id), Some(delta)) = (text_id, delta) {
        body.text_operation.set_delta(txn, &text_id, delta);
      }
    }
    Ok(())
  }
}
