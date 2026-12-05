import 'dart:async';
import 'dart:convert';

import 'package:appflowy/plugins/document/application/document_collab_adapter.dart';
import 'package:appflowy/plugins/document/application/document_data_pb_extension.dart';
import 'package:appflowy/plugins/document/application/document_service.dart';
import 'package:appflowy_backend/protobuf/flowy-document/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:appflowy_result/appflowy_result.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _DocumentService extends Mock implements DocumentService {}

const _syncWindow = Duration(milliseconds: 250);
const _text = '双端格式同步';

DocumentDataPB _snapshot(Delta delta) => DocumentDataPB(
      pageId: 'page',
      blocks: {
        'page': BlockPB(
          id: 'page',
          ty: 'page',
          data: '{}',
          childrenId: 'children',
        ),
        'paragraph': BlockPB(
          id: 'paragraph',
          ty: 'paragraph',
          data: '{}',
          parentId: 'page',
          externalId: 'external-text',
          externalType: 'text',
        ),
      },
      meta: MetaPB(
        childrenMap: {
          'children': ChildrenPB(children: ['paragraph']),
        },
        textMap: {'external-text': jsonEncode(delta.toJson())},
      ),
    );

DocumentDataPB _textSnapshot(String text) => _snapshot(Delta()..insert(text));

