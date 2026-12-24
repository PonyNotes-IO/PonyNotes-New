import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:appflowy/env/cloud_env.dart';
import 'package:appflowy/plugins/import_page/file_upload_service.dart';

import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/user/application/user_service.dart';
import 'package:appflowy/util/diagnostic_build.dart';
import 'package:appflowy/workspace/application/settings/application_data_storage.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-whiteboard/entities.pb.dart';
import 'package:appflowy_result/appflowy_result.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'whiteboard_image_cache_service.dart';

import 'whiteboard_image_upload_service.dart';

enum _CollabLoadStatus {
  found,
  empty,
  failed,
}

class _CollabLoadResult {
  const _CollabLoadResult._({
    required this.status,
    this.data,
    this.errorMessage,
  });

  const _CollabLoadResult.found(Map<String, dynamic> data)
      : this._(
          status: _CollabLoadStatus.found,
          data: data,
        );

  const _CollabLoadResult.empty()
      : this._(
          status: _CollabLoadStatus.empty,
        );

  const _CollabLoadResult.failed(String errorMessage)
      : this._(
          status: _CollabLoadStatus.failed,
          errorMessage: errorMessage,
        );

  final _CollabLoadStatus status;
  final Map<String, dynamic>? data;
  final String? errorMessage;
}

class WhiteboardDataService {
  Future<String> _getWhiteboardDirectory() async {
    final basePath = await getIt<ApplicationDataStorage>().getPath();
    final userProfileResult = await UserBackendService.getCurrentUserProfile();
    final userId = userProfileResult.fold(
      (profile) => profile.id.toString(),
      (error) {
        Log.error(
            '[WBCollab][WhiteboardDataService] Failed to get user profile: ${error.msg}');
        return '';
      },
    );

    final whiteboardPath = userId.isNotEmpty
        ? p.join(basePath, userId, 'whiteboards')
        : p.join(basePath, 'whiteboards');

    final directory = Directory(whiteboardPath);
    if (!directory.existsSync()) {
      await directory.create(recursive: true);
      Log.info(
          '[WBCollab][WhiteboardDataService] Created directory: $whiteboardPath');
    }

    return whiteboardPath;
  }

  Future<String> _getWhiteboardFilePath(String viewId) async {
    final directory = await _getWhiteboardDirectory();
    return p.join(directory, '$viewId.json');
  }

  Future<FlowyResult<void, FlowyError>> createWhiteboard({
    required String viewId,
    Map<String, dynamic>? initialData,
    String? roomId,
    String? roomKey,
  }) async {
    try {
      final payload = CreateWhiteboardPayloadPB()..viewId = viewId;

      final data = initialData != null
          ? Map<String, dynamic>.from(initialData)
          : <String, dynamic>{};
      if (roomId != null && roomId.isNotEmpty) {
        data['roomId'] = roomId;
      }
      if (roomKey != null && roomKey.isNotEmpty) {
        data['roomKey'] = roomKey;
      }

      if (data.isNotEmpty) {
        payload.initialData = jsonEncode(data);
      }

      return await WhiteboardEventCreateWhiteboard(payload).send();
    } catch (e, stackTrace) {
      Log.error(
          '[WBCollab][WhiteboardDataService] Exception in createWhiteboard: $e\n$stackTrace');
      return FlowyResult.failure(
        FlowyError(msg: 'Failed to create whiteboard: $e'),
      );
    }
  }

  Future<FlowyResult<void, FlowyError>> openWhiteboard({
    required String viewId,
  }) async {
    try {
      final payload = ViewIdPB()..value = viewId;
      final result = await WhiteboardEventOpenWhiteboard(payload).send();
      return result;
    } catch (e, stackTrace) {
      Log.error(
          '[WBCollab][WhiteboardDataService] Exception in openWhiteboard: $e\n$stackTrace');
      return FlowyResult.failure(
        FlowyError(msg: 'Failed to open whiteboard: $e'),
      );
    }
  }

