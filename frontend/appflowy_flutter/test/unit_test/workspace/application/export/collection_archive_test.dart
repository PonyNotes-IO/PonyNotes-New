import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:appflowy/workspace/application/export/collection_archive.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory scratch;
  late File zip;
  setUp(() async {
    scratch = await Directory.systemTemp.createTemp('test-export-');
    zip = File(p.join(scratch.path, 'notes.zip'));
  });
  tearDown(() => scratch.delete(recursive: true));

  ViewPB folder(String id, String name, [List<ViewPB> children = const []]) =>
      ViewPB(
        id: id,
        name: name,
        layout: ViewLayoutPB.Folder,
        childViews: children,
      );

  Future<Archive> unpack() async => ZipDecoder().decodeBytes(
        await zip.readAsBytes(),
        verify: true,
      );

  test('private space: directory tree, forward links, names and resources',
      () async {
    final root = folder('root', '私有', [
      folder('a', '资料', [
        ViewPB(id: 'first', name: 'A'),
        ViewPB(id: 'second', name: 'a'),
        ViewPB(id: 'third', name: 'a (1)'),
        ViewPB(id: 'blank', name: '..'),
        ViewPB(id: 'device', name: 'CON.txt'),
        folder('empty', '空'),
      ]),
      folder('b', '资料'),
      ViewPB(id: 'unsafe', name: '../a:b*?<>|"\\'),
    ]);
    final archive = CollectionArchive(
      children: (page) async => page.childViews,
      extension: (_) => '.md',
      render: (page, temp, path, targets, warn) async {
        if (page.id == 'first') {
          final file = File(p.join(temp.path, 'assets', '图.png'));
          await file.create(recursive: true);
          await file.writeAsBytes([1, 2, 3]);
          return utf8.encode(targets['second']!);
        }
        return page.id == 'blank' ? [] : utf8.encode(page.id);
      },
      progress: (_, __, ___) {},
    );
    expect(await archive.build(root, scratch, zip, space: true), 0);
    final files = await unpack();
    expect(files.findFile('私有/私有.md'), isNull);
    expect(files.findFile('私有/资料/空/'), isNotNull);
    expect(files.findFile('私有/资料/未命名.md')!.size, 0);
    expect(files.findFile('私有/资料/_CON.txt.md'), isNotNull);
    expect(files.findFile('私有/资料/assets/图.png')!.content, [1, 2, 3]);
    expect(
      utf8.decode(files.findFile('私有/资料/A.md')!.content),
      '私有/资料/a (1).md',
    );
    expect(utf8.decode(files.findFile('私有/资料/a (1) (1).md')!.content), 'third');
    expect(utf8.decode(files.findFile('私有/资料 (1)/资料 (1).md')!.content), 'b');
    expect(
      files.every((file) => !file.name.contains(RegExp(r'\.\./|[<>:"\\|?*]'))),
      isTrue,
    );
  });

  test('folder body, cycle and partial failures with a large surviving file',
      () async {
    final root = folder('id', '文件夹', [
      ViewPB(id: 'id', name: '返回'),
      ViewPB(id: 'failed', name: '失败'),
      ViewPB(id: 'large', name: '其余页面'),
    ]);
    final archive = CollectionArchive(
      children: (page) async {
        if (page.id == 'failed') throw StateError('not readable');
        return page.childViews;
      },
      extension: (_) => '.pdf',
      render: (page, temp, path, targets, warn) async {
        if (page.id == 'failed') throw StateError('bad page');
        if (page.id == 'large') return Uint8List(1024 * 1024 + 1)..last = 42;
        warn('附件缺失');
        return utf8.encode('正文');
      },
      progress: (_, __, ___) {},
    );
    expect(await archive.build(root, scratch, zip, space: false), 4);
    final files = await unpack();
    expect(utf8.decode(files.findFile('文件夹/文件夹.pdf')!.content), '正文');
    expect(files.findFile('文件夹/其余页面.pdf')!.content.last, 42);
    expect(files.findFile('文件夹/失败.pdf'), isNull);
    final report = utf8.decode(files.findFile('文件夹/导出问题.txt')!.content);
    for (final problem in ['附件缺失', '返回', '无法读取子页面', '失败.pdf']) {
      expect(report, contains(problem));
    }
  });

  test('cancelling during conversion stops before the next page', () async {
    final root = folder('root', '资料', [folder('later', '下页')]);
    final visited = <String>[];
    late CollectionArchive archive;
    archive = CollectionArchive(
      children: (page) async => page.childViews,
      extension: (_) => '.md',
      render: (page, temp, path, targets, warn) async {
        visited.add(page.id);
        archive.cancel();
        return [];
      },
      progress: (_, __, ___) {},
    );
    await expectLater(
      archive.build(root, scratch, zip, space: false),
      throwsA(isA<CollectionCancelled>()),
    );
    expect(visited, ['root']);
    expect(await zip.exists(), isFalse);
  });
}
