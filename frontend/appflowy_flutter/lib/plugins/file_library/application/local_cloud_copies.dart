import 'dart:convert';
import 'dart:io';

import 'package:appflowy/env/cloud_env.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Device-only locations of originals and explicitly saved cloud attachments.
class LocalCloudCopies {
  static Future<String?> currentUserId() async {
    try {
      final result = await UserEventGetUserSetting().send();
      return result.fold((settings) {
        // The native user-data directory ends in the current session's UID.
        // Unlike GetUserProfile, GetUserSetting does not refresh over HTTP.
        final id = p.basename(settings.userFolder);
        return int.tryParse(id) != null ? id : null;
      }, (_) => null);
    } catch (_) {
      return null;
    }
  }

  static bool isCloudObject(Uri url) => _objectKey(url) != null;

  static String? _configuredBaseUrl() {
    if (!getIt.isRegistered<AppFlowyCloudSharedEnv>()) return null;
    final env = getIt<AppFlowyCloudSharedEnv>();
    return env.authenticatorType.isAppFlowyCloudEnabled
        ? env.appflowyCloudConfig.base_url
        : null;
  }

  static String? _objectKey(Uri url, [String? baseUrl]) {
    if ((url.scheme != 'https' && url.scheme != 'http') ||
        !url.hasAuthority ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty ||
        url.hasQuery ||
        url.hasFragment) {
      return null;
    }
    final base = Uri.tryParse(baseUrl ?? _configuredBaseUrl() ?? '');
    if (base == null ||
        !base.hasAuthority ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        base.hasQuery ||
        base.hasFragment ||
        base.scheme != url.scheme ||
        base.origin != url.origin) {
      return null;
    }

    final prefix = base.path.replaceFirst(RegExp(r'/+$'), '');
    final root = '$prefix/api/file_storage/';
    if (!url.path.startsWith(root)) return null;
    final List<String> parts;
    try {
      parts = url.path
          .substring(root.length)
          .split('/')
          .map(Uri.decodeComponent)
          .toList();
    } on FormatException {
      return null;
    }
    if (parts.any(
      (part) =>
          part.isEmpty ||
          part == '.' ||
          part == '..' ||
          _invalidSegment.hasMatch(part),
    )) {
      return null;
    }
    final v0 = parts.length == 3 && parts[1] == 'blob';
    final v1 = parts.length == 5 && parts[1] == 'v1' && parts[2] == 'blob';
    if (!v0 && !v1) return null;
    return '${url.origin}$root${parts.map(Uri.encodeComponent).join('/')}';
  }

  static final _invalidSegment = RegExp(r'[/\\\x00-\x1f\x7f]');

  static Future<File?> find(
    Uri url, {
    String? userId,
    String? baseUrl,
    int? size,
  }) async {
    try {
      final object = _objectKey(url, baseUrl);
      if (object == null) return null;
      final uid = userId ?? await currentUserId();
      if (uid == null || uid.isEmpty) return null;
      final prefs = await SharedPreferences.getInstance();
      final copies = _copies(prefs, uid, object);
      for (final copy in copies.entries) {
        if (copy.value case [final int length, final int modified]) {
          if (size != null && length != size) continue;
          final file = File(copy.key);
          final stat = await _readableStat(file);
          if (stat != null &&
              stat.size == length &&
              stat.modified.microsecondsSinceEpoch == modified) {
            if ((userId == null && await currentUserId() != uid) ||
                _objectKey(url, baseUrl) != object) {
              return null;
            }
            return file;
          }
        }
      }
    } catch (_) {
      // A bad preference must not prevent the normal cloud open path.
    }
    return null;
  }

  static Future<void> remember(
    Uri url,
    String path, {
    String? userId,
    String? baseUrl,
    int? size,
    FileStat? sourceStat,
  }) async {
    try {
      final object = _objectKey(url, baseUrl);
      if (object == null || path.isEmpty) return;
      final uid = userId ?? await currentUserId();
      if (uid == null || uid.isEmpty) return;
      final file = File(path).absolute;
      final stat = await _readableStat(file);
      if (stat == null ||
          (size != null && stat.size != size) ||
          (sourceStat != null &&
              (stat.size != sourceStat.size ||
                  stat.modified != sourceStat.modified))) {
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      if ((userId == null && await currentUserId() != uid) ||
          _objectKey(url, baseUrl) != object) {
        return;
      }
      final copies = _copies(prefs, uid, object);
      copies[file.path] = [stat.size, stat.modified.microsecondsSinceEpoch];
      await prefs.setString(_key(uid, object), jsonEncode(copies));
    } catch (_) {
      // Persisting the location is best effort; the save itself already succeeded.
    }
  }

  /// Snapshot a durable origin before the uploader starts reading it.
  static Future<FileStat?> captureOriginal(String path) async {
    if (path.isEmpty || _generatedName.hasMatch(p.basename(path))) {
      return null;
    }
    try {
      final file = File(path).absolute;
      final resolved = await file.resolveSymbolicLinks();
      if (p.isWithin(Directory.systemTemp.path, file.path) ||
          p.isWithin(
            await Directory.systemTemp.resolveSymbolicLinks(),
            resolved,
          )) {
        return null;
      }
      // Mobile file pickers may stage their data in the app cache.
      if (Platform.isAndroid || Platform.isIOS) {
        final cache = await getTemporaryDirectory();
        if (p.isWithin(cache.path, file.path) ||
            p.isWithin(await cache.resolveSymbolicLinks(), resolved)) {
          return null;
        }
      }
      return _readableStat(file);
    } on Exception {
      return null;
    }
  }

  static final _generatedName = RegExp(
    r'^tmp_[\da-f-]{36}(?:\.|$)',
    caseSensitive: false,
  );

  static String _key(String uid, String object) =>
      'local-cloud-copies:${jsonEncode([uid, object])}';

  static Map<String, dynamic> _copies(
    SharedPreferences prefs,
    String uid,
    String object,
  ) {
    final raw = prefs.getString(_key(uid, object));
    return raw == null ? {} : jsonDecode(raw) as Map<String, dynamic>;
  }

  static Future<FileStat?> _readableStat(File file) async {
    try {
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file) return null;
      final handle = await file.open();
      await handle.close();
      return stat;
    } on FileSystemException {
      return null;
    }
  }
}
