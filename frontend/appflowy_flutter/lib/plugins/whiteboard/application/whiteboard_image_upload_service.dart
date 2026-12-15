import 'dart:convert';
import 'dart:typed_data';
import 'package:appflowy/plugins/file_library/application/upload_names.dart';
import 'package:appflowy_backend/log.dart';
import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';
import '../../import_page/file_upload_service.dart';
import 'whiteboard_image_cache_service.dart';

/// Whiteboard image upload service
/// Handles uploading images to cloud storage and managing image URLs
class WhiteboardImageUploadService {
  /// Maximum image size for direct upload (10MB)
  /// Larger images should be compressed before upload
  static const int maxImageSizeBytes = 10 * 1024 * 1024; // 10MB

  /// Upload image and return the URL
  /// Returns the uploaded URL or throws an exception
  static Future<String> uploadImage(Uint8List imageBytes, String fileName) async {
    try {
      Log.info('[WhiteboardImage] Uploading image: $fileName (${_getFileSizeString(imageBytes.length)})');

      // Check file size
      if (imageBytes.length > maxImageSizeBytes) {
        Log.warn('[WhiteboardImage] Image size ${imageBytes.length} exceeds $maxImageSizeBytes, trying to upload anyway');
      }

      // Use existing FileUploadService to upload
      final fileUrl = await FileUploadService.uploadFile(imageBytes, fileName);
      Log.info('[WhiteboardImage] ✅ Image uploaded successfully: $fileUrl');
      return fileUrl;
    } catch (e) {
      Log.error('[WhiteboardImage] ❌ Upload failed: $e');
      rethrow;
    }
  }

  /// Upload image and return file metadata including URL
  /// This is useful for tracking uploaded images
  static Future<UploadedImageMetadata> uploadImageWithMetadata(
    Uint8List imageBytes,
    String originalFileName, {
    // 【存储爆炸修复 2026-07-02】exactFileName=true 时按传入名原样上传（内容寻址、幂等覆盖），
    // 不再追加时间戳+UUID 生成新名。默认 false 保持旧行为供其它调用方使用。
    bool exactFileName = false,
  }) async {
    final fileName =
        exactFileName ? originalFileName : _generateUniqueFileName(originalFileName);
    final fileUrl = await uploadImage(imageBytes, fileName);
    final fileHash = _calculateFileHash(imageBytes);

    return UploadedImageMetadata(
      id: const Uuid().v4(),
      url: fileUrl,
      fileName: fileName,
      fileSize: imageBytes.length,
      fileHash: fileHash,
      uploadedAt: DateTime.now().toIso8601String(),
    );
  }

  /// Convert dataURL to image bytes
  /// Returns (bytes, mimeType, originalFileName)
  static ({Uint8List bytes, String mimeType, String? originalFileName})?
      parseDataURL(String dataURL) {
    try {
      if (!dataURL.startsWith('data:')) {
        return null;
      }

      final mimeTypeEnd = dataURL.indexOf(';');
      if (mimeTypeEnd == -1) {
        return null;
      }

      final mimeType = dataURL.substring(5, mimeTypeEnd);
      final base64Data = dataURL.substring(mimeTypeEnd + 1);
      if (!base64Data.startsWith('base64,')) {
        return null;
      }

      final base64Content = base64Data.substring(7);
      final bytes = base64Decode(base64Content);

      // Extract original filename from mimeType if available
      String? originalFileName;
      if (mimeType.contains('filename=')) {
        final filenameMatch = RegExp(r'filename=([^;]+)').firstMatch(mimeType);
        if (filenameMatch != null) {
          originalFileName = filenameMatch.group(1);
        }
      }

      return (bytes: bytes, mimeType: mimeType.split(';').first, originalFileName: originalFileName);
    } catch (e) {
      Log.error('[WhiteboardImage] Failed to parse dataURL: $e');
      return null;
    }
  }

  /// Check if a URL is already an uploaded cloud URL
  static bool isCloudUrl(String url) {
    // Check if it's not a dataURL
    if (url.startsWith('data:')) {
      return false;
    }
    // Check if it's a http/https URL (cloud storage)
    return url.startsWith('http://') || url.startsWith('https://');
  }

