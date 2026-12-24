import 'dart:convert';
import 'dart:io';

import 'package:appflowy/env/cloud_env.dart';
import 'package:appflowy/plugins/document/application/document_data_pb_extension.dart';
import 'package:appflowy/plugins/document/application/document_service.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/image/common.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/plugins.dart';
import 'package:appflowy/plugins/import_page/file_upload_service.dart';
import 'package:appflowy/shared/custom_image_cache_manager.dart';
import 'package:appflowy/shared/markdown_to_document.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/workspace/application/settings/application_data_storage.dart';
import 'package:appflowy/workspace/application/settings/share/export_service.dart';
import 'package:appflowy/workspace/application/view/view_ext.dart';
import 'package:appflowy/workspace/presentation/widgets/more_view_actions/widgets/pdf_html_encoder_wrapper.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:appflowy_editor_plugins/appflowy_editor_plugins.dart';
import 'package:flowy_infra/uuid.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

Future<List<int>> exportCollectionDocument(
  ViewPB view, {
  required bool pdf,
  required Directory temp,
  required String path,
  required Map<String, String> targets,
  required void Function(String) warn,
}) async {
  // Snapshot reads reuse open editors without registering every exported page.
  final result = await DocumentService()
      .getDocument(documentId: view.id)
      .timeout(const Duration(seconds: 30));
  final document = result.fold(
    (data) => data.toDocument(),
    (error) => throw StateError(error.msg),
  );
  if (document == null) throw StateError('无法读取文档');
  return renderCollectionDocument(
    document,
    title: view.nameOrDefault,
    pdf: pdf,
    temp: temp,
    path: path,
    targets: targets,
    warn: warn,
  );
}

Future<List<int>> renderCollectionDocument(
  Document document, {
  required String title,
  required bool pdf,
  required Directory temp,
  required String path,
  required Map<String, String> targets,
  required void Function(String) warn,
}) async {
  final page = _Page(temp, p.posix.dirname(path), targets, warn);
  try {
    await page.prepare(document.root);
  } finally {
    page.client.close();
  }
  final markdown = renderDocumentMarkdown(
    document,
    blockParsers: [
      for (final entry in page.blocks.entries)
        _BlockParser(entry.key, entry.value),
    ],
  );
  if (!pdf) {
    return utf8
        .encode(markdown.trim().isEmpty ? '# ${_label(title)}\n' : markdown);
  }
  return renderDocumentPdf(
    _label(title),
    markdown,
    images: page.images,
    links: page.links,
    warn: warn,
  );
}

String _label(String text) =>
    text.replaceAll(RegExp(r'[\r\n]+'), ' ').replaceAllMapped(
          RegExp(r'[\\\[\]*_`<>]'),
          (match) => '\\${match[0]}',
        );

// Prepare asynchronous blocks before the editor's synchronous Markdown pass.
class _BlockParser extends NodeParser {
  const _BlockParser(this.id, this.values);

  @override
  final String id;
  final Map<String, String> values;

  @override
  String transform(Node node, DocumentMarkdownEncoder? encoder) =>
      values[node.id]!;
}

class _Page {
  _Page(this.temp, this.directory, this.targets, this.warn);

  final Directory temp;
  final String directory;
  final Map<String, String> targets;
  final void Function(String) warn;
  final client = http.Client();
  final blocks = <String, Map<String, String>>{};
  final images = <String, File>{};
  final links = <String>{};
  final _assets = <(String, String), String>{};

  String? _target(String id) {
    final target = targets[id];
    if (target == null) {
      warn('链接页面不在导出范围内：$id');
      return null;
    }
    final relative = p.posix.relative(target, from: directory);
    final link = relative
        .split('/')
        .map(Uri.encodeComponent)
        .join('/')
        .replaceAll('(', '%28')
        .replaceAll(')', '%29');
    assert(
      p.posix.normalize(p.posix.join(directory, Uri.decodeComponent(link))) ==
          target,
    );
    links.add(link);
    return link;
  }