  Future<bool> saveWhiteboardData(
    String viewId,
    Map<String, dynamic> data, {
    int? revision,
    String? traceId,
    String? sessionId,
    String source = 'collab-adapter',
    bool replace = false,
  }) async {
    final stopwatch = Stopwatch()..start();
    logDiagnosticEvent(
      'WhiteboardLoad',
      'data_save_start',
      {
        'traceId': traceId,
        'sessionId': sessionId,
        'viewId': viewId,
        'source': source,
        'revision': revision,
        'elementsCount': _countElements(data),
        'filesCount': _countFiles(data),
        'payloadBytes': _estimatePayloadBytes(data),
      },
    );

    if (data.containsKey('files') && data['files'] is Map) {
      final files = data['files'] as Map<String, dynamic>;
      if (files.isNotEmpty) {
        try {
          final processedFiles =
              await WhiteboardImageUploadService.processFilesForUpload(
            files,
          );
          data['files'] = processedFiles;
        } catch (e) {
          Log.warn('[WBCollab][WhiteboardDataService] Image upload failed: $e');
        }
      }
    }

    final effectiveRevision = revision ?? _readRevision(data);
    final collabData = _stripDataURLsForCollab(data);
    final collabPayloadBytes = _estimatePayloadBytes(collabData);

    Log.debug(
      '[WBCollab][WhiteboardDataService] Saving whiteboard to collab: $viewId',
    );
    Log.debug(
        '[WBCollab][WhiteboardDataService] collabData keys: ${collabData.keys}');
    Log.debug('[WBCollab][WhiteboardDataService] collabData: $collabData');

    final payload = {
      'type': replace ? 'replace' : 'update',
      'data': jsonEncode({
        ...collabData,
        'revision': effectiveRevision,
      }),
    };
    Log.debug('[WBCollab][WhiteboardDataService] Full payload: $payload');

    final collabSuccess = await _saveToCollab(
      viewId,
      jsonEncode(payload),
    );
    if (collabSuccess) {
      logDiagnosticEvent(
        'WhiteboardLoad',
        'collab_sync_done',
        {
          'traceId': traceId,
          'sessionId': sessionId,
          'viewId': viewId,
          'source': source,
          'revision': revision,
          'storage': 'collab',
          'durationMs': stopwatch.elapsedMilliseconds,
          'elementsCount': _countElements(data),
          'filesCount': _countFiles(data),
          'payloadBytes': collabPayloadBytes,
          'fullPayloadBytes': _estimatePayloadBytes(data),
        },
      );
      return true;
    }

    Log.warn(
        '[WBCollab][WhiteboardDataService] ⚠️ Collab save failed, file fallback disabled for authority write: $viewId');
    logDiagnosticEvent(
      'WhiteboardLoad',
      'collab_sync_failed_no_fallback',
      {
        'traceId': traceId,
        'sessionId': sessionId,
        'viewId': viewId,
        'source': source,
        'revision': revision,
        'durationMs': stopwatch.elapsedMilliseconds,
        'elementsCount': _countElements(data),
        'filesCount': _countFiles(data),
        'payloadBytes': collabPayloadBytes,
      },
      warning: true,
    );
    return false;
  }

  Map<String, dynamic> _stripDataURLsForCollab(Map<String, dynamic> data) {
    final result = Map<String, dynamic>.from(data);

    if (result.containsKey('files') && result['files'] is Map) {
      final files = result['files'] as Map<String, dynamic>;
      final slimFiles = <String, dynamic>{};

      for (final entry in files.entries) {
        final fileId = entry.key;
        final fileData = entry.value;

        if (fileData is! Map) {
          slimFiles[fileId] = fileData;
          continue;
        }

        final fileDataMap = Map<String, dynamic>.from(fileData as Map);
        final hasCloudUrl = fileDataMap.containsKey('url') &&
            fileDataMap['url'] is String &&
            (fileDataMap['url'] as String).startsWith('http');

        if (hasCloudUrl) {
          fileDataMap.remove('dataURL');
        }
        slimFiles[fileId] = fileDataMap;
      }

      result['files'] = slimFiles;
    }

    return result;
  }

  Future<bool> deleteWhiteboardData(
    String viewId,
    Map<String, dynamic> data,
  ) async {
    Log.debug(
        '[WBCollab][WhiteboardDataService] deleteWhiteboardData() called, ViewID: $viewId');

    final collabSuccess = await _saveToCollab(
      viewId,
      jsonEncode({'type': 'delete', 'data': jsonEncode(data)}),
    );
    if (collabSuccess) {
      Log.debug(
          '[WBCollab][WhiteboardDataService] Saved delete event to Collab successfully: $viewId');
      return true;
    }

    return false;
  }

