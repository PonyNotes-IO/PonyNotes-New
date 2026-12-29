use collab_folder::ViewLayout;
use event_integration_test::EventIntegrationTest;
use flowy_folder::entities::{ViewLayoutPB, ViewPB};
use flowy_folder::publish_util::view_pb_to_publish_view;
use flowy_folder::view_operation::GatherEncodedCollab;
use flowy_folder_pub::entities::{
  PublishDocumentPayload, PublishPayload, PublishViewInfo, PublishViewMeta, PublishViewMetaData,
};
use uuid::Uuid;

async fn mock_single_document_view_publish_payload(
  test: &EventIntegrationTest,
  view: &ViewPB,
  publish_name: String,
) -> Vec<PublishPayload> {
  let view_id = &view.id;
  let layout: ViewLayout = view.layout.clone().into();
  let view_encoded_collab = test.gather_encode_collab_from_disk(view_id, layout).await;
  let publish_view_info = PublishViewInfo {
    view_id: view_id.to_string(),
    name: view.name.to_string(),
    icon: None,
    layout: ViewLayout::Document,
    extra: None,
    created_by: view.created_by,
    last_edited_by: view.last_edited_by,
    last_edited_time: view.last_edited,
    created_at: view.create_time,
    child_views: None,
  };

  let data = match view_encoded_collab {
    GatherEncodedCollab::Document(doc) => doc.doc_state.to_vec(),
    _ => panic!("Expected document collab"),
  };

  vec![PublishPayload::Document(PublishDocumentPayload {
    meta: PublishViewMeta {
      metadata: PublishViewMetaData {
        view: publish_view_info.clone(),
        child_views: vec![],
        ancestor_views: vec![publish_view_info],
      },
      view_id: view_id.to_string(),
      publish_name,
    },
    data,
  })]
}

async fn create_single_document(test: &EventIntegrationTest, view_id: &str, name: &str) {
  test
    .create_orphan_view(name, view_id, ViewLayoutPB::Document)
    .await;
}

async fn create_nested_document(test: &EventIntegrationTest, view_id: &str, name: &str) {
  create_single_document(test, view_id, name).await;
  let child_name = "Child View";
  test.create_view(view_id, child_name.to_string()).await;
}
#[tokio::test]
async fn single_document_get_publish_view_payload_test() {
  let test = EventIntegrationTest::new_anon().await;
  let view_id = Uuid::new_v4().to_string();
  let name = "Orphan View";
  create_single_document(&test, &view_id, name).await;
  let view = test.get_view(&view_id).await;
  let payload = test.get_publish_payload(&view_id).await;

  let expect_payload = mock_single_document_view_publish_payload(
    &test,
    &view,
    format!("{}-{}", "Orphan-View", view_id),
  )
  .await;

  assert_eq!(payload, expect_payload);
}

#[tokio::test]
async fn nested_document_get_publish_view_payload_test() {
  let test = EventIntegrationTest::new_anon().await;
  let name = "Orphan View";
  let view_id = Uuid::new_v4().to_string();
  create_nested_document(&test, &view_id, name).await;
  let view = test.get_view(&view_id).await;
  let payload = test.get_publish_payload(&view_id).await;

  let mut expect_payload = mock_single_document_view_publish_payload(
    &test,
    &view,
    format!("{}-{}", "Orphan-View", view_id),
  )
  .await;
  if let Some(PublishPayload::Document(p)) = expect_payload.first_mut() {
    p.meta.metadata.child_views = view
      .child_views
      .iter()
      .map(view_pb_to_publish_view)
      .collect();
  }

  assert_eq!(payload.len(), 1);
  assert_eq!(payload, expect_payload);
}
