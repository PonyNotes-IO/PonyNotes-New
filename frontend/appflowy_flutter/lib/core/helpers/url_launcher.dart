import 'dart:io';

import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/plugins/file_library/application/local_cloud_copies.dart';
import 'package:appflowy/shared/patterns/common_patterns.dart';
import 'package:appflowy/workspace/presentation/home/toast.dart';
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
import 'package:appflowy_backend/log.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:open_filex/open_filex.dart';
import 'package:string_validator/string_validator.dart';
import 'package:universal_platform/universal_platform.dart';
import 'package:url_launcher/url_launcher.dart' as launcher;

typedef OnFailureCallback = void Function(Uri uri);

@visibleForTesting
Future<OpenResult> Function(String path, {String? type}) openLocalFile =
    OpenFilex.open;

/// Launch the uri
///
/// Local files and registered cloud copies open with OpenFilex.
/// Other URLs are passed to url_launcher.
Future<bool> afLaunchUri(
  Uri uri, {
  BuildContext? context,
  OnFailureCallback? onFailure,
  launcher.LaunchMode mode = launcher.LaunchMode.platformDefault,
  String? webOnlyWindowName,
  bool addingHttpSchemeWhenFailed = false,
}) async {
  final url = uri.toString();
  final decodedUrl = Uri.decodeComponent(url);

  // check if the uri is the local file path
  if (localPathRegex.hasMatch(decodedUrl)) {
    return _afLaunchLocalUri(
      uri,
      context: context,
      onFailure: onFailure,
    );
  }

  final localCopy = await LocalCloudCopies.find(uri);
  if (context != null && !context.mounted) return false;
  if (localCopy != null) {
    return _afLaunchLocalUri(
      localCopy.uri,
      context: context,
      onFailure: onFailure,
    );
  }

  // on Linux or Android or Windows, add http scheme to the url if it is not present
  if ((UniversalPlatform.isLinux ||
          UniversalPlatform.isAndroid ||
          UniversalPlatform.isWindows) &&
      !isURL(url, {'require_protocol': true})) {
    uri = Uri.parse('https://$url');
  }

  /// opening an incorrect link will cause a system error dialog to pop up on macOS
  /// only use [canLaunchUrl] on macOS
  /// and there is an known issue with url_launcher on Linux where it fails to launch
  /// see https://github.com/flutter/flutter/issues/88463
  bool result = true;
  if (UniversalPlatform.isMacOS) {
    result = await launcher.canLaunchUrl(uri);
  }

  if (result) {
    try {
      // try to launch the uri directly
      result = await launcher.launchUrl(
        uri,
        mode: mode,
        webOnlyWindowName: webOnlyWindowName,
      );
    } on PlatformException catch (e) {
      Log.error('Failed to open uri: $e');
      return false;
    }
  }

  // if the uri is not a valid url, try to launch it with http scheme

  if (addingHttpSchemeWhenFailed &&
      !result &&
      !isURL(url, {'require_protocol': true})) {
    try {
      final uriWithScheme = Uri.parse('http://$url');
      result = await launcher.launchUrl(
        uriWithScheme,
        mode: mode,
        webOnlyWindowName: webOnlyWindowName,
      );
    } on PlatformException catch (e) {
      Log.error('Failed to open uri: $e');
      if (context != null && context.mounted) {
        _errorHandler(uri, context: context, onFailure: onFailure, e: e);
      }
    }
  }

  return result;
}

/// Launch the url string
///
/// See [afLaunchUri] for more details.
Future<bool> afLaunchUrlString(
  String url, {
  bool addingHttpSchemeWhenFailed = false,
  BuildContext? context,
  OnFailureCallback? onFailure,
  launcher.LaunchMode mode = launcher.LaunchMode.platformDefault,
}) async {
  final Uri uri;
  try {
    uri = Uri.parse(url);
  } on FormatException catch (e) {
    Log.error('Failed to parse url: $e');
    return false;
  }

  // try to launch the uri directly
  return afLaunchUri(
    uri,
    addingHttpSchemeWhenFailed: addingHttpSchemeWhenFailed,
    context: context,
    onFailure: onFailure,
    mode: mode,
  );
}

/// Launch the local uri
///
/// See [afLaunchUri] for more details.
Future<bool> _afLaunchLocalUri(
  Uri uri, {
  BuildContext? context,
  OnFailureCallback? onFailure,
}) async {
  // `Uri.file(path).toString()` produces a `file://` URI, not a filesystem
  // path. OpenFilex expects the latter, so strip the URI wrapper first.
  final decodedUrl = uri.scheme == 'file'
      ? uri.toFilePath()
      : Uri.decodeComponent(uri.toString());
  late OpenResult result;
  final isDirectory =
      FileSystemEntity.typeSync(decodedUrl) == FileSystemEntityType.directory;

  try {
    // open the file or directory with OpenFilex
    result = await openLocalFile(
      decodedUrl,
      type: isDirectory ? 'resource/folder' : null,
    );
    if (result.type != ResultType.done && !isDirectory) {
      // For a file that cannot be opened, fall back to its parent folder.
      final parentFolder = Directory(decodedUrl).parent.path;
      result = await openLocalFile(parentFolder);
    }
  } catch (e, stackTrace) {
    Log.error('Failed to open local path: $decodedUrl, error: $e\n$stackTrace');
    result = OpenResult(
      type: ResultType.error,
      message: e.toString(),
    );
  }
  // show the toast if the file is not found
  final message = switch (result.type) {
    ResultType.done => LocaleKeys.openFileMessage_success.tr(),
    ResultType.fileNotFound => LocaleKeys.openFileMessage_fileNotFound.tr(),
    ResultType.noAppToOpen => LocaleKeys.openFileMessage_noAppToOpenFile.tr(),
    ResultType.permissionDenied =>
      LocaleKeys.openFileMessage_permissionDenied.tr(),
    ResultType.error => LocaleKeys.failedToOpenUrl.tr(),
  };
  if (context != null && context.mounted) {
    showToastNotification(
      message: message,
      type: result.type == ResultType.done
          ? ToastificationType.success
          : ToastificationType.error,
    );
  }
  final openFileSuccess = result.type == ResultType.done;
  if (!openFileSuccess && onFailure != null) {
    onFailure(uri);
    Log.error('Failed to open file: $result.message');
  }
  return openFileSuccess;
}

void _errorHandler(
  Uri uri, {
  BuildContext? context,
  OnFailureCallback? onFailure,
  PlatformException? e,
}) {
  Log.error('Failed to open uri: $e');

  if (onFailure != null) {
    onFailure(uri);
  } else {
    showMessageToast(
      LocaleKeys.failedToOpenUrl.tr(args: [e?.message ?? "PlatformException"]),
      context: context,
    );
  }
}