  Future<bool> _saveToCollab(String viewId, String data) async {
    try {
      final payload = UpdateWhiteboardPayloadPB()
        ..viewId = viewId
        ..jsonData = data;

      final result = await WhiteboardEventUpdateWhiteboard(payload).send();

      return result.fold(
        (_) => true,
        (error) {
          Log.error(
              '[WBCollab][WhiteboardDataService] _saveToCollab failed: ${error.msg}');
          return false;
        },
      );
    } catch (e, stackTrace) {
      Log.error(
          '[WBCollab][WhiteboardDataService] _saveToCollab exception: $e\n$stackTrace');
      return false;
    }
  }

  Future<bool> _saveToFile(String viewId, Map<String, dynamic> data) async {
    try {
      final filePath = await _getWhiteboardFilePath(viewId);
      final file = File(filePath);
      final dataWithMeta = {
        ...data,
        'savedAt': DateTime.now().toIso8601String(),
        'viewId': viewId,
      };

      await file.writeAsString(
        jsonEncode(dataWithMeta),
        flush: true,
      );

      Log.info('[WBCollab][WhiteboardDataService] Saved to file: $viewId');
      return true;
    } catch (e) {
      Log.error('[WBCollab][WhiteboardDataService] Failed to save to file: $e');
      return false;
    }
  }

  static Uint8List encodePonyNotes(Map<String, dynamic> data) {
    // 确保数据符合Excalidraw标准格式（保持兼容性）
    final ponyNotesData = <String, dynamic>{
      'type': 'excalidraw',
      'version': 2,
      'source': 'https://ponynotes.io',
      'elements': data['elements'] ?? [],
      'appState': data['appState'] ?? {},
      'files': data['files'] ?? {},
    };
    return utf8.encode(const JsonEncoder.withIndent('  ').convert(ponyNotesData));
  }

  Future<Uint8List> exportPonyNotes(String viewId) async {
    final opened = await openWhiteboard(viewId: viewId);
    final error = opened.fold<String?>((_) => null, (e) => e.msg);
    final result = await _loadFromCollab(viewId);
    // Never substitute the editor's blank recovery scene for an unreadable board.
    final data = result.data ?? await _loadFromFile(
      viewId,
      strict: true,
      loadError: result.errorMessage ?? error,
    );
    final elements = data['elements'] as List?;
    if (elements == null) {
      throw StateError('白板场景不可用: $viewId');
    }
    final files = data['files'] as Map? ?? const {};
    for (final element in elements) {
      if (element['type'] != 'image' || element['isDeleted'] == true) continue;
      final id = element['fileId'] as String?;
      if (id == null) throw StateError('白板图片缺少文件 ID');
      final file = files[id] as Map?;
      if (file == null) throw StateError('白板图片缺失: $id');
      final source = (file['dataURL'] ?? file['data'] ?? file['url']) as String?;
      if (source != null && source.startsWith('data:')) {
        file['dataURL'] = source;
        continue;
      }
      final url = file['url'] as String? ?? source;
      final bytes = await WhiteboardImageCacheService().read(id) ??
          (url == null ? null : await downloadCloudImage(url));
      if (bytes == null || bytes.isEmpty) throw StateError('白板图片缺失: $id');
      final mime = file['mimeType'] ?? 'image/png';
      file['dataURL'] = 'data:$mime;base64,${base64Encode(bytes)}';
    }
    return encodePonyNotes(data);
  }

