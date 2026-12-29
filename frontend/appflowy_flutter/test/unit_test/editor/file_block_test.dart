import 'package:appflowy/plugins/document/presentation/editor_plugins/plugins.dart';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('FileBlock:', () {
    test('video presentation survives file upload and document reload',
        () async {
      final editor = EditorState.blank();
      addTearDown(editor.dispose);
      editor.selection = Selection.single(path: [0], startOffset: 0);
      await editor.insertEmptyFileBlock(GlobalKey(), asVideo: true);
      final node = editor.getNodeAtPath([0])!;
      await editor.apply(
        editor.transaction
          ..updateNode(node, {
            FileBlockKeys.url: 'https://example.org/movie.mp4',
            FileBlockKeys.urlType: FileUrlType.network.toIntValue(),
          }),
      );
      final saved =
          Document.fromJson(editor.document.toJson()).root.children.single;
      expect(saved.type, FileBlockKeys.type);
      expect(saved.attributes[FileBlockKeys.display], 'video');
      expect(
        saved.attributes[FileBlockKeys.url],
        'https://example.org/movie.mp4',
      );
    });
    test('insert file block in non-empty paragraph', () async {
      final document = Document.blank()
        ..insert(
          [0],
          [paragraphNode(text: 'Hello World')],
        );
      final editorState = EditorState(document: document);
      editorState.selection = Selection.collapsed(Position(path: [0]));

      // insert file block after the first line
      await editorState.insertEmptyFileBlock(GlobalKey());

      final afterDocument = editorState.document;
      expect(afterDocument.root.children.length, 2);
      expect(afterDocument.root.children[1].type, FileBlockKeys.type);
      expect(afterDocument.root.children[0].type, ParagraphBlockKeys.type);
      expect(
        afterDocument.root.children[0].delta!.toPlainText(),
        'Hello World',
      );
    });

    test('insert file block in empty paragraph', () async {
      final document = Document.blank()
        ..insert(
          [0],
          [paragraphNode(text: '')],
        );
      final editorState = EditorState(document: document);
      editorState.selection = Selection.collapsed(Position(path: [0]));

      await editorState.insertEmptyFileBlock(GlobalKey());

      final afterDocument = editorState.document;
      expect(afterDocument.root.children.length, 1);
      expect(afterDocument.root.children[0].type, FileBlockKeys.type);
    });
  });
}