  /// Process files map - upload any dataURL images to cloud
  /// Returns a new files map with cloud URLs
  /// 
  /// ✅ 修复：Excalidraw 的文件格式使用 'dataURL' 字段（不是 'data' 字段）
  /// 格式：{id, dataURL: "data:image/png;base64,...", mimeType, created}
  static Future<Map<String, dynamic>> processFilesForUpload(
    Map<String, dynamic> files, {
    bool forceUpload = false,
  }) async {
    final result = <String, dynamic>{};
    final uploadTasks = <String, Future<void>>{};

    for (final entry in files.entries) {
      final fileId = entry.key;
      final fileData = entry.value;

      if (fileData is! Map) {
        result[fileId] = fileData;
        continue;
      }

      final fileDataMap = Map<String, dynamic>.from(fileData as Map);

      // ✅ 关键修复：如果文件已有云 URL 且 forceUpload=false，跳过上传
      // 问题：之前每次打开白板操作后，api.getFiles() 返回的数据可能带有 url 字段（修复后合并了 url），
      // 但也可能仍然有 dataURL（base64），导致即使已有云 URL 也重新上传。
      // 修复：优先检查 url 字段，已有云 URL 则直接保留，不重新上传。
      final existingUrl = fileDataMap['url'] as String?;
      if (!forceUpload && existingUrl != null && isCloudUrl(existingUrl)) {
        // 已有云 URL，直接保留，不重新上传（无论是否有 dataURL）
        result[fileId] = fileDataMap;
        Log.info('[WhiteboardImage] File $fileId already has cloud URL, skipping upload');
        continue;
      }
      
      // ✅ 修复：同时检查 'dataURL' 和 'data' 字段
      // Excalidraw 使用 'dataURL'，而之前的代码只检查了 'data'
      final dataURL = (fileDataMap['dataURL'] as String?) ?? (fileDataMap['data'] as String?);

      if (dataURL != null && (dataURL.startsWith('data:') || forceUpload)) {
        // Need to upload this image to cloud
        final parsed = parseDataURL(dataURL);
        if (parsed != null) {
          final task = _uploadAndReplace(
            fileId: fileId,
            dataURL: dataURL,
            parsed: parsed,
            result: result,
            originalFileData: fileDataMap,
          );
          uploadTasks[fileId] = task;
        } else {
          result[fileId] = fileDataMap;
        }
      } else if (isCloudUrl(dataURL ?? '')) {
        // Already a cloud URL, keep as is
        result[fileId] = fileDataMap;
      } else {
        // No recognized format, keep as is
        result[fileId] = fileDataMap;
      }
    }

    // Wait for all uploads to complete
    if (uploadTasks.isNotEmpty) {
      Log.info('[WhiteboardImage] Waiting for ${uploadTasks.length} image uploads...');
      await Future.wait(uploadTasks.values);
      Log.info('[WhiteboardImage] ✅ All images uploaded');
    }

    return result;
  }

