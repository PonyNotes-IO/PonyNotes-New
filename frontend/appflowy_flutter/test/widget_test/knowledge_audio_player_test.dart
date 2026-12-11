import 'dart:io';
import 'dart:ui' as ui;

import 'package:appflowy/plugins/knowledge_base/knowledge_audio_player.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_document_detail.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

class _TestPlatform extends PlatformPlayer {
  _TestPlatform() : super(configuration: const PlayerConfiguration());

  late File file;
  bool disposed = false;

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    file = File((playable as Media).uri);
    expect(file.readAsBytesSync(), [1, 2, 3]);
    state = state.copyWith(duration: const Duration(seconds: 30));
    durationController.add(state.duration);
    if (play) await playOrPause();
  }

  @override
  Future<void> playOrPause() async {
    state = state.copyWith(playing: !state.playing);
    playingController.add(state.playing);
  }

  @override
  Future<void> seek(Duration position) async {
    state = state.copyWith(position: position);
    positionController.add(state.position);
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await super.dispose();
  }
}

void main() {
  Widget wrap(Widget child) => AppFlowyTheme(
        data: AppFlowyDefaultTheme().light(),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: const String.fromEnvironment('KB_AUDIO_FONT').isEmpty
              ? null
              : ThemeData(fontFamily: 'Roboto'),
          home: Scaffold(body: child),
        ),
      );

  testWidgets('progress and access are independent of speech transcription',
      (tester) async {
    const screenshot = String.fromEnvironment('KB_AUDIO_SCREENSHOT');
    const fonts = String.fromEnvironment('KB_AUDIO_FONT');
    if (fonts.isNotEmpty && screenshot.isNotEmpty) {
      await tester.runAsync(() async {
        for (final (family, name) in [
          ('Roboto', 'roboto-regular.ttf'),
          ('MaterialIcons', 'materialicons-regular.otf'),
        ]) {
          final loader = FontLoader(family)
            ..addFont(
              File('$fonts/$name').readAsBytes().then(ByteData.sublistView),
            );
          await loader.load();
        }
      });
    }
    final boundary = GlobalKey();
    var downloads = 0;
    Widget detail({
      required bool canDownload,
      required String status,
      String file = 'memo.flac',
    }) =>
        RepaintBoundary(
          key: boundary,
          child: wrap(
            KnowledgeBaseDocumentDetail(
              key: ValueKey(file),
              entry: {'title': file, 'type': 'file'},
              preview: Future.value({
                'status': status,
                'can_download': canDownload,
                'has_chunks': status == 'completed',
              }),
              showProperties: true,
              onAddTag: null,
              onDownload: null,
              downloading: false,
              onRefresh: () {},
              generatingSummary: false,
              onGenerateSummary: null,
              loadChunks: (_) async => {
                'chunks': [
                  {'content': '[No speech detected in audio file]'},
                ],
              },
              loadImage: (_, __) async => Uint8List(0),
              loadAudio: () async {
                downloads++;
                return Uint8List(0);
              },
            ),
          ),
        );

    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(960, 780);
    await tester.pumpWidget(detail(canDownload: true, status: 'processing'));
    await tester.pumpAndSettle();
    expect(find.text('Original audio'), findsOneWidget);
    expect(find.byTooltip('Play'), findsOneWidget);
    expect(downloads, 0);

    await tester.pumpWidget(detail(canDownload: true, status: 'completed'));
    await tester.pumpAndSettle();
    expect(find.text('No speech detected.'), findsOneWidget);
    expect(find.text('Transcript'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Document content')).dy,
        lessThan(tester.getTopLeft(find.byTooltip('Play')).dy));
    expect(tester.getTopLeft(find.byTooltip('Play')).dy,
        lessThan(tester.getTopLeft(find.text('Transcript')).dy));
    if (screenshot.isNotEmpty) {
      await tester.runAsync(() async {
        final image = await (boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary)
            .toImage();
        final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        await File(screenshot).writeAsBytes(png.buffer.asUint8List());
        image.dispose();
      });
    }

    tester.view.physicalSize = const Size(355, 620);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Play'));
    expect(find.byTooltip('Play'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(detail(canDownload: false, status: 'completed'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Play'), findsNothing);
    await tester.pumpWidget(
        detail(canDownload: true, status: 'completed', file: 'spec.pdf'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Play'), findsNothing);
  });

  testWidgets('lazy audio load, retry, pause, seek and cleanup',
      (tester) async {
    final platform = _TestPlatform();
    var requests = 0;
    await tester.pumpWidget(
      wrap(
        KnowledgeAudioPlayer(
          extension: 'mp3',
          load: () async {
            if (++requests == 1) throw StateError('offline');
            return Uint8List.fromList([1, 2, 3]);
          },
          createPlayer: () => Player(platformPlayer: platform),
        ),
      ),
    );
    expect(requests, 0);
    await tester.tap(find.byTooltip('Play'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Retry playback'), findsOneWidget);
    final retry = tester.widget<IconButton>(find.byType(IconButton));
    await tester.runAsync(() async {
      retry.onPressed!();
      await platform.playingController.stream
          .firstWhere((playing) => playing)
          .timeout(const Duration(seconds: 5));
    });
    await tester.pumpAndSettle();
    expect(find.byTooltip('Pause'), findsOneWidget);
    expect(find.text('0:00 / 0:30'), findsOneWidget);
    final slider = tester.widget<Slider>(find.byType(Slider));
    slider.onChanged!(12000);
    slider.onChangeEnd!(12000);
    await tester.pumpAndSettle();
    expect(find.text('0:12 / 0:30'), findsOneWidget);
    await tester.tap(find.byTooltip('Pause'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Play'), findsOneWidget);
    expect(requests, 2);
    await tester.runAsync(() async {
      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 100 && platform.file.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(platform.disposed, true);
    expect(platform.file.existsSync(), false);
  });
}
