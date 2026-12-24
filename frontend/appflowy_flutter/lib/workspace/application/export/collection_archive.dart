import 'dart:io';
import 'dart:isolate';

import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

String collectionName(String raw) {
  var name = String.fromCharCodes(raw.trim().runes.take(55))
      .replaceAll(RegExp(r'[\x00-\x1f<>:"/\\|?*]'), '_')
      .replaceFirst(RegExp(r'[. ]+$'), '');
  if (name.isEmpty) return '未命名';
  if (RegExp(
    r'^(con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³]) *(\.|$)',
    caseSensitive: false,
  ).hasMatch(name)) {
    name = '_$name';
  }
  return name;
}

class CollectionCancelled implements Exception {}

/// Resolve all names before rendering, so links to later siblings work too.
class CollectionArchive {
  CollectionArchive({
    required this.children,
    required this.extension,
    required this.render,
    required this.progress,
  });

  final Future<List<ViewPB>> Function(ViewPB) children;
  final String Function(ViewPB) extension;
  final Future<List<int>> Function(
    ViewPB,
    Directory,
    String,
    Map<String, String>,
    void Function(String),
  ) render;
  final void Function(String label, int done, int total) progress;
  final _targets = <String, String>{};
  final _pages = <ViewPB>[];
  final _seen = <String>{};
  final _issues = <String>[];
  final _entries = <String, String?>{};
  bool _cancelled = false;
  SendPort? _stop;

  void cancel() {
    _cancelled = true;
    _stop?.send(null);
  }

  void _check() {
    if (_cancelled) throw CollectionCancelled();
  }

  Future<void> _visit(ViewPB view, String base, {bool space = false}) async {
    _check();
    if (view.id.isEmpty || !_seen.add(view.id)) {
      _issues.add('$base：页面标识缺失或重复，未继续遍历');
      return;
    }
    progress(base, _seen.length, 0);
    List<ViewPB> items;
    try {
      items = await children(view);
    } catch (_) {
      _issues.add('$base：无法读取子页面');
      items = const [];
    }
    final container = space ||
        view.layout == ViewLayoutPB.Folder ||
        view.layout == ViewLayoutPB.Notebook ||
        items.isNotEmpty;
    final names = <String>{'assets', '导出问题.txt'};
    if (container) _entries['$base/'] = null;
    if (!space) {
      final suffix = extension(view);
      final filename = '${p.posix.basename(base)}$suffix';
      _targets[view.id] = container ? '$base/$filename' : '$base$suffix';
      _pages.add(view);
      if (container) names.add(filename.toLowerCase());
    }
    for (final child in items) {
      final stem = collectionName(child.name);
      final suffix = extension(child);
      var name = stem;
      for (var i = 1;
          names.contains(name.toLowerCase()) ||
              names.contains('$name$suffix'.toLowerCase());
          i++) {
        name = '$stem ($i)';
      }
      names
        ..add(name.toLowerCase())
        ..add('$name$suffix'.toLowerCase());
      await _visit(child, '$base/$name');
    }
  }

  Future<int> build(
    ViewPB root,
    Directory scratch,
    File zip, {
    required bool space,
  }) async {
    final base = collectionName(root.name);
    await _visit(root, base, space: space);
    final targets = Map<String, String>.unmodifiable(_targets);
    for (var i = 0; i < _pages.length; i++) {
      _check();
      final view = _pages[i];
      final path = targets[view.id]!;
      progress(path, i, _pages.length);
      final temp = await scratch.createTemp('page-');
      final List<int> bytes;
      try {
        bytes = await render(
          view,
          temp,
          path,
          targets,
          (message) => _issues.add('$path：$message'),
        );
      } catch (_) {
        _issues.add('$path：无法导出此页');
        continue;
      }
      _check();
      final file = await File(p.join(temp.path, 'body')).writeAsBytes(bytes);
      _entries[path] = file.path;
      final assets = Directory(p.join(temp.path, 'assets'));
      if (await assets.exists()) {
        await for (final entity
            in assets.list(recursive: true, followLinks: false)) {
          if (entity is! File) continue;
          final relative =
              p.split(p.relative(entity.path, from: temp.path)).join('/');
          final dest = '${p.posix.dirname(path)}/$relative';
          if (_entries.containsKey(dest)) {
            _issues.add('$dest：资源名称冲突');
          } else {
            _entries[dest] = entity.path;
          }
        }
      }
    }
    _check();
    if (_issues.isNotEmpty) {
      final report = await File(p.join(scratch.path, 'issues')).writeAsString(
        _issues.join('\n'),
      );
      _entries['$base/导出问题.txt'] = report.path;
    }
    progress('正在打包', _pages.length, _pages.length);
    final control = ReceivePort()
      ..listen((port) {
        _stop = port as SendPort;
        if (_cancelled) cancel();
      });
    try {
      await _pack(zip.path, _entries, control.sendPort);
      _check();
      return _issues.length;
    } finally {
      control.close();
      _stop = null;
    }
  }
}

// Only paths cross the isolate boundary. Store large binaries without deflating
// them: archive's deflater otherwise buffers the entire compressed entry.
Future<void> _pack(String path, Map<String, String?> files, SendPort control) =>
    Isolate.run(() async {
      final zip = ZipFileEncoder()..create(path);
      var cancelled = false;
      final stop = ReceivePort()..listen((_) => cancelled = true);
      control.send(stop.sendPort);
      try {
        for (final entry in files.entries) {
          // Synchronous ZIP writes otherwise starve the cancellation port.
          await Future<void>.delayed(Duration.zero);
          if (cancelled) break;
          final source = entry.value;
          if (source == null) {
            zip.addArchiveFile(ArchiveFile.directory(entry.key)..mode = 0x1ed);
          } else {
            final input = InputFileStream(source);
            try {
              final file = ArchiveFile.stream(entry.key, input);
              if (file.size > 1024 * 1024) {
                file.compression = CompressionType.none;
              }
              zip.addArchiveFile(file);
            } finally {
              await input.close();
            }
          }
        }
      } finally {
        stop.close();
        await zip.close();
      }
    });
