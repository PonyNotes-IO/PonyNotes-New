import 'package:appflowy/plugins/document/application/document_bloc.dart';
import 'package:appflowy/plugins/document/application/document_service.dart';
import 'package:appflowy_backend/document_sessions.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy_backend/protobuf/flowy-document/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:fixnum/fixnum.dart';
import 'package:protobuf/protobuf.dart';

String historyErrorText(Object value) {
  if (value is InvalidProtocolBufferException) {
    return 'versionHistory.componentMismatch'.tr();
  }
  if (value is FlowyError) {
    for (final entry in const {
      'version_history_unavailable': 'membershipRequired',
      'cloud_storage_full': 'storageFull',
      'history_document_changed': 'documentChanged',
      'history_block_conflict': 'blockConflict',
    }.entries) {
      if (value.msg.contains(entry.key)) {
        return 'versionHistory.${entry.value}'.tr();
      }
    }
  }
  return 'versionHistory.failed'.tr();
}

String historySaveMessage(DocumentSnapshotMetaPB snapshot) =>
    (snapshot.reused ? 'versionHistory.alreadySaved' : 'versionHistory.saved')
        .tr();

class VersionHistoryService {
  VersionHistoryService({this.workspaceId});

  final String? workspaceId;

  Future<DocumentHistoryIndexPB> listDocuments({
    required String search,
    required String workspace,
    DocumentHistorySummaryPB? after,
  }) async {
    final result = await DocumentEventListDocumentsWithHistory(
      DocumentHistoryIndexQueryPB(
        search: search,
        workspaceId: workspace,
        before: after?.latestVersionAt ?? Int64.ZERO,
        beforeDocument: after?.documentId ?? '',
      ),
    ).send();
    return result.fold((value) => value, (error) => throw error);
  }

  Future<DocumentHistoryListPB> list(
    String documentId, {
    int offset = 0,
  }) async {
    final result = await DocumentEventListDocumentVersions(
      DocumentHistoryQueryPB(
        documentId: documentId,
        workspaceId: workspaceId,
        offset: offset,
      ),
    ).send();
    return result.fold((value) => value, (error) => throw error);
  }

  Future<DocumentSnapshotMetaPB> save(String documentId) =>
      _withEditableDocument(documentId, () async {
        final result = await DocumentEventSaveDocumentVersion(
          DocumentHistoryQueryPB(
            documentId: documentId,
            workspaceId: workspaceId,
          ),
        ).send();
        return result.fold((value) => value, (error) => throw error);
      });

  Future<DocumentDataPB> get(String documentId, String snapshotId) async {
    final result = await DocumentEventGetDocumentVersion(
      DocumentHistoryQueryPB(
        documentId: documentId,
        workspaceId: workspaceId,
        snapshotId: snapshotId,
      ),
    ).send();
    return result.fold((value) => value, (error) => throw error);
  }

  Future<DocumentDataPB> readCurrent(String documentId) async {
    await DocumentBloc.flushPendingChanges();
    final result = await DocumentService().getDocument(
      documentId: documentId,
      workspaceId: workspaceId,
    );
    return result.fold((value) => value, (error) => throw error);
  }

  Future<DocumentSnapshotMetaPB> restore(
    String documentId,
    String snapshotId, {
    DocumentDataPB? expected,
  }) =>
      _withEditableDocument(documentId, () async {
        final result = await DocumentEventRestoreDocumentVersion(
          DocumentHistoryQueryPB(
            documentId: documentId,
            workspaceId: workspaceId,
            snapshotId: snapshotId,
            expected: expected,
          ),
        ).send();
        return result.fold((value) => value, (error) => throw error);
      });

  Future<DocumentSnapshotMetaPB> restoreBlock(
    String documentId,
    String snapshotId,
    String blockId, {
    required DocumentDataPB expected,
  }) =>
      _withEditableDocument(documentId, () async {
        final result = await DocumentEventRestoreDocumentBlock(
          DocumentHistoryQueryPB(
            documentId: documentId,
            workspaceId: workspaceId,
            snapshotId: snapshotId,
            blockId: blockId,
            expected: expected,
          ),
        ).send();
        return result.fold((value) => value, (error) => throw error);
      });

  Future<DocumentSnapshotMetaPB> _withEditableDocument(
    String documentId,
    Future<DocumentSnapshotMetaPB> Function() perform,
  ) async {
    await DocumentBloc.flushPendingChanges();
    if (workspaceId == null) return perform();

    final service = DocumentService();
    await DocumentSessions.retain(documentId);
    try {
      final opened = await service.openDocument(
        documentId: documentId,
        workspaceId: workspaceId,
      );
      opened.fold((_) {}, (error) => throw error);
      return await perform();
    } finally {
      if (await DocumentSessions.release(documentId)) {
        await service.closeDocument(viewId: documentId);
      }
    }
  }
}
