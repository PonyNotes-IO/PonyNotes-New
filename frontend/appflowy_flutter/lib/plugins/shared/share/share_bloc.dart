import 'dart:async';
import 'dart:io';

import 'package:appflowy/user/application/user_service.dart';
import 'package:appflowy/workspace/application/export/document_exporter.dart';
import 'package:appflowy/workspace/application/settings/share/export_service.dart';
import 'package:appflowy/workspace/application/view/view_listener.dart';
import 'package:appflowy/workspace/application/view/view_publish_service.dart';
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:appflowy/workspace/presentation/panels/publish_notifier.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/flowy-error/code.pbenum.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:appflowy_result/appflowy_result.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

import 'constants.dart';
import 'publication_activity.dart';

part 'share_bloc.freezed.dart';

class ShareBloc extends Bloc<ShareEvent, ShareState> {
  ShareBloc({
    required this.view,
  }) : super(ShareState.initial()) {
    PublishRefresh.notifier.addListener(_refresh);
    on<ShareEvent>((event, emit) async {
      await event.when(
        initial: () async {
          viewListener = ViewListener(viewId: view.id)
            ..start(
              onViewUpdated: (value) {
                add(ShareEvent.updateViewName(value.name, value.id));
              },
              onViewMoveToTrash: (p0) {
                add(const ShareEvent.setPublishStatus(false));
              },
            );

          add(const ShareEvent.updatePublishStatus());
        },
        share: (type, path) async => _share(
          type,
          path,
          emit,
        ),
        publish: (nameSpace, publishName, selectedViewIds) => _publish(
          nameSpace,
          publishName,
          selectedViewIds,
          emit,
        ),
        unPublish: () async => _unpublish(emit),
        updatePublishStatus: () async => _updatePublishStatus(emit),
        updateViewName: (viewName, viewId) async {
          emit(
            state.copyWith(
              viewName: viewName,
              viewId: viewId,
              updatePathNameResult: null,
              unpublishResult: null,
            ),
          );
        },
        setPublishStatus: (isPublished) {
          emit(
            state.copyWith(
              isPublished: isPublished,
              url: isPublished ? state.url : '',
            ),
          );
        },
        updatePathName: (pathName) async => _updatePathName(
          pathName,
          emit,
        ),
        clearPathNameResult: () async {
          emit(
            state.copyWith(
              updatePathNameResult: null,
            ),
          );
        },
      );
    });
  }

  final ViewPB view;
  bool _publishing = false;
  final _closing = Completer<void>();
  int _revision = 0;
  int _publishedAt = 0;
  ViewListener? viewListener;

  void _refresh() {
    if (!isClosed &&
        !_publishing &&
        state.isPublished != ViewPublishService().isViewPublished(view.id)) {
      add(const ShareEvent.updatePublishStatus());
    }
  }

  late final documentExporter = DocumentExporter(view);

  @override
  Future<void> close() async {
    PublishRefresh.notifier.removeListener(_refresh);
    if (!_closing.isCompleted) _closing.complete();
    await viewListener?.stop();
    return super.close();
  }

  Future<void> _share(
    ShareType type,
    String? path,
    Emitter<ShareState> emit,
  ) async {
    if (ShareType.unimplemented.contains(type)) {
      Log.error('DocumentShareType $type is not implemented');
      return;
    }

    emit(state.copyWith(isLoading: true));

    final result = await _export(type, path);

    emit(
      state.copyWith(
        isLoading: false,
        exportResult: result,
      ),
    );
  }

  Future<void> _publish(
    String nameSpace,
    String publishName,
    List<String> selectedViewIds,
    Emitter<ShareState> emit,
  ) async {
    if (_publishing) return;
    _publishing = true;
    _revision++;
    emit(state.copyWith(publishResult: null, unpublishResult: null));
    try {
      // 获取当前工作区ID
      String workspaceId = state.workspaceId;
      if (workspaceId.isEmpty) {
        workspaceId = await UserBackendService.getCurrentWorkspace().fold(
          (s) => s.id,
          (f) => '',
        );
      }

      if (workspaceId.trim().isEmpty || view.id.trim().isEmpty) {
        throw StateError('Missing publication context');
      }

      if (state.workspaceId != workspaceId) {
        emit(state.copyWith(workspaceId: workspaceId, viewId: view.id));
      }
      // The activity owns the job; closing this dialog only detaches its listener.
      await Future.any<void>([
        PublicationActivity.instance.publish(
          workspaceId: workspaceId,
          view: view,
          publishName: publishName,
          selectedViewIds: selectedViewIds,
        ),
        _closing.future,
      ]);
      if (_closing.isCompleted || emit.isDone) return;
      _publishedAt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      emit(
        state.copyWith(
          isPublished: true,
          publishResult: FlowySuccess(null),
          unpublishResult: null,
          namespace: nameSpace,
          pathName: publishName,
          workspaceId: workspaceId,
          viewId: view.id,
          url: ShareConstants.buildPublishUrl(
            workspaceId: workspaceId,
            viewId: view.id,
          ),
        ),
      );
    } catch (error) {
      if (_closing.isCompleted || emit.isDone) return;
      // Failed updates must not erase the link to the last approved snapshot.
      Log.error('Publish failed: ${error.runtimeType}');
      emit(
        state.copyWith(
          publishResult: FlowyResult.failure(publicationError(error)),
          unpublishResult: null,
        ),
      );
    } finally {
      _publishing = false;
    }
  }