  String? _pageId(String url) {
    if (targets.containsKey(url)) return url;
    final uri = Uri.tryParse(url);
    if (uri != null && (uri.scheme == 'ponynotes' || uri.path == '/share')) {
      return uri.queryParameters['viewId'];
    }
    return null;
  }

  String _title(String id) =>
      _label(p.posix.basenameWithoutExtension(targets[id] ?? id));

  String _reference(String id) {
    final href = _target(id);
    final title = _title(id);
    return href == null ? title : '[$title]($href)';
  }

  // This is the detached document built from the export snapshot, not editor state.
  void _rewriteInlineLinks(List<dynamic> delta) {
    for (final op in delta.whereType<Map>()) {
      final attrs = op['attributes'];
      if (attrs is! Map) continue;
      final mention = attrs[MentionBlockKeys.mention];
      var href = attrs[BuiltInAttributeKey.href];
      if (mention is Map) {
        final id = mention[MentionBlockKeys.pageId];
        if (id is String && id.isNotEmpty) {
          op['insert'] = _title(id);
          attrs[BuiltInAttributeKey.href] = _target(id);
          continue;
        }
        href = mention[MentionBlockKeys.url] ?? href;
        op['insert'] = mention[MentionBlockKeys.originalText] ??
            mention[MentionBlockKeys.date] ??
            mention[MentionBlockKeys.userName] ??
            href ??
            op['insert'];
      }
      if (href is String) {
        final id = _pageId(href);
        attrs[BuiltInAttributeKey.href] =
            id == null ? href : _target(id) ?? href;
      }
    }
  }

  Future<void> prepare(Node node) async {
    final attrs = node.attributes;
    final delta = attrs[blockComponentDelta];
    if (delta is List) _rewriteInlineLinks(delta);
    String? text;
    switch (node.type) {
      case CustomImageBlockKeys.type:
        text = await _image(
          attrs[CustomImageBlockKeys.url],
          attrs[CustomImageBlockKeys.imageType],
        );
      case MultiImageBlockKeys.type:
        final items = attrs[MultiImageBlockKeys.images] as List? ?? const [];
        final buffer = StringBuffer();
        for (final item in items.whereType<Map>()) {
          // Separate paragraphs let the PDF renderer page-break between images.
          buffer.writeln(await _image(item['url'], item['type']));
          buffer.writeln();
        }
        if (buffer.isEmpty || items.any((item) => item is! Map)) {
          warn('图片信息缺失');
        }
        text = buffer.toString();
      case FileBlockKeys.type:
        final String name = attrs[FileBlockKeys.name] ?? '附件';
        final String url = attrs[FileBlockKeys.url] ?? '';
        final link = await _asset(
          'files',
          url,
          name,
          local:
              attrs[FileBlockKeys.urlType] == FileUrlType.local.toIntValue() ||
                  (attrs[FileBlockKeys.urlType] == null && p.isAbsolute(url)),
        );
        text =
            link == null ? '${_label(name)}（附件缺失）' : '[${_label(name)}]($link)';
      case DatabaseBlockKeys.gridType:
      case DatabaseBlockKeys.boardType:
      case DatabaseBlockKeys.calendarType:
        final String id = attrs[DatabaseBlockKeys.viewID] ?? '';
        if (targets.containsKey(id)) {
          text = _reference(id);
        } else {
          final link = await _asset('database', id, 'database.csv');
          text = link == null ? '数据库缺失' : '[数据库]($link)';
        }
      case SubPageBlockKeys.type:
        text = _reference(attrs[SubPageBlockKeys.viewId] ?? '');
      case VideoBlockKeys.type:
        final String url = attrs[VideoBlockKeys.url] ?? '';
        final link = await _asset(
          'files',
          url,
          Uri.tryParse(url)?.path ?? '',
          local: p.isAbsolute(url),
        );
        text = link == null ? '视频缺失' : '[视频]($link)';
      case LinkPreviewBlockKeys.type:
        final String url = attrs[LinkPreviewBlockKeys.url] ?? '';
        final id = _pageId(url);
        text = id == null ? '[${_label(url)}]($url)' : _reference(id);
    }
    if (text != null) {
      (blocks[node.type] ??= {})[node.id] = '\n$text\n\n';
    }
    for (final child in node.children) {
      await prepare(child);
    }
  }