  static Future<Uint8List?> downloadCloudImage(String url) async {
    try {
      final uri = Uri.parse(url);
      final cloud = Uri.parse(await getAppFlowyCloudUrl());
      if (uri.origin != cloud.origin) {
        return await http.readBytes(uri);
      }
      final token = await FileUploadService.getValidAccessToken();

      final response = await http.get(
        uri,
        headers: token.isNotEmpty ? {'Authorization': 'Bearer $token'} : {},
      );

      if (response.statusCode == 200) {
        return response.bodyBytes;
      }

      if (response.statusCode == 401 || response.statusCode == 403) {
        Log.warn(
            '[ExcalidrawWebView] ⚠️ Token expired (${response.statusCode}), refreshing and retrying...');
        final freshToken = await FileUploadService.forceRefreshAccessToken();
        if (freshToken != null && freshToken.isNotEmpty) {
          final retryResponse = await http.get(
            uri,
            headers: {'Authorization': 'Bearer $freshToken'},
          );
          if (retryResponse.statusCode == 200) {
            Log.info(
                '[ExcalidrawWebView] ✅ Cloud image downloaded after token refresh');
            return retryResponse.bodyBytes;
          }
          Log.error(
              '[ExcalidrawWebView] ❌ Retry failed: ${retryResponse.statusCode}');
        }
      }

      Log.error(
          '[ExcalidrawWebView] ❌ Cloud image download failed: ${response.statusCode} for $url');
      return null;
    } catch (e) {
      Log.error('[ExcalidrawWebView] ❌ Cloud image download error: $e');
      return null;
    }
  }

  Future<Map<String, dynamic>> loadWhiteboardData(
    String viewId, {
    String? traceId,
    String? sessionId,
    String source = 'page-load',
  }) async {
    final stopwatch = Stopwatch()..start();
    logDiagnosticEvent(
      'WhiteboardLoad',
      'data_load_start',
      {
        'traceId': traceId,
        'sessionId': sessionId,
        'viewId': viewId,
        'source': source,
      },
    );

    final openResult = await openWhiteboard(viewId: viewId);
    openResult.fold(
      (_) {},
      (error) => Log.warn(
        '[WBCollab][WhiteboardDataService] openWhiteboard failed before load: ${error.msg}',
      ),
    );

    final collabLoadResult = await _loadFromCollab(viewId);
    final collabData = collabLoadResult.data;
    if (collabLoadResult.status == _CollabLoadStatus.found &&
        collabData != null) {
      logDiagnosticEvent(
        'WhiteboardLoad',
        'data_load_done',
        {
          'traceId': traceId,
          'sessionId': sessionId,
          'viewId': viewId,
          'source': source,
          'storage': 'collab',
          'durationMs': stopwatch.elapsedMilliseconds,
          'elementsCount': _countElements(collabData),
          'filesCount': _countFiles(collabData),
          'payloadBytes': _estimatePayloadBytes(collabData),
        },
      );
      return collabData;
    }

    Log.info(
      '[WBCollab][WhiteboardDataService] Collab ${collabLoadResult.status.name}, trying file system: $viewId',
    );
    final fileData = await _loadFromFile(viewId);

    if (collabLoadResult.status == _CollabLoadStatus.failed) {
      Log.warn(
        '[WBCollab][WhiteboardDataService] collab_load_failed_file_fallback_no_cloud_write: $viewId, error: ${collabLoadResult.errorMessage}',
      );
      logDiagnosticEvent(
        'WhiteboardLoad',
        'collab_load_failed_file_fallback_no_cloud_write',
        {
          'traceId': traceId,
          'sessionId': sessionId,
          'viewId': viewId,
          'source': source,
          'durationMs': stopwatch.elapsedMilliseconds,
          'error': collabLoadResult.errorMessage,
          'elementsCount': _countElements(fileData),
          'filesCount': _countFiles(fileData),
          'payloadBytes': _estimatePayloadBytes(fileData),
        },
        warning: true,
      );
    } else if (_isBlankWhiteboardData(fileData)) {
      Log.warn(
        '[WBCollab][WhiteboardDataService] blank_file_fallback_no_cloud_write: $viewId',
      );
      logDiagnosticEvent(
        'WhiteboardLoad',
        'blank_file_fallback_no_cloud_write',
        {
          'traceId': traceId,
          'sessionId': sessionId,
          'viewId': viewId,
          'source': source,
          'durationMs': stopwatch.elapsedMilliseconds,
          'collabStatus': collabLoadResult.status.name,
        },
        warning: true,
      );
    }

    logDiagnosticEvent(
      'WhiteboardLoad',
      'data_load_done',
      {
        'traceId': traceId,
        'sessionId': sessionId,
        'viewId': viewId,
        'source': source,
        'revision': _readRevision(fileData),
        'storage': 'file_fallback',
        'durationMs': stopwatch.elapsedMilliseconds,
        'elementsCount': _countElements(fileData),
        'filesCount': _countFiles(fileData),
        'payloadBytes': _estimatePayloadBytes(fileData),
      },
      warning: true,
    );
    return fileData;
  }