  Future<void> _unpublish(Emitter<ShareState> emit) async {
    if (_publishing) return;
    _publishing = true;
    _revision++;
    emit(state.copyWith(unpublishResult: null));
    try {
      await PublicationActivity.instance.revoke(
        workspaceId: state.workspaceId,
        view: view,
        publishName: state.pathName,
        timestamp: _publishedAt,
      );
      emit(
        state.copyWith(
          isPublished: false,
          publishResult: null,
          unpublishResult: FlowySuccess(null),
          url: '',
        ),
      );
    } catch (error) {
      emit(
        state.copyWith(
          unpublishResult: FlowyResult.failure(
            error is FlowyError ? error : FlowyError(),
          ),
        ),
      );
    } finally {
      _publishing = false;
    }
  }

  Future<void> _updatePublishStatus(Emitter<ShareState> emit) async {
    if (_publishing) return;
    final revision = ++_revision;
    final publishInfo = await ViewBackendService.getPublishInfo(view);
    final enablePublish = await UserBackendService.getCurrentUserProfile().fold(
      (v) => v.workspaceType == WorkspaceTypePB.ServerW,
      (p) => false,
    );

    // skip the "Record not found" error, it's because the view is not published yet
    publishInfo.fold(
      (s) {
        Log.info(
          'get publish info success: $publishInfo for view: ${view.name}(${view.id})',
        );
      },
      (f) {
        if (![
          ErrorCode.RecordNotFound,
          ErrorCode.LocalVersionNotSupport,
        ].contains(f.code)) {
          Log.info(
            'get publish info failed: $f for view: ${view.name}(${view.id})',
          );
        }
      },
    );

    String workspaceId = state.workspaceId;
    if (workspaceId.isEmpty) {
      workspaceId = await UserBackendService.getCurrentWorkspace().fold(
        (s) => s.id,
        (f) => '',
      );
    }

    await PublicationActivity.instance.restore(workspaceId);
    if (revision != _revision || emit.isDone) return;
    if (publishInfo.isFailure &&
        publishInfo.getFailure().code != ErrorCode.RecordNotFound &&
        state.isPublished) {
      return;
    }
    _publishedAt = publishInfo.toNullable()?.publishTimestampSec.toInt() ?? 0;
    final (isPublished, namespace, pathName, url) = publishInfo.fold(
      (s) {
        return (
          // if the unpublishedAtTimestampSec is not set, it means the view is not unpublished.
          !s.hasUnpublishedAtTimestampSec(),
          s.namespace,
          s.publishName,
          s.hasUnpublishedAtTimestampSec()
              ? ''
              : ShareConstants.buildPublishUrl(
                  workspaceId: workspaceId,
                  viewId: view.id,
                ),
        );
      },
      (f) => (false, '', '', ''),
    );

    emit(
      state.copyWith(
        isPublished: isPublished,
        publishResult:
            isPublished == state.isPublished ? state.publishResult : null,
        namespace: namespace,
        pathName: pathName,
        url: url,
        viewName: view.name,
        enablePublish: enablePublish,
        workspaceId: workspaceId,
        viewId: view.id,
      ),
    );
  }