  Future<String> _image(String? url, int? type) async {
    final link = await _asset(
      'images',
      url ?? '',
      Uri.tryParse(url ?? '')?.path ?? '',
      local: type == CustomImageType.local.toIntValue() ||
          (type == null && p.isAbsolute(url ?? '')),
    );
    return link == null ? '图片缺失' : '![图片]($link)';
  }

  Future<String?> _asset(
    String kind,
    String source,
    String name, {
    bool local = false,
  }) async {
    final key = (kind, source);
    if (_assets.containsKey(key)) return _assets[key];
    final ext = p.posix.extension(name);
    final suffix = RegExp(r'^\.[a-zA-Z0-9]{1,16}$').hasMatch(ext) ? ext : '';
    final filename = '${uuid()}$suffix';
    final pending = File(p.join(temp.path, filename));
    try {
      if (source.isEmpty) throw const FormatException();
      if (kind == 'database') {
        final result = await BackendExportService.exportDatabaseAsCSV(source);
        final csv = result.fold(
          (data) => data.data,
          (error) => throw StateError(error.msg),
        );
        if (csv.isEmpty) throw const FormatException();
        await pending.writeAsString('\uFEFF$csv');
      } else if (local) {
        final root = await getIt<ApplicationDataStorage>().getPath();
        final folder = Directory(p.join(root, kind));
        // Never open document-supplied paths directly, including symlink escapes.
        final basename = p.basename(source);
        if (!p.equals(p.dirname(source), folder.path) ||
            basename.contains(':') ||
            await FileSystemEntity.isLink(folder.path)) {
          throw const FormatException();
        }
        final file = File(p.join(folder.path, basename));
        final canonical = await file.resolveSymbolicLinks();
        if (!p.equals(
          p.dirname(canonical),
          await folder.resolveSymbolicLinks(),
        )) {
          throw const FormatException();
        }
        await File(canonical).copy(pending.path);
      } else {
        await _download(source, pending, image: kind == 'images');
      }
      if (kind == 'images' && await pending.length() == 0) {
        throw const FormatException();
      }
      final assets = await Directory(p.join(temp.path, 'assets')).create();
      final file = await pending.rename(p.join(assets.path, filename));
      final link = 'assets/$filename';
      if (kind == 'images') {
        images[link] = file;
      } else {
        links.add(link);
      }
      return _assets[key] = link;
    } catch (_) {
      warn(
        switch (kind) {
          'images' => '无法导出图片',
          'files' => '无法导出附件：$name',
          _ => '无法导出数据库：$source',
        },
      );
      return null;
    }
  }

  Future<void> _download(
    String source,
    File pending, {
    required bool image,
  }) async {
    final uri = Uri.parse(source);
    if ((uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException();
    }
    if (image) {
      final cached = await CustomImageCacheManager().getFileFromCache(source);
      if (cached != null &&
          cached.originalUrl == source &&
          await cached.file.exists()) {
        await cached.file.copy(pending.path);
        return;
      }
    }
    final request = http.Request('GET', uri);
    if (uri.path.startsWith('/api/file_storage/')) {
      final base = getIt<AppFlowyCloudSharedEnv>().appflowyCloudConfig.base_url;
      if (uri.origin == Uri.parse(base).origin) {
        request.followRedirects = false;
        request.headers['Authorization'] =
            'Bearer ${await FileUploadService.getValidAccessToken()}';
      }
    }
    const timeout = Duration(seconds: 30);
    final response = await client.send(request).timeout(timeout);
    if (response.statusCode != HttpStatus.ok) {
      await response.stream.listen(null).cancel();
      throw HttpException('HTTP ${response.statusCode}');
    }
    await response.stream.timeout(timeout).pipe(pending.openWrite());
  }
}
