import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List office(Map<String, String> parts) {
  final archive = Archive();
  for (final entry in parts.entries) {
    final bytes = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

/// File IO completes outside the widget test's virtual clock.
Future<void> settleArtifactFiles(WidgetTester tester) async {
  for (var i = 0; i < 16; i++) {
    await tester.pump();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
  }
  await tester.pump();
  expect(find.byType(CircularProgressIndicator), findsNothing);
  await tester.pumpAndSettle();
}

class LibraryPicker extends FilePicker {
  LibraryPicker(this.destination, {this.error});
  final File? destination;
  final Object? error;
  String? suggestedName;

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    suggestedName = fileName;
    if (error != null) throw error!;
    return destination?.path;
  }
}

Future<void> loadLibraryFonts() async {
  await (FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
      .load();
  await (FontLoader('RobotoMono')
        ..addFont(
          File('assets/google_fonts/Roboto_Mono/RobotoMono-Regular.ttf')
              .readAsBytes()
              .then(ByteData.sublistView),
        ))
      .load();
  final font = File('C:/Windows/Fonts/msyh.ttc');
  if (await font.exists()) {
    await (FontLoader('AgentTestFont')
          ..addFont(font.readAsBytes().then(ByteData.sublistView)))
        .load();
  }
}

Future<void> captureLibrary(
  WidgetTester tester,
  GlobalKey boundary,
  String name,
) async {
  final output = Platform.environment['PONYNOTES_AGENT_SCREENSHOTS'];
  if (output == null) return;
  await tester.runAsync(() async {
    final image = await (boundary.currentContext!.findRenderObject()!
            as RenderRepaintBoundary)
        .toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory(output).create(recursive: true);
    await File('$output/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}
