import 'dart:convert';
import 'dart:io';

import 'package:appflowy/plugins/document/application/document_data_pb_extension.dart';
import 'package:appflowy/plugins/import_page/obsidian_import_service.dart';
import 'package:appflowy_backend/protobuf/flowy-document/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/protobuf.dart';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('vault import preserves parents, duplicate titles and partial failures',
      () async {
    final vault = await Directory('.dart_tool').createTemp('obsidian-import-');
    expect(p.isWithin(Directory.current.path, vault.absolute.path), isTrue);
    addTearDown(() => vault.delete(recursive: true));
    Future<void> note(String path, String text) async {
      final file = File(p.join(vault.path, path));
      await file.parent.create(recursive: true);
      await file.writeAsString(text);
    }

    const home =
        '# 你好\n\n前缀![[资料包.zip]]![[图 片.JPG|320x180]]**后缀** [[Projects/Plan]]\n\n'
        '![图](attachments/%E5%9B%BE%20%E7%89%87.JPG)\n\n'
        '[手册](attachments/manual.pdf)\n\n'
        '[远程](https://example.com/archive.zip)\n\n'
        '`![[资料包.zip]]` 和 ![[同名.pdf]]\n\n'
        '```markdown\n![[图 片.JPG]]\n```';
    await note('首页.md', home);
    await note(
      'Projects/Plan.md',
      '# 项目计划\n\n[附件](../attachments/no-extension)',
    );
    await note('Projects/2026/Plan.MD', '# 年度计划');
    await note('Archive/Plan.markdown', '# 归档计划');
    await note('Empty.md', '');
    await note('.obsidian/settings.md', 'ignore');
    await note('.trash/deleted.md', 'ignore');
    await note('attachments/manual.pdf', 'manual bytes');
    await note('attachments/资料包.zip', 'archive bytes');
    await note('attachments/图 片.JPG', 'image bytes');
    await note('attachments/no-extension', 'file bytes');
    await note('attachments/A/同名.pdf', 'do not guess A');
    await note('attachments/B/同名.pdf', 'do not guess B');
    final storage = await Directory('.dart_tool').createTemp('obsidian-media-');
    addTearDown(() => storage.delete(recursive: true));
    final pages = <String, ({ViewPB view, DocumentDataPB? content})>{};
    final progress = <ObsidianImportProgress>[];
    var created = 0;
    var copied = 0;
    Future<ViewPB> readPage(String id) async => ViewPB(
          id: id,
          childViews: pages.values
              .map((page) => page.view)
              .where((view) => view.parentViewId == id),
        );
    Future<void> createPage(
      String parent,
      String id,
      String name,
      DocumentDataPB? content,
      String sourceId,
    ) async {
      expect(parent == 'external-space' || pages.containsKey(parent), isTrue);
      created++;
      pages[id] = (
        view: ViewPB(
          id: id,
          parentViewId: parent,
          name: name,
          extra: jsonEncode({'obsidian_id': sourceId}),
        ),
        content: content,
      );
    }

    Future<ObsidianImportSummary> run() => importObsidianVault(
          vault,
          parentViewId: 'external-space',
          createPage: createPage,
          readPage: readPage,
          storeAttachment: (pageId, file) async {
            // The saved file is owned by the new page and does not use a vault path.
            final saved =
                await file.copy(p.join(storage.path, '$pageId-${++copied}'));
            return (url: saved.path, local: true);
          },
          onProgress: progress.add,
        );

    final count = await run();
    String id(String name) =>
        pages.entries.singleWhere((entry) => entry.value.view.name == name).key;
    final root = id(p.basename(vault.path));
    expect(
      count,
      (imported: 5, skipped: 0, failed: 0, attachments: 4, error: null),
    );
    expect(pages[root]!.view.parentViewId, 'external-space');
    expect(pages[id('Projects')]!.view.parentViewId, root);
    expect(pages[id('2026')]!.view.parentViewId, id('Projects'));
    expect(pages[id('Archive')]!.view.parentViewId, root);
    final blocks = pages[id('首页')]!.content!.toDocument()!.root.children;
    expect(blocks.take(7).map((node) => node.type), [
      'heading',
      'paragraph',
      'file',
      'image',
      'paragraph',
      'image',
      'file',
    ]);
    expect(blocks[0].delta!.toPlainText(), '你好');
    expect(blocks[1].delta!.toPlainText(), '前缀');
    expect(blocks[4].delta!.toPlainText(), '后缀 [[Projects/Plan]]');
    expect(blocks[4].delta!.first.attributes?['bold'], true);
    expect(blocks[2].attributes, containsPair('name', '资料包.zip'));
    expect(blocks[2].attributes, containsPair('url_type', 0));
    expect(blocks[3].attributes, containsPair('name', '图 片.JPG'));
    expect(blocks[3].attributes, containsPair('image_type', 0));
    expect(blocks[3].attributes, containsPair('width', 320));
    expect(blocks[3].attributes, containsPair('height', 180));
    expect(blocks[3].attributes['url'], blocks[5].attributes['url']);
    expect(blocks[6].attributes, containsPair('name', 'manual.pdf'));
    for (final (index, bytes) in [
      (2, 'archive bytes'),
      (3, 'image bytes'),
      (6, 'manual bytes'),
    ]) {
      final file = File(blocks[index].attributes['url'] as String);
      expect(p.isWithin(storage.absolute.path, file.absolute.path), isTrue);
      expect(await file.readAsString(), bytes);
    }
    expect(
      blocks[7].delta!.first.attributes?['href'],
      'https://example.com/archive.zip',
    );
    expect(blocks[8].delta!.toPlainText(), '![[资料包.zip]] 和 ![[同名.pdf]]');
    expect(blocks[9].delta!.toPlainText(), '![[图 片.JPG]]');
    expect(pages[id('Empty')]!.content, isNull);
    final plans =
        pages.values.where((page) => page.view.name == 'Plan').toList();
    expect(
      plans.map((page) => page.view.parentViewId).toSet(),
      {id('Projects'), id('2026'), id('Archive')},
    );
    expect(
      pages.values.any((page) => page.view.name == 'attachments'),
      isFalse,
    );
    expect(
      pages.values.map((page) => page.view.name),
      isNot(anyElement(anyOf('settings', 'deleted'))),
    );
    final project =
        plans.singleWhere((page) => page.view.parentViewId == id('Projects'));
    final projectFile = project.content!.toDocument()!.root.children.last;
    expect(projectFile.type, 'file');
    expect(projectFile.attributes, containsPair('name', 'no-extension'));
    expect(progress.first.totalNotes, 5);
    expect(progress.map((entry) => entry.processedNotes), [0, 1, 2, 3, 4, 5]);
    expect(progress.last.lastNote, p.join('Projects', '2026', 'Plan.MD'));

    final firstCreated = created;
    progress.clear();
    expect(
      await run(),
      (imported: 0, skipped: 5, failed: 0, attachments: 0, error: null),
    );
    expect(created, firstCreated);
    expect(progress.map((entry) => entry.processedNotes), [0, 1, 2, 3, 4, 5]);

    // Deleted views disappear from the visible child list; retry only that note.
    final deleted = pages.entries
        .singleWhere((entry) => entry.value.view.parentViewId == id('2026'))
        .key;
    pages.remove(deleted);
    expect(
      await run(),
      (imported: 1, skipped: 4, failed: 0, attachments: 0, error: null),
    );
    expect(created, firstCreated + 1);
    final annual = pages.values
        .singleWhere((page) => page.view.parentViewId == id('2026'));
    expect(
      annual.content!.toDocument()!.root.children.single.delta!.toPlainText(),
      '年度计划',
    );

    // A failed parent must never cause its children to be flattened at the root.
    final attempted = <String>[];
    final partial = await importObsidianVault(
      vault,
      parentViewId: 'external-space',
      readPage: (parent) async => ViewPB(id: parent),
      createPage: (parent, id, name, content, sourceId) async {
        attempted.add(name);
        if (name == 'Projects') throw StateError('disk full');
      },
    );
    expect(partial.failed, 4);
    expect(partial.skipped, 0);
    expect(partial.imported, 1);
    expect(partial.error, allOf(contains('Projects'), contains('disk full')));
    expect(attempted, isNot(contains('2026')));
    expect(await File(p.join(vault.path, '首页.md')).readAsString(), home);

    final empty = await vault.createTemp('empty-');
    await expectLater(
      importObsidianVault(
        empty,
        parentViewId: 'external-space',
        createPage: (_, __, ___, ____, _____) =>
            throw StateError('must not create pages'),
      ),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'empty vault report',
          contains('没有 Markdown'),
        ),
      ),
    );
  });

  test('a failed cloud attachment does not create a note that retry skips',
      () async {
    final sandbox = await Directory('.dart_tool').createTemp('obsidian-cloud-');
    addTearDown(() => sandbox.delete(recursive: true));
    final vault = await Directory(p.join(sandbox.path, 'vault')).create();
    await File(p.join(sandbox.path, 'outside.zip'))
        .writeAsString('outside bytes');
    await File(p.join(vault.path, 'Archive.zip'))
        .writeAsString('archive bytes');
    await File(p.join(vault.path, 'Photo.png')).writeAsString('image bytes');
    await File(p.join(vault.path, 'Note.md')).writeAsString(
      '![[Archive.zip]]![[Photo.png]]Text\n\n'
      '[Outside](../outside.zip)\n\n'
      r'\![[Archive.zip]]',
    );
    final views = <ViewPB>[];
    DocumentDataPB? document;
    final files = <String>[];
    Future<ObsidianImportSummary> run({required bool fail}) =>
        importObsidianVault(
          vault,
          parentViewId: 'external-space',
          readPage: (id) async => ViewPB(
            id: id,
            childViews: views.where((view) => view.parentViewId == id),
          ),
          createPage: (parent, id, name, content, sourceId) async {
            views.add(
              ViewPB(
                id: id,
                parentViewId: parent,
                name: name,
                extra: jsonEncode({'obsidian_id': sourceId}),
              ),
            );
            if (name == 'Note') document = content;
          },
          storeAttachment: (id, file) async {
            final name = p.basename(file.path);
            if (fail && name == 'Photo.png') throw StateError('quota exceeded');
            files.add(name);
            return (
              url:
                  'https://cloud.example/api/file_storage/workspace/v1/blob/$id/$name',
              local: false
            );
          },
        );

    final failed = await run(fail: true);
    expect(failed.error, contains('quota exceeded'));
    expect(failed.failed, 1);
    expect(failed.imported, 0);
    expect(failed.attachments, 0);
    expect(views.map((view) => view.name), ['vault']);
    expect(document, isNull);

    files.clear();
    final retried = await run(fail: false);
    expect(
      retried,
      (imported: 1, skipped: 0, failed: 0, attachments: 2, error: null),
    );
    expect(files, ['Archive.zip', 'Photo.png']);
    final page = views.singleWhere((view) => view.name == 'Note');
    final blocks = document!.toDocument()!.root.children;
    expect(
      blocks.map((block) => block.type),
      ['file', 'image', 'paragraph', 'paragraph', 'paragraph'],
    );
    expect(blocks[0].attributes, containsPair('url_type', 2));
    expect(blocks[0].attributes['url'], endsWith('/${page.id}/Archive.zip'));
    expect(blocks[1].attributes, containsPair('image_type', 1));
    expect(blocks[1].attributes['url'], endsWith('/${page.id}/Photo.png'));
    expect(blocks[2].delta!.toPlainText(), 'Text');
    expect(blocks[3].delta!.first.attributes?['href'], '../outside.zip');
    expect(blocks[4].delta!.toPlainText(), '![[Archive.zip]]');
  });
}
