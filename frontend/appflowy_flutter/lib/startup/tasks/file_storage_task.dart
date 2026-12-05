import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/flowy-error/code.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-storage/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-notification/subject.pb.dart';
import 'package:appflowy_backend/rust_stream.dart';
import 'package:appflowy_result/appflowy_result.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:fixnum/fixnum.dart';

import '../startup.dart';

class FileStorageTask extends LaunchTask {
  const FileStorageTask();

  @override
  Future<void> initialize(LaunchContext context) async {
    await super.initialize(context);

    context.getIt.registerSingleton(
      FileStorageService(),
      dispose: (service) async => service.dispose(),
    );
  }
}

class FileStorageService {
  FileStorageService() {
    _port.handler = (event) {
      _controller.add(event);
      // Share progress with page windows without replacing Rust's native port.
      RustStreamReceiver.receiveFromMainWindow(
        SubscribeObject(source: 'FileProgress', payload: utf8.encode(event))
            .writeToBuffer(),
      );
    };
    if (Dispatch.requestProxy != null) {
      _forwardedProgress = RustStreamReceiver.listen((event) {
        if (event.source == 'FileProgress') {
          _controller.add(utf8.decode(event.payload));
        }
      });
    }
    _subscription = _controller.stream.listen(
      (event) {
        final fileProgress = FileProgress.fromJsonString(event);
        if (fileProgress != null) {
          Log.debug(
            "FileStorageService upload file: ${fileProgress.fileUrl} ${fileProgress.progress}",
          );

          final error = fileProgress.error;
          if (error != null &&
              Dispatch.requestProxy == null &&
              !fileProgress.isWaitingForNetwork) {
            _showUploadErrorToast(fileProgress.errorCode, error);
          }

          for (final notifier
              in _notifierList[fileProgress.fileUrl]?.toList() ??
                  const <AutoRemoveNotifier<FileProgress>>[]) {
            notifier.value = fileProgress;
          }
        }
      },
    );

    if (!integrationMode().isTest && Dispatch.requestProxy == null) {
      final payload = RegisterStreamPB()
        ..port = Int64(_port.sendPort.nativePort);
      FileStorageEventRegisterStream(payload).send();
    }
  }

  final _notifierList = <String, Set<AutoRemoveNotifier<FileProgress>>>{};
  final RawReceivePort _port = RawReceivePort();
  final StreamController<String> _controller = StreamController.broadcast();
  late StreamSubscription<String> _subscription;
  StreamSubscription<SubscribeObject>? _forwardedProgress;
  DateTime? _lastErrorToastTime;

  // Some transport errors are returned as internal errors by older backends.
  static bool _isPendingUploadError(String error) {
    final e = error.toLowerCase();
    return e.contains('error sending request') ||
        e.contains('connection refused') ||
        e.contains('connection reset') ||
        e.contains('dns error') ||
        e.contains('timed out') ||
        e.contains('network is unreachable') ||
        e.contains('no route to host') ||
        e.contains('failed to lookup address');
  }

  void _showUploadErrorToast(int? code, String error) {
    final now = DateTime.now();
    final last = _lastErrorToastTime;
    if (last != null && now.difference(last).inSeconds < 5) {
      return;
    }
    _lastErrorToastTime = now;
    Log.error('[FileUpload] upload error: $error');
    showToastNotification(
      message: uploadFailureMessage(code, error),
      type: ToastificationType.error,
    );
  }

  AutoRemoveNotifier<FileProgress> onFileProgress({required String fileUrl}) {
    final initial = FileProgress(fileUrl: fileUrl, progress: -1);
    final notifier = AutoRemoveNotifier<FileProgress>(
      initial,
      fileId: fileUrl,
      notifierList: _notifierList,
    );
    (_notifierList[fileUrl] ??= {}).add(notifier);
    refreshFileProgress(notifier);
    return notifier;
  }

  Future<void> refreshFileProgress(
    AutoRemoveNotifier<FileProgress> notifier,
  ) async {
    final previous = notifier.value;
    final url = previous.fileUrl;
    final result = await getFileState(url);
    if (_notifierList[url]?.contains(notifier) != true ||
        !identical(notifier.value, previous)) {
      return;
    }
    notifier.value = result.fold(
      (state) => FileProgress(
        fileUrl: url,
        progress: state.isFinish
            ? 1
            : state.errorCode != 0 || state.errorMessage.isNotEmpty
                ? -1
                : 0,
        error: state.errorMessage.isEmpty ? null : state.errorMessage,
        errorCode: state.errorCode == 0 ? null : state.errorCode,
        uploadFailed: state.uploadFailed,
      ),
      (_) => FileProgress(
        fileUrl: url,
        progress: -1,
        errorCode: ErrorCode.NetworkError.value,
      ),
    );
  }