  Future<void> _updatePathName(
    String pathName,
    Emitter<ShareState> emit,
  ) async {
    emit(
      state.copyWith(
        updatePathNameResult: null,
      ),
    );

    if (pathName.isEmpty) {
      emit(
        state.copyWith(
          updatePathNameResult: FlowyResult.failure(
            FlowyError(
              code: ErrorCode.ViewNameInvalid,
              msg: 'Path name is invalid',
            ),
          ),
        ),
      );
      return;
    }

    // 获取 workspaceId
    String workspaceId = state.workspaceId;
    if (workspaceId.isEmpty) {
      workspaceId = await UserBackendService.getCurrentWorkspace().fold(
        (s) => s.id,
        (f) => '',
      );
    }

    final request = SetPublishNamePB()
      ..viewId = view.id
      ..newName = pathName;
    final result = await FolderEventSetPublishName(request).send();
    emit(
      state.copyWith(
        updatePathNameResult: result,
        publishResult: null,
        unpublishResult: null,
        pathName: result.fold(
          (_) => pathName,
          (f) => state.pathName,
        ),
        url: result.fold(
          (s) => ShareConstants.buildPublishUrl(
            workspaceId: workspaceId,
            viewId: view.id,
          ),
          (f) => state.url,
        ),
      ),
    );
  }

  Future<FlowyResult<ShareType, FlowyError>> _export(
    ShareType type,
    String? path,
  ) async {
    final FlowyResult<String, FlowyError> result;
    if (type == ShareType.csv) {
      final exportResult = await BackendExportService.exportDatabaseAsCSV(
        view.id,
      );
      result = exportResult.fold(
        (s) => FlowyResult.success(s.data),
        (f) => FlowyResult.failure(f),
      );
    } else if (type == ShareType.rawDatabaseData) {
      final exportResult = await BackendExportService.exportDatabaseAsRawData(
        view.id,
      );
      result = exportResult.fold(
        (s) => FlowyResult.success(s.data),
        (f) => FlowyResult.failure(f),
      );
    } else {
      result =
          await documentExporter.export(type.documentExportType, path: path);
    }
    return result.fold(
      (s) {
        if (path != null) {
          switch (type) {
            case ShareType.html:
            case ShareType.csv:
            case ShareType.json:
            case ShareType.rawDatabaseData:
              File(path).writeAsStringSync(s);
              return FlowyResult.success(type);
            case ShareType.markdown:
              return FlowyResult.success(type);
            default:
              break;
          }
        }
        return FlowyResult.failure(FlowyError());
      },
      (f) => FlowyResult.failure(f),
    );
  }
}

enum ShareType {
  // available in document
  markdown,
  html,
  text,
  link,
  json,

  // only available in database
  csv,
  rawDatabaseData;

  static List<ShareType> get unimplemented => [link];

  DocumentExportType get documentExportType {
    switch (this) {
      case ShareType.markdown:
        return DocumentExportType.markdown;
      case ShareType.html:
        return DocumentExportType.html;
      case ShareType.text:
        return DocumentExportType.text;
      case ShareType.json:
        return DocumentExportType.json;
      case ShareType.csv:
        throw UnsupportedError('DocumentShareType.csv is not supported');
      case ShareType.link:
        throw UnsupportedError('DocumentShareType.link is not supported');
      case ShareType.rawDatabaseData:
        throw UnsupportedError(
          'DocumentShareType.rawDatabaseData is not supported',
        );
    }
  }
}

@freezed
class ShareEvent with _$ShareEvent {
  const factory ShareEvent.initial() = _Initial;

  const factory ShareEvent.share(
    ShareType type,
    String? path,
  ) = _Share;

  const factory ShareEvent.publish(
    String nameSpace,
    String pageId,
    List<String> selectedViewIds,
  ) = _Publish;

  const factory ShareEvent.unPublish() = _UnPublish;

  const factory ShareEvent.updateViewName(String name, String viewId) =
      _UpdateViewName;

  const factory ShareEvent.updatePublishStatus() = _UpdatePublishStatus;

  const factory ShareEvent.setPublishStatus(bool isPublished) =
      _SetPublishStatus;

  const factory ShareEvent.updatePathName(String pathName) = _UpdatePathName;

  const factory ShareEvent.clearPathNameResult() = _ClearPathNameResult;
}

@freezed
class ShareState with _$ShareState {
  const factory ShareState({
    required bool isPublished,
    required bool isLoading,
    required String url,
    required String viewName,
    required bool enablePublish,
    FlowyResult<ShareType, FlowyError>? exportResult,
    FlowyResult<void, FlowyError>? publishResult,
    FlowyResult<void, FlowyError>? unpublishResult,
    FlowyResult<void, FlowyError>? updatePathNameResult,
    required String viewId,
    required String workspaceId,
    required String namespace,
    required String pathName,
  }) = _ShareState;

  factory ShareState.initial() => const ShareState(
        isLoading: false,
        isPublished: false,
        enablePublish: true,
        url: '',
        viewName: '',
        viewId: '',
        workspaceId: '',
        namespace: '',
        pathName: '',
      );
}
