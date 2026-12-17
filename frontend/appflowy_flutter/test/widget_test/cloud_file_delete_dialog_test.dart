import 'package:appflowy/plugins/file_library/presentation/cloud_file_delete_dialog.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../features/agent/artifact_test_helpers.dart';

void main() {
  setUpAll(loadLibraryFonts);

  for (final dark in [true, false]) {
    testWidgets('cloud file deletion confirmation (dark: $dark)',
        (tester) async {
      tester.view.physicalSize =
          dark ? const Size(680, 470) : const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      const font = 'AgentTestFont';
      final boundary = GlobalKey();
      final brightness = dark ? Brightness.dark : Brightness.light;
      final theme = dark
          ? AppFlowyDefaultTheme().dark(fontFamily: font)
          : AppFlowyDefaultTheme().light(fontFamily: font);
      final fileName = dark ? '通天之路1.4.2.zip' : '团队共享的季度报告和项目归档材料（最终版）.zip';
      bool? result;
      var isAvatar = false;
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(brightness: brightness, fontFamily: font),
            home: AppFlowyTheme(
              data: theme,
              child: Builder(
                builder: (context) => Scaffold(
                  backgroundColor: theme.surfaceColorScheme.primary,
                  body: Center(
                    child: TextButton(
                      onPressed: () async {
                        result = await showCloudFileDeleteDialog(
                          context,
                          fileName: isAvatar ? 'avatar.jpg' : fileName,
                          location: isAvatar ? '个人头像' : '新的地球 / 文件',
                          size: 78014054,
                          isAvatar: isAvatar,
                        );
                      },
                      child: const Text('删除文件'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final open = find.text('删除文件');
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(find.text(fileName), findsOneWidget);
      expect(find.text('新的地球 / 文件 · 74.4 MB'), findsOneWidget);
      expect(find.textContaining('所有引用此文件'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await captureLibrary(tester, boundary, dark ? 'dark' : 'light');

      if (dark) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      } else {
        await tester.tap(find.text('取消'));
      }
      await tester.pumpAndSettle();
      expect(result, false);

      isAvatar = !dark;
      await tester.tap(open);
      await tester.pumpAndSettle();
      if (isAvatar) {
        expect(find.textContaining('将移除当前头像'), findsOneWidget);
      }
      await tester.tap(find.text('永久删除'));
      await tester.pumpAndSettle();
      expect(result, true);
      expect(find.byType(AlertDialog), findsNothing);
    });
  }
}