  Future<FlowyResult<FileStatePB, FlowyError>> getFileState(String url) {
    final payload = QueryFilePB()..url = url;
    return FileStorageEventQueryFile(payload).send();
  }

  Future<void> dispose() async {
    // Copy first because each notifier dispose removes itself from the map.
    for (final notifier in _notifierList.values.expand((set) => set).toList()) {
      notifier.dispose();
    }

    await _forwardedProgress?.cancel();
    _port.close();
    await _subscription.cancel();
    await _controller.close();
  }
}

String uploadFailureMessage(int? code, String message) {
  if (code == ErrorCode.FileStorageLimitExceeded.value) {
    return 'document.plugins.file.uploadQuotaExceeded'.tr();
  }
  final lower = message.toLowerCase();
  if (code == ErrorCode.SingleUploadLimitExceeded.value ||
      lower.contains('exceeds single upload limit')) {
    final limit =
        RegExp(r'single upload limit\s+([0-9]+(?:\.[0-9]+)?)\s*(bytes|mb)')
            .firstMatch(lower);
    final amount = double.tryParse(limit?.group(1) ?? '');
    if (amount == null) {
      return 'document.plugins.file.uploadSizeUnknown'.tr();
    }
    final mib = limit?.group(2) == 'mb' ? amount : amount / (1024 * 1024);
    final value = mib >= 1024 ? mib / 1024 : mib;
    final number =
        value.toStringAsFixed(value == value.roundToDouble() ? 0 : 1);
    return 'document.plugins.file.uploadSizeLimit'.tr(
      args: ['$number ${mib >= 1024 ? 'GB' : 'MB'}'],
    );
  }
  if (code == ErrorCode.PlanLimitExceeded.value ||
      lower.contains('storage limit')) {
    return 'document.plugins.file.uploadQuotaExceeded'.tr();
  }
  if (code == ErrorCode.NotEnoughPermissions.value ||
      code == ErrorCode.UserUnauthorized.value) {
    return 'document.plugins.file.uploadNoPermission'.tr();
  }
  if (code == ErrorCode.RecordNotFound.value) {
    return 'document.plugins.file.uploadUnavailable'.tr();
  }
  if (message == 'Local upload file is missing') {
    return 'document.plugins.file.uploadSourceMissing'.tr();
  }
  return LocaleKeys.button_uploadFailed.tr();
}

class FileProgress {
  FileProgress({
    required this.fileUrl,
    required this.progress,
    this.error,
    this.errorCode,
    this.uploadFailed = false,
  });

  static FileProgress? fromJson(Map<String, dynamic>? json) {
    if (json == null) {
      return null;
    }

    try {
      if (json.containsKey('file_url') && json.containsKey('progress')) {
        final error = json['error'] as String?;
        final errorCode = json['error_code'] as int?;
        return FileProgress(
          fileUrl: json['file_url'] as String,
          progress: (json['progress'] as num).toDouble(),
          error: error,
          errorCode: errorCode,
          uploadFailed: error != null && !_isNetworkError(errorCode, error),
        );
      }
    } catch (e) {
      Log.error('unable to parse file progress: $e');
    }
    return null;
  }

  // Method to parse a JSON string and return a FileProgress object or null
  static FileProgress? fromJsonString(String jsonString) {
    try {
      final Map<String, dynamic> jsonMap = jsonDecode(jsonString);
      return FileProgress.fromJson(jsonMap);
    } catch (e) {
      return null;
    }
  }

  final double progress;
  final String fileUrl;
  final String? error;
  final int? errorCode;
  final bool uploadFailed;

  bool get isReady => error == null && progress >= 1;
  bool get isWaitingForNetwork => _isNetworkError(errorCode, error);

  static bool _isNetworkError(int? code, String? error) =>
      code == ErrorCode.NetworkError.value ||
      (error != null && FileStorageService._isPendingUploadError(error));
  bool get isMissing => errorCode == ErrorCode.RecordNotFound.value;
}

class AutoRemoveNotifier<T> extends ValueNotifier<T> {
  AutoRemoveNotifier(
    super.value, {
    required this.fileId,
    required Map<String, Set<AutoRemoveNotifier<T>>> notifierList,
  }) : _notifierList = notifierList;

  final String fileId;
  final Map<String, Set<AutoRemoveNotifier<T>>> _notifierList;
  bool _disposed = false;

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final notifiers = _notifierList[fileId];
    notifiers?.remove(this);
    if (notifiers?.isEmpty == true) _notifierList.remove(fileId);
    super.dispose();
  }
}