  static Future<void> _uploadAndReplace({
    required String fileId,
    required String dataURL,
    required ({Uint8List bytes, String mimeType, String? originalFileName}) parsed,
    required Map<String, dynamic> result,
    Map<String, dynamic>? originalFileData,
  }) async {
    try {
      // 【存储爆炸修复 2026-07-02】文件名改为内容寻址：fileId 即 Excalidraw 对图片内容的
      // SHA-1，同一张图永远映射到同一个 blob 名。此前用 时间戳+UUID 生成唯一名，一旦上游
      // url 字段丢失触发重传，每次都会新建一个 blob、永不覆盖——协作时曾单日泄漏 12 万个
      // 文件/110GB。内容寻址后即使再发生重传也只是幂等覆盖同名对象，存储不再增长。
      final ext = _extensionForMimeType(parsed.mimeType);
      final metadata = await uploadImageWithMetadata(
        parsed.bytes,
        'whiteboard_image_$fileId$ext',
        exactFileName: true,
      );
      await UploadNames.remember(metadata.url, parsed.originalFileName);

      // ⚡ 写入本地磁盘缓存：导入图片上传成功后立即落盘，
      // 这样首次切换视图回来即可命中本地缓存，无需回源云端下载。
      await WhiteboardImageCacheService().write(fileId, parsed.bytes);

      // ✅ 关键修复：保留 Excalidraw 原始格式，同时添加云 URL 信息
      // Excalidraw 需要 'dataURL' 字段来显示图片
      // 'url' 字段存储云 URL，用于持久化恢复
      result[fileId] = {
        'id': fileId,
        'dataURL': dataURL, // ✅ 保留原始 base64 dataURL，加载时用于注入 Excalidraw
        'mimeType': parsed.mimeType,
        'created': originalFileData?['created'] ?? DateTime.now().millisecondsSinceEpoch,
        // 云存储元数据
        'url': metadata.url,
        'fileName': metadata.fileName,
        'fileSize': metadata.fileSize,
        'fileHash': metadata.fileHash,
        'uploadedAt': metadata.uploadedAt,
        'source': 'cloud',
      };
      Log.info('[WhiteboardImage] ✅ Uploaded $fileId -> ${metadata.url}');
    } catch (e) {
      Log.error('[WhiteboardImage] ❌ Failed to upload $fileId: $e');
      // 上传失败，保留原始数据格式
      if (originalFileData != null) {
        result[fileId] = originalFileData;
      } else {
        result[fileId] = {
          'id': fileId,
          'dataURL': dataURL,
          'mimeType': parsed.mimeType,
          'created': DateTime.now().millisecondsSinceEpoch,
          'uploadError': e.toString(),
        };
      }
      // 不能把单图失败伪装成成功：上层需要保留本次待上传数据并在下一次
      // 保存时重试，否则会打印“全部上传完成”但云端没有对应图片。
      rethrow;
    }
  }

  /// mimeType → 文件扩展名（内容寻址命名用）
  static String _extensionForMimeType(String mimeType) {
    switch (mimeType) {
      case 'image/jpeg':
      case 'image/jpg':
        return '.jpg';
      case 'image/gif':
        return '.gif';
      case 'image/webp':
        return '.webp';
      case 'image/svg+xml':
        return '.svg';
      default:
        return '.png';
    }
  }

  /// Generate unique file name
  static String _generateUniqueFileName(String originalName) {
    final ext = originalName.contains('.')
        ? originalName.substring(originalName.lastIndexOf('.'))
        : '.png';
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final uuid = const Uuid().v4().substring(0, 8);
    final baseName = originalName.contains('.')
        ? originalName.substring(0, originalName.lastIndexOf('.'))
        : originalName;
    // Sanitize filename
    final sanitized = baseName.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_').substring(0, 30);
    return 'whiteboard_${sanitized}_${timestamp}_$uuid$ext';
  }

  /// Calculate file hash for deduplication
  static String _calculateFileHash(Uint8List bytes) {
    final digest = md5.convert(bytes);
    return digest.toString();
  }

  /// Get human readable file size
  static String _getFileSizeString(int fileSizeInBytes) {
    if (fileSizeInBytes < 1024) {
      return '${fileSizeInBytes}B';
    } else if (fileSizeInBytes < 1024 * 1024) {
      return '${(fileSizeInBytes / 1024).toStringAsFixed(1)}KB';
    } else if (fileSizeInBytes < 1024 * 1024 * 1024) {
      return '${(fileSizeInBytes / (1024 * 1024)).toStringAsFixed(1)}MB';
    } else {
      return '${(fileSizeInBytes / (1024 * 1024 * 1024)).toStringAsFixed(1)}GB';
    }
  }
}

/// Metadata for uploaded images
class UploadedImageMetadata {
  final String id;
  final String url;
  final String fileName;
  final int fileSize;
  final String fileHash;
  final String uploadedAt;

  UploadedImageMetadata({
    required this.id,
    required this.url,
    required this.fileName,
    required this.fileSize,
    required this.fileHash,
    required this.uploadedAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'url': url,
        'fileName': fileName,
        'fileSize': fileSize,
        'fileHash': fileHash,
        'uploadedAt': uploadedAt,
      };

  factory UploadedImageMetadata.fromJson(Map<String, dynamic> json) =>
      UploadedImageMetadata(
        id: json['id'] as String,
        url: json['url'] as String,
        fileName: json['fileName'] as String,
        fileSize: json['fileSize'] as int,
        fileHash: json['fileHash'] as String,
        uploadedAt: json['uploadedAt'] as String,
      );
}
