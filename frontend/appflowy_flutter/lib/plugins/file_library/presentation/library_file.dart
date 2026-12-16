import 'dart:io';

import 'package:appflowy/features/agent/application/agent_artifact_preview.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;

enum LibraryFileKind {
  all('全部'),
  document('文档'),
  spreadsheet('表格'),
  slides('演示文稿'),
  image('图片'),
  web('网页'),
  data('数据'),
  audio('音频'),
  video('视频'),
  other('其他');

  const LibraryFileKind(this.label);
  final String label;
}

LibraryFileKind libraryFileKind(String name) =>
    switch (p.extension(name).toLowerCase()) {
      '.doc' ||
      '.docx' ||
      '.docm' ||
      '.epub' ||
      '.odt' ||
      '.pdf' ||
      '.txt' ||
      '.md' ||
      '.markdown' ||
      '.rtf' =>
        LibraryFileKind.document,
      '.xls' ||
      '.xlsx' ||
      '.xlsm' ||
      '.ods' ||
      '.csv' ||
      '.tsv' =>
        LibraryFileKind.spreadsheet,
      '.ppt' ||
      '.pptm' ||
      '.pptx' ||
      '.odp' ||
      '.key' =>
        LibraryFileKind.slides,
      '.png' ||
      '.jpg' ||
      '.jpeg' ||
      '.gif' ||
      '.webp' ||
      '.svg' ||
      '.bmp' ||
      '.ico' ||
      '.avif' ||
      '.heic' ||
      '.tif' ||
      '.tiff' =>
        LibraryFileKind.image,
      '.html' || '.htm' || '.xhtml' => LibraryFileKind.web,
      '.json' ||
      '.jsonl' ||
      '.xml' ||
      '.yaml' ||
      '.yml' ||
      '.toml' ||
      '.sql' ||
      '.parquet' =>
        LibraryFileKind.data,
      final ext when artifactTextExtensions.contains(ext) =>
        LibraryFileKind.data,
      final ext when lookupMimeType('file$ext')?.startsWith('audio/') == true =>
        LibraryFileKind.audio,
      final ext when lookupMimeType('file$ext')?.startsWith('video/') == true =>
        LibraryFileKind.video,
      _ => LibraryFileKind.other,
    };

class LibraryFileIcon extends StatelessWidget {
  const LibraryFileIcon(this.name, {super.key, this.size = 22});

  final String name;
  final double size;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = switch (libraryFileKind(name)) {
      LibraryFileKind.document when name.toLowerCase().endsWith('.pdf') => (
          Icons.picture_as_pdf_rounded,
          const Color(0xffdb5145)
        ),
      LibraryFileKind.document => (
          Icons.description_rounded,
          const Color(0xff5183d9)
        ),
      LibraryFileKind.spreadsheet => (
          Icons.table_chart_rounded,
          const Color(0xff209267)
        ),
      LibraryFileKind.slides => (
          Icons.slideshow_rounded,
          const Color(0xffdf703e)
        ),
      LibraryFileKind.image => (Icons.image_rounded, const Color(0xff428eaf)),
      LibraryFileKind.web => (
          Icons.integration_instructions_rounded,
          const Color(0xff8265cb)
        ),
      LibraryFileKind.data => (
          Icons.data_object_rounded,
          const Color(0xff198c98)
        ),
      LibraryFileKind.audio => (
          Icons.audio_file_rounded,
          const Color(0xffb55692)
        ),
      LibraryFileKind.video => (
          Icons.video_file_rounded,
          const Color(0xff6e71c2)
        ),
      _ => (Icons.insert_drive_file_rounded, const Color(0xff858990)),
    };
    return Icon(
      icon,
      size: size,
      color: Theme.of(context).brightness == Brightness.dark
          ? Color.lerp(color, Colors.white, .24)
          : color,
    );
  }
}

String libraryFileSize(int bytes) {
  if (bytes >= 1 << 30) {
    final gb = (bytes / (1 << 30)).toStringAsFixed(2);
    return '${gb.replaceFirst(RegExp(r'\.?0+$'), '')} GB';
  }
  if (bytes >= 1 << 20) return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
  if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '$bytes B';
}

Future<bool> saveLibraryFileAs(
  String name,
  Stream<List<int>> content, {
  String? localPath,
  bool Function()? canSave,
}) async {
  final mobile = Platform.isAndroid || Platform.isIOS;
  final bytes = mobile ? await http.ByteStream(content).toBytes() : null;
  if (canSave?.call() == false) return false;
  final path = await FilePicker.platform.saveFile(
    dialogTitle: '另存为',
    fileName: p.posix
        .basename(name.replaceAll('\\', '/'))
        .replaceAll(RegExp(r'[<>:"|?*\x00-\x1f]'), '_'),
    bytes: bytes,
  );
  if (path == null || canSave?.call() == false) return false;
  if (mobile) return true;
  if (localPath != null && p.equals(path, localPath)) return true;

  // Stage beside the destination so a failed or revoked download cannot
  // replace the user's existing file, even when saving to another drive.
  final temp = await Directory(p.dirname(path)).createTemp('.ponynotes-');
  try {
    final pending = File(p.join(temp.path, 'download'));
    final sink = pending.openWrite();
    try {
      await sink.addStream(content);
    } finally {
      await sink.close();
    }
    if (canSave?.call() == false) return false;
    await pending.rename(path);
    return true;
  } finally {
    await temp.delete(recursive: true);
  }
}
