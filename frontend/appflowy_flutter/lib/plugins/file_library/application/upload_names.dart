import 'package:appflowy/user/application/user_service.dart';
import 'package:appflowy_backend/log.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

// Covers, avatars and canvas assets have no file block to carry their names.
class UploadNames {
  static String? basename(String? path) {
    if (path == null) return null;
    final name = p.posix.basename(path.replaceAll('\\', '/')).trim();
    if (name.isEmpty ||
        name == '.' ||
        name == '..' ||
        RegExp(r'^tmp_[\da-f-]{36}\.', caseSensitive: false).hasMatch(name)) {
      return null;
    }
    return name;
  }

  static String? imageName(String? path, String format) {
    final name = basename(path);
    if (name == null) return null;
    final ext = p.extension(name).toLowerCase();
    if (ext == '.$format' || (ext == '.jpg' && format == 'jpeg')) return name;
    return p.setExtension(name, '.$format');
  }

  static String key(String uid, Uri uri) =>
      'upload-name:$uid:${uri.origin}/${uri.pathSegments.map(Uri.encodeComponent).join('/')}';

  static Future<void> remember(
    String url,
    String? path, {
    String? userId,
  }) async {
    final name = basename(path);
    final uri = Uri.tryParse(url);
    if (name == null || uri == null || !uri.hasAuthority) return;
    try {
      final uid = userId ??
          (await UserBackendService.getCurrentUserProfile())
              .fold((p) => p.id.toString(), (_) => null);
      if (uid == null) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key(uid, uri), name);
    } catch (_) {
      Log.warn('Could not cache the uploaded file name');
    }
  }
}