  Future<_CollabLoadResult> _loadFromCollab(String viewId) async {
    try {
      final payload = ViewIdPB()..value = viewId;
      final result = await WhiteboardEventGetWhiteboardData(payload).send();

      return result.fold(
        (data) {
          if (data.jsonData.isEmpty) {
            Log.debug(
                '[WBCollab][WhiteboardDataService] _loadFromCollab: empty jsonData');
            return const _CollabLoadResult.empty();
          }
          Log.debug(
              '[WBCollab][WhiteboardDataService] _loadFromCollab: raw jsonData length=${data.jsonData.length}');
          Log.debug(
              '[WBCollab][WhiteboardDataService] _loadFromCollab: raw jsonData=$data.jsonData');
          try {
            final decoded = jsonDecode(data.jsonData);
            Log.debug(
                '[WBCollab][WhiteboardDataService] _loadFromCollab: decoded type=${decoded.runtimeType}');
            if (decoded is Map<String, dynamic>) {
              Log.debug(
                  '[WBCollab][WhiteboardDataService] _loadFromCollab: decoded keys=${decoded.keys}');
              return _CollabLoadResult.found(decoded);
            }
            if (decoded is Map) {
              final result = Map<String, dynamic>.from(decoded);
              Log.debug(
                  '[WBCollab][WhiteboardDataService] _loadFromCollab: converted keys=${result.keys}');
              return _CollabLoadResult.found(result);
            }
            return _CollabLoadResult.failed(
              'Unexpected collab json type: ${decoded.runtimeType}',
            );
          } catch (e) {
            return _CollabLoadResult.failed('Failed to decode collab data: $e');
          }
        },
        (error) {
          Log.warn(
            '[WBCollab][WhiteboardDataService] _loadFromCollab failed: ${error.msg}',
          );
          return _CollabLoadResult.failed(error.msg);
        },
      );
    } catch (e) {
      Log.warn(
          '[WBCollab][WhiteboardDataService] _loadFromCollab exception: $e');
      return _CollabLoadResult.failed(e.toString());
    }
  }

  Future<Map<String, dynamic>> _loadFromFile(
    String viewId, {
    bool strict = false,
    String? loadError,
  }) async {
    try {
      final filePath = await _getWhiteboardFilePath(viewId);
      final file = File(filePath);

      if (!file.existsSync()) {
        if (loadError != null) throw StateError(loadError);
        Log.info(
            '[WBCollab][WhiteboardDataService] File not found, returning empty: $viewId');
        return _createEmptyWhiteboardData();
      }

      final content = await file.readAsString();
      final data = jsonDecode(content) as Map<String, dynamic>;

      Log.info('[WBCollab][WhiteboardDataService] Loaded from file: $viewId');
      return data;
    } catch (e) {
      Log.error(
          '[WBCollab][WhiteboardDataService] Failed to load from file: $e');
      if (strict) rethrow;
      return _createEmptyWhiteboardData();
    }
  }

  Future<FlowyResult<void, FlowyError>> closeWhiteboard({
    required String viewId,
  }) async {
    try {
      final payload = ViewIdPB()..value = viewId;
      return await WhiteboardEventCloseWhiteboard(payload).send();
    } catch (e, stackTrace) {
      Log.error(
          '[WBCollab][WhiteboardDataService] Exception in closeWhiteboard: $e\n$stackTrace');
      return FlowyResult.failure(
        FlowyError(msg: 'Failed to close whiteboard: $e'),
      );
    }
  }

  Future<bool> deleteWhiteboard(String viewId) async {
    try {
      final payload = ViewIdPB()..value = viewId;
      final result = await WhiteboardEventDeleteWhiteboard(payload).send();

      final success = result.fold(
        (_) => true,
        (error) {
          Log.error(
              '[WBCollab][WhiteboardDataService] Failed to delete from Collab: ${error.msg}');
          return false;
        },
      );

      final filePath = await _getWhiteboardFilePath(viewId);
      final file = File(filePath);

      if (file.existsSync()) {
        await file.delete();
        Log.info(
            '[WBCollab][WhiteboardDataService] File data deleted: $viewId');
      }

      return success;
    } catch (e) {
      Log.error(
          '[WBCollab][WhiteboardDataService] Failed to delete whiteboard data: $e');
      return false;
    }
  }

