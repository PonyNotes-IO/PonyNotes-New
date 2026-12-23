import 'dart:convert';

import 'package:appflowy/features/mcp/application/mcp_tools.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/dart-ffi/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-document/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mcp_dart/mcp_dart.dart';
import 'package:protobuf/protobuf.dart' show GeneratedMessage;

void main() {
  final page = ViewPB(id: 'page', parentViewId: 'workspace');
  final current = DocumentDataPB(
    pageId: page.id,
    blocks: {
      'page': BlockPB(id: 'page', ty: 'page', data: '{}', childrenId: 'root'),
      'p': BlockPB(
        id: 'p',
        ty: 'paragraph',
        parentId: page.id,
        data: '{}',
        externalType: 'text',
        externalId: 'delta',
      ),
    },
    meta: MetaPB(
      childrenMap: {'root': ChildrenPB(children: ['p'])},
      textMap: {'delta': '[{"insert":"段落","attributes":{"bold":true,"italic":true}}]'},
    ),
  );
  var changed = false;
  setUp(() {
    changed = false;
    Log.shared.disableLog = true;
    Dispatch.requestProxy = (bytes) async {
      final request = FFIRequest.fromBuffer(bytes);
      GeneratedMessage? result;
      switch (request.event) {
        case 'GetUserProfile':
          result = UserProfilePB(workspaceType: WorkspaceTypePB.LocalW);
        case 'ReadCurrentWorkspace':
          result = WorkspacePB(id: 'workspace');
        case 'ReadWorkspaceViews':
        case 'GetViewAncestors':
          result = RepeatedViewPB(items: [page]);
        case 'ReadPrivateViews':
          result = RepeatedViewPB();
        case 'GetView':
          result = page;
        case 'CloseView':
          break;
        case 'ListDocumentVersions':
          result = DocumentHistoryListPB(blockEdits: [DocumentBlockEditPB(blockId: 'p')]);
        case 'OpenDocument':
        case 'GetDocumentData':
        case 'GetDocumentVersion':
          result = current;
        case 'RestoreDocumentVersion':
          final query = DocumentHistoryQueryPB.fromBuffer(request.payload);
          if (changed || query.expected != current) {
            return FFIResponse(
              code: FFIStatusCode.Err,
              payload: FlowyError(msg: 'history_document_changed').writeToBuffer(),
            ).writeToBuffer();
          }
          result = DocumentSnapshotMetaPB(snapshotId: 'backup');
        default:
          throw StateError('Unexpected event: ${request.event}');
      }
      return FFIResponse(code: FFIStatusCode.Ok, payload: result?.writeToBuffer())
          .writeToBuffer();
    };
    addTearDown(() => Dispatch.requestProxy = null);
  });

  Future<Map<String, dynamic>> call(String action) async {
    final tools = McpTools(
      endpoint: 'test',
      version: 'test',
      confirmOperation: (_, __) async => true,
    );
    final response = await tools.executeTool('document_versions', {
      'workspace_id': 'workspace',
      'page_id': page.id,
      'action': action,
      if (action != 'list_document_versions') 'snapshot_id': 'version',
    });
    return jsonDecode((response.content.single as TextContent).text)
        as Map<String, dynamic>;
  }

  test('an empty snapshot list still exposes items alongside edit metadata', () async {
    final body = await call('list_document_versions');
    expect(body['data']['items'], isEmpty);
    expect(body['data']['blockEdits'].single['blockId'], 'p');
  });

  test('snapshot uses readable blocks and hides internal metadata', () async {
    final body = await call('get_document_version');
    expect(body['blocks'].single['text'], '段落');
    expect(body['blocks'].single['block_id'], 'p');
    expect(body['has_more'], isFalse);
    expect(jsonEncode(body), isNot(contains('textMap')));
  });

  test('restore protects the confirmed content and surfaces concurrent edits', () async {
    final restored = await call('restore_document_version');
    expect(restored['data']['snapshotId'], 'backup');
    changed = true;
    final rejected = await call('restore_document_version');
    expect(rejected['error']['code'], 'content_changed');
  });
}
