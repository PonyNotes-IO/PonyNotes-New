import 'dart:io';

import 'package:ffi/ffi.dart';
// win32 is already resolved by the application; keep this Dart-only change.
// ignore: depend_on_referenced_packages
import 'package:win32/win32.dart';

bool skipFolderEntityByAttributes(String path) {
  if (!Platform.isWindows) return false;
  // Use extended-length paths for nested Windows directories. Reparse points
  // include junctions, which should not be treated as ordinary directories.
  final extended = path.startsWith('\\\\?\\')
      ? path
      : path.startsWith('\\\\')
          ? '\\\\?\\UNC\\${path.substring(2)}'
          : '\\\\?\\$path';
  final pointer = extended.toNativeUtf16();
  try {
    final attributes = GetFileAttributes(pointer);
    if (attributes == 0xffffffff) {
      throw FileSystemException('Cannot inspect folder entry', path);
    }
    return attributes &
            (FILE_ATTRIBUTE_HIDDEN | FILE_ATTRIBUTE_REPARSE_POINT) !=
        0;
  } finally {
    malloc.free(pointer);
  }
}
