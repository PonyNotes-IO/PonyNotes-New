import 'package:appflowy/core/notification/folder_notification.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/protobuf.dart';
import 'package:appflowy_result/appflowy_result.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

class ImportPayload {
  ImportPayload({
    required this.name,
    required this.data,
    required this.layout,
  });

  final String name;
  final List<int> data;
  final ViewLayoutPB layout;
}

class ImportBackendService {
  static Future<FlowyResult<RepeatedViewPB, FlowyError>> importPages(
    String parentViewId,
    List<ImportItemPayloadPB> values,
  ) async {
    final request = ImportPayloadPB(
      parentViewId: parentViewId,
      items: values,
    );

    return FolderEventImportData(request).send();
  }

  static Future<FlowyResult<void, FlowyError>> importZipFiles(
    List<ImportZipPB> values,
  ) async {
    for (final value in values) {
      final result = await FolderEventImportZipFile(value).send();
      if (result.isFailure) {
        return result;
      }
    }
    return FlowyResult.success(null);
  }

  static Future<FlowyResult<ImportZipTaskPB, FlowyError>> startZipImport(
    String filePath,
  ) =>
      FolderEventStartZipImport(ImportZipPB(filePath: filePath)).send();

  static Future<FlowyResult<ImportZipStatusPB, FlowyError>> getZipImportStatus(
    ImportZipTaskPB task,
  ) =>
      FolderEventGetZipImportStatus(task).send();

  static Future<FlowyResult<ImportSummaryPB, FlowyError>> importNotionArchive(
    String filePath,
    ValueChanged<NotionImportProgressPB> onProgress,
  ) async {
    final taskId = const Uuid().v4();
    final listener = FolderNotificationListener(
      objectId: taskId,
      handler: (type, result) {
        if (type != FolderNotification.NotionImportProgress) return;
        result.fold(
          (bytes) => onProgress(NotionImportProgressPB.fromBuffer(bytes)),
          (_) {},
        );
      },
    );
    try {
      return await FolderEventImportNotionArchive(
        ImportNotionArchivePB(filePath: filePath, taskId: taskId),
      ).send();
    } finally {
      await listener.stop();
    }
  }
}