  Future<bool> whiteboardDataExists(String viewId) async {
    try {
      final filePath = await _getWhiteboardFilePath(viewId);
      return File(filePath).existsSync();
    } catch (e) {
      Log.error('Failed to check whiteboard data existence: $e');
      return false;
    }
  }

  Future<bool> exportToJson(String viewId, String exportPath) async {
    try {
      final data = await loadWhiteboardData(viewId);
      final file = File(exportPath);

      await file.writeAsString(
        const JsonEncoder.withIndent('  ').convert(data),
        flush: true,
      );

      Log.info('Whiteboard exported to JSON: $exportPath');
      return true;
    } catch (e) {
      Log.error('Failed to export whiteboard to JSON: $e');
      return false;
    }
  }

  Future<Map<String, dynamic>?> importFromJson(
    String viewId,
    String importPath,
  ) async {
    try {
      final file = File(importPath);
      if (!file.existsSync()) {
        Log.error('Import file not found: $importPath');
        return null;
      }

      final content = await file.readAsString();
      final data = jsonDecode(content) as Map<String, dynamic>;

      if (!_isValidExcalidrawData(data)) {
        Log.error('Invalid Excalidraw data format');
        return null;
      }

      await saveWhiteboardData(viewId, data);

      Log.info('Whiteboard imported from JSON: $importPath');
      return data;
    } catch (e) {
      Log.error('Failed to import whiteboard from JSON: $e');
      return null;
    }
  }

  Future<List<String>> listAllWhiteboards() async {
    try {
      final directory = await _getWhiteboardDirectory();
      final dir = Directory(directory);

      if (!dir.existsSync()) {
        return [];
      }

      final files = dir
          .listSync()
          .whereType<File>()
          .where((file) => file.path.endsWith('.json'))
          .toList();

      return files
          .map((file) => p.basenameWithoutExtension(file.path))
          .toList();
    } catch (e) {
      Log.error('Failed to list whiteboards: $e');
      return [];
    }
  }

  Map<String, dynamic> _createEmptyWhiteboardData() {
    return {
      'type': 'excalidraw',
      'version': 2,
      'source': 'https://excalidraw.com',
      'elements': [],
      'appState': {
        'gridSize': null,
        'viewBackgroundColor': '#ffffff',
      },
      'files': {},
    };
  }

  bool _isValidExcalidrawData(Map<String, dynamic> data) {
    return data.containsKey('type') &&
        data['type'] == 'excalidraw' &&
        data.containsKey('elements') &&
        data['elements'] is List;
  }

  int _countElements(Map<String, dynamic> data) {
    final elements = data['elements'];
    return elements is List ? elements.length : 0;
  }

  int _countFiles(Map<String, dynamic> data) {
    final files = data['files'];
    return files is Map ? files.length : 0;
  }

  int _estimatePayloadBytes(Map<String, dynamic> data) {
    try {
      return utf8.encode(jsonEncode(data)).length;
    } catch (_) {
      return -1;
    }
  }

  int _readRevision(Map<String, dynamic> data) {
    final value = data['revision'];
    return value is int ? value : 0;
  }

  bool _isBlankWhiteboardData(Map<String, dynamic> data) {
    return _countElements(data) == 0 && _countFiles(data) == 0;
  }

  Future<int?> getWhiteboardDataSize(String viewId) async {
    try {
      final filePath = await _getWhiteboardFilePath(viewId);
      final file = File(filePath);

      if (!file.existsSync()) {
        return null;
      }

      return file.lengthSync();
    } catch (e) {
      Log.error('Failed to get whiteboard data size: $e');
      return null;
    }
  }

  Future<DateTime?> getWhiteboardLastModified(String viewId) async {
    try {
      final filePath = await _getWhiteboardFilePath(viewId);
      final file = File(filePath);

      if (!file.existsSync()) {
        return null;
      }

      return file.lastModifiedSync();
    } catch (e) {
      Log.error('Failed to get whiteboard last modified time: $e');
      return null;
    }
  }
}
