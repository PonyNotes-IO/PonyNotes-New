import 'dart:convert';
import 'dart:io';

import 'package:appflowy/plugins/import_page/obsidian_import_service.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/protobuf.dart';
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

    await note('首页.md', '# 你好');
    await note('Projects/Plan.md', '# 项目计划');
    await note('Projects/2026/Plan.MD', '# 年度计划');
    await note('Archive/Plan.markdown', '# 归档计划');
    await note('Empty.md', '');
    await note('.obsidian/settings.md', 'ignore');
    await note('.trash/deleted.md', 'ignore');
    await note('attachments/manual.pdf', 'ignore');
    final pages = <String, ({ViewPB view, String? content})>{};
    final progress = <ObsidianImportProgress>[];
    var created = 0;
    Future<ViewPB> readPage(String id) async => ViewPB(
          id: id,
          childViews: pages.values
              .map((page) => page.view)
              .where((view) => view.parentViewId == id),
        );
    Future<String> createPage(
      String parent,
      String name,
      String? content,
      String sourceId,
    ) async {
      expect(parent == 'external-space' || pages.containsKey(parent), isTrue);
      final id = 'page-${++created}';
      pages[id] = (
        view: ViewPB(
          id: id,
          parentViewId: parent,
          name: name,
          extra: jsonEncode({'obsidian_id': sourceId}),
        ),
        content: content,
      );
      return id;
    }

    Future<ObsidianImportSummary> run() => importObsidianVault(
          vault,
          parentViewId: 'external-space',
          createPage: createPage,
          readPage: readPage,
          onProgress: progress.add,
        );

    final count = await run();
    String id(String name) =>
        pages.entries.singleWhere((entry) => entry.value.view.name == name).key;
    final root = id(p.basename(vault.path));
    expect(count, (imported: 5, skipped: 0, failed: 0, error: null));
    expect(pages[root]!.view.parentViewId, 'external-space');
    expect(pages[id('Projects')]!.view.parentViewId, root);
    expect(pages[id('2026')]!.view.parentViewId, id('Projects'));
    expect(pages[id('Archive')]!.view.parentViewId, root);
    expect(pages[id('首页')]!.content, '# 你好');
    expect(pages[id('Empty')]!.content, '');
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
    expect(pages.values.any((page) => page.content == 'ignore'), isFalse);
    expect(progress.first.totalNotes, 5);
    expect(progress.map((entry) => entry.processedNotes), [0, 1, 2, 3, 4, 5]);
    expect(progress.last.lastNote, p.join('Projects', '2026', 'Plan.MD'));

    final firstCreated = created;
    progress.clear();
    expect(await run(), (imported: 0, skipped: 5, failed: 0, error: null));
    expect(created, firstCreated);
    expect(progress.map((entry) => entry.processedNotes), [0, 1, 2, 3, 4, 5]);

    // Deleted views disappear from the visible child list; retry only that note.
    final deleted = pages.entries
        .singleWhere((entry) => entry.value.view.parentViewId == id('2026'))
        .key;
    pages.remove(deleted);
    expect(await run(), (imported: 1, skipped: 4, failed: 0, error: null));
    expect(created, firstCreated + 1);
    expect(pages.values.any((page) => page.content == '# 年度计划'), isTrue);

    // A failed parent must never cause its children to be flattened at the root.
    final attempted = <String>[];
    final partial = await importObsidianVault(
      vault,
      parentViewId: 'external-space',
      readPage: (parent) async => ViewPB(id: parent),
      createPage: (parent, name, content, sourceId) async {
        attempted.add(name);
        if (name == 'Projects') throw StateError('disk full');
        return name;
      },
    );
    expect(partial.failed, 4);
    expect(partial.skipped, 0);
    expect(partial.imported, 1);
    expect(partial.error, allOf(contains('Projects'), contains('disk full')));
    expect(attempted, isNot(contains('2026')));
    expect(await File(p.join(vault.path, '首页.md')).readAsString(), '# 你好');

    final empty = await vault.createTemp('empty-');
    await expectLater(
      importObsidianVault(
        empty,
        parentViewId: 'external-space',
        createPage: (_, __, ___, ____) =>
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
}