void main() {
  final underline = AppFlowyRichTextKeys.underline;
  final plain = Delta()..insert(_text);
  final underlined = Delta()..insert(_text, attributes: {underline: true});
  final remote = DocEventPB(isRemote: true);

  late EditorState editor;
  late DocumentCollabAdapter adapter;
  late _DocumentService service;
  late DocumentDataPB snapshot;

  setUp(() {
    snapshot = _snapshot(plain);
    editor = EditorState(document: snapshot.toDocument()!);
    service = _DocumentService();
    when(() => service.getDocument(documentId: 'page'))
        .thenAnswer((_) async => FlowyResult.success(snapshot));
    when(
      () => service.applyAction(
        documentId: 'page',
        actions: any(named: 'actions'),
      ),
    ).thenAnswer((_) async => FlowyResult.success(null));
    adapter = DocumentCollabAdapter(editor, 'page', documentService: service);
  });

  tearDown(() {
    adapter.dispose();
    editor.dispose();
  });

  List<Object?>? currentDelta() => editor.getNodeAtPath([0])?.delta?.toJson();
  Node paragraph() => editor.getNodeAtPath([0])!;
  String visibleText() => paragraph().delta!.toPlainText();

  void connectLocalWrites(List<Future<void>> writes) {
    final subscription = editor.transactionStream.listen((value) {
      if (value.$1 == TransactionTime.before && !value.$3.inMemoryUpdate) {
        writes.add(adapter.applyLocal(value.$2));
      }
    });
    addTearDown(subscription.cancel);
  }

  Future<void> insertText(int offset, String text) => editor.apply(
        editor.transaction..insertText(paragraph(), offset, text),
        skipHistoryDebounce: true,
      );

  testWidgets('applies the latest format-only update in a sync burst', (
    tester,
  ) async {
    adapter.scheduleSync(remote);
    await tester.pump();
    expect(currentDelta(), plain.toJson());
    verify(() => service.getDocument(documentId: 'page')).called(1);

    snapshot = _snapshot(underlined);
    adapter.scheduleSync(remote);
    adapter.scheduleSync(remote);
    await tester.pump(_syncWindow);

    expect(currentDelta(), underlined.toJson());
    verify(() => service.getDocument(documentId: 'page')).called(1);

    // Removing underline is also a format-only update.
    snapshot = _snapshot(plain);
    adapter.scheduleSync(remote);
    await tester.pump(_syncWindow);
    expect(currentDelta(), plain.toJson());
    await tester.pump(_syncWindow);
  });

  testWidgets('local notifications do not delay incoming formatting', (
    tester,
  ) async {
    adapter.scheduleSync(DocEventPB(isRemote: false));
    snapshot = _snapshot(underlined);
    adapter.scheduleSync(remote);
    await tester.pump();

    expect(currentDelta(), underlined.toJson());
    verify(() => service.getDocument(documentId: 'page')).called(1);
    await tester.pump(_syncWindow);
  });

  testWidgets('disposing the adapter cancels the pending refresh', (
    tester,
  ) async {
    adapter.scheduleSync(remote);
    await tester.pump();
    verify(() => service.getDocument(documentId: 'page')).called(1);

    snapshot = _snapshot(underlined);
    adapter.scheduleSync(remote);
    adapter.dispose();
    await tester.pump(_syncWindow);

    expect(currentDelta(), plain.toJson());
    verifyNever(() => service.getDocument(documentId: 'page'));
  });

  testWidgets('split-pane refresh waits for local writes and preserves offsets',
      (tester) async {
    final writes = <Future<void>>[];
    final firstWrite = Completer<void>();
    final applied = <String>[];
    var stored = '$_text乙';
    connectLocalWrites(writes);
    when(() => service.getDocument(documentId: 'page'))
        .thenAnswer((_) async => FlowyResult.success(_textSnapshot(stored)));
    when(
      () => service.updateExternalText(
        documentId: 'page',
        textId: 'external-text',
        delta: any(named: 'delta'),
      ),
    ).thenAnswer((call) async {
      final delta = call.namedArguments[#delta] as String;
      applied.add(delta);
      if (applied.length == 1) {
        await firstWrite.future;
      }
      stored = (Delta()..insert(stored))
          .compose(Delta.fromJson(jsonDecode(delta)))
          .toPlainText();
      return FlowyResult.success(null);
    });

    await insertText(0, '甲');
    await insertText(1, '丙');
    adapter.scheduleSync(DocEventPB(isRemote: false), includeLocal: true);
    await tester.pump(_syncWindow);
    expect(applied, ['[{"insert":"甲"}]']);
    expect(visibleText(), '甲丙$_text');
    verifyNever(() => service.getDocument(documentId: 'page'));

    firstWrite.complete();
    await writes.last;
    await tester.pump();
    expect(applied, ['[{"insert":"甲"}]', '[{"retain":1},{"insert":"丙"}]']);
    expect(visibleText(), '甲丙$_text乙');
    expect(stored, visibleText());

    await editor.apply(
      editor.transaction..deleteText(paragraph(), 2, 1),
      skipHistoryDebounce: true,
    );
    await writes.last;
    expect(applied.last, '[{"retain":2},{"delete":1}]');
    expect(stored, '甲丙端格式同步乙');
    expect(visibleText(), stored);
  });

  testWidgets('a local write during a read invalidates the snapshot',
      (tester) async {
    final reads = List.generate(
      2,
      (_) => Completer<FlowyResult<DocumentDataPB, FlowyError>>(),
    );
    var nextRead = 0;
    final writes = <Future<void>>[];
    connectLocalWrites(writes);
    when(() => service.getDocument(documentId: 'page'))
        .thenAnswer((_) => reads[nextRead++].future);
    when(
      () => service.updateExternalText(
        documentId: 'page',
        textId: 'external-text',
        delta: any(named: 'delta'),
      ),
    ).thenAnswer((_) async => FlowyResult.success(null));

    final refresh = adapter.syncV3();
    await tester.pump();
    await insertText(0, '本地');
    await writes.single;

    reads.first.complete(FlowyResult.success(_textSnapshot('$_text远端')));
    await tester.pump();
    expect(nextRead, 2);
    expect(visibleText(), '本地$_text');

    reads.last.complete(FlowyResult.success(_textSnapshot('本地$_text远端')));
    await refresh;
    expect(visibleText(), '本地$_text远端');
  });

  testWidgets('remote reads are serialized and skip superseded snapshots',
      (tester) async {
    final reads = List.generate(
      2,
      (_) => Completer<FlowyResult<DocumentDataPB, FlowyError>>(),
    );
    var nextRead = 0;
    when(() => service.getDocument(documentId: 'page'))
        .thenAnswer((_) => reads[nextRead++].future);

    adapter.scheduleSync(remote);
    await tester.pump();
    adapter.scheduleSync(remote);
    adapter.scheduleSync(remote);
    await tester.pump(_syncWindow);
    expect(nextRead, 1);

    reads.first.complete(FlowyResult.success(_textSnapshot('$_text旧')));
    await tester.pump();
    expect(nextRead, 2);
    expect(visibleText(), _text);

    reads.last.complete(FlowyResult.success(_textSnapshot('$_text新')));
    await tester.pump();
    expect(visibleText(), '$_text新');
  });

  testWidgets('a failed write keeps unsaved text and stops dependent writes',
      (tester) async {
    final error = FlowyError(msg: 'text write failed');
    final result = Completer<FlowyResult<void, FlowyError>>();
    final writes = <Future<void>>[];
    connectLocalWrites(writes);
    when(
      () => service.updateExternalText(
        documentId: 'page',
        textId: 'external-text',
        delta: any(named: 'delta'),
      ),
    ).thenAnswer((_) => result.future);

    await insertText(0, '本');
    await insertText(1, '地');
    final failedWrites = Future.wait([
      for (final write in writes) expectLater(write, throwsA(same(error))),
    ]);
    final refresh = adapter.syncV3();
    result.complete(FlowyResult.failure(error));
    await failedWrites;
    await refresh;

    expect(visibleText(), '本地$_text');
    verify(
      () => service.updateExternalText(
        documentId: 'page',
        textId: 'external-text',
        delta: any(named: 'delta'),
      ),
    ).called(1);
    verifyNever(
      () => service.applyAction(
        documentId: 'page',
        actions: any(named: 'actions'),
      ),
    );
    verifyNever(() => service.getDocument(documentId: 'page'));
  });

  testWidgets('a conversion failure invalidates the write queue and refresh',
      (tester) async {
    final firstWrite = Completer<FlowyResult<void, FlowyError>>();
    final writes = <Future<void>>[];
    connectLocalWrites(writes);
    when(
      () => service.updateExternalText(
        documentId: 'page',
        textId: 'external-text',
        delta: any(named: 'delta'),
      ),
    ).thenAnswer((_) => firstWrite.future);

    await insertText(0, '甲');
    final unsupported = editor.transaction
      ..operations = [
        UpdateTextOperation(
          [0],
          Delta()..insert('乙'),
          Delta()..delete(1),
        ),
      ];
    await editor.apply(unsupported, skipHistoryDebounce: true);
    await insertText(0, '丙');

    final failedWrites = Future.wait([
      for (final write in writes.skip(1))
        expectLater(write, throwsA(isA<UnimplementedError>())),
    ]);
    final pendingFailure = expectLater(
      adapter.pendingLocalWrites,
      throwsA(isA<UnimplementedError>()),
    );
    final refresh = adapter.syncV3();
    await tester.pump();
    verifyNever(() => service.getDocument(documentId: 'page'));
    firstWrite.complete(FlowyResult.success(null));
    await writes.first;
    await failedWrites;
    await pendingFailure;
    await refresh;

    expect(visibleText(), '丙乙甲$_text');
    verify(
      () => service.updateExternalText(
        documentId: 'page',
        textId: 'external-text',
        delta: any(named: 'delta'),
      ),
    ).called(1);
    verifyNever(() => service.getDocument(documentId: 'page'));
  });

  testWidgets('disposing lets queued writes finish and ignores an active read',
      (tester) async {
    final read = Completer<FlowyResult<DocumentDataPB, FlowyError>>();
    final write = Completer<FlowyResult<void, FlowyError>>();
    final writes = <Future<void>>[];
    connectLocalWrites(writes);
    when(() => service.getDocument(documentId: 'page'))
        .thenAnswer((_) => read.future);
    when(
      () => service.updateExternalText(
        documentId: 'page',
        textId: 'external-text',
        delta: any(named: 'delta'),
      ),
    ).thenAnswer((_) => write.future);

    final refresh = adapter.syncV3();
    await tester.pump();
    await insertText(0, '甲');
    await insertText(1, '乙');
    adapter.dispose();
    read.complete(FlowyResult.success(_textSnapshot('远端')));
    await refresh;
    expect(visibleText(), '甲乙$_text');
    write.complete(FlowyResult.success(null));
    await adapter.pendingLocalWrites;
    verify(
      () => service.updateExternalText(
        documentId: 'page',
        textId: 'external-text',
        delta: any(named: 'delta'),
      ),
    ).called(2);
    verify(() => service.getDocument(documentId: 'page')).called(1);
  });
}
