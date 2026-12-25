import 'dart:convert';
import 'dart:io';

import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/workspace/application/export/collection_document.dart';
import 'package:appflowy/workspace/application/settings/application_data_storage.dart';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

class _Storage extends ApplicationDataStorage {
  _Storage(this.root);
  final Directory root;
  @override
  Future<String> getPath() async => root.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('notes-render-');
    getIt.pushNewScope();
    getIt.registerSingleton<ApplicationDataStorage>(_Storage(temp));
  });
  tearDown(() async {
    await getIt.popScope();
    await temp.delete(recursive: true);
  });

  test('renders links and managed assets without leaking other files',
      () async {
    final managed = File(p.join(temp.path, 'files', 'file.txt'));
    await managed.create(recursive: true);
    await managed.writeAsString('exported');
    final outside =
        await File(p.join(temp.path, 'other.txt')).writeAsString('private');
    final image = File(p.join(temp.path, 'images', 'photo.png'));
    await image.create(recursive: true);
    await image.writeAsBytes(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      ),
    );
    final warnings = <String>[];
    final document = Document.fromJson({
      'document': {
        'type': 'page',
        'children': [
          {
            'type': 'sub_page',
            'data': {'view_id': 'next'},
          },
          {
            'type': 'image',
            'data': {'url': image.path},
          },
          for (final file in [managed, managed, outside])
            {
              'type': 'file',
              'data': {'url': file.path, 'name': p.basename(file.path)},
            },
        ],
      },
    });
    final markdown = utf8.decode(
      await renderCollectionDocument(
        document,
        title: '导出',
        pdf: false,
        temp: temp,
        path: '资料/一/正文.md',
        targets: const {'next': '资料/B (1).md'},
        warn: warnings.add,
      ),
    );
    expect(markdown, contains('../B%20%281%29.md'));
    expect(markdown, contains('![图片](assets/'));
    expect(markdown, contains('[file.txt](assets/'));
    expect(markdown, isNot(contains(temp.path)));
    expect(warnings.single, contains('other.txt'));
    final assets = await Directory(p.join(temp.path, 'assets')).list().toList();
    expect(assets, hasLength(2));
    final copy = assets.singleWhere((file) => file.path.endsWith('.txt'));
    expect(await File(copy.path).readAsString(), 'exported');
  });

  test('blank pages retain their title in Markdown and produce a valid PDF',
      () async {
    for (final pdf in [false, true]) {
      final bytes = await renderCollectionDocument(
        Document.blank(),
        title: '空笔记',
        pdf: pdf,
        temp: temp,
        path: '资料/空笔记.${pdf ? 'pdf' : 'md'}',
        targets: const {},
        warn: fail,
      );
      if (pdf) {
        expect(ascii.decode(bytes.take(5).toList()), '%PDF-');
        expect(latin1.decode(bytes).trimRight(), endsWith('%%EOF'));
      } else {
        expect(utf8.decode(bytes), contains('空笔记'));
      }
    }
  });
}
