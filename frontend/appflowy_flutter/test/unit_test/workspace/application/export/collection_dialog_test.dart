import 'package:appflowy/workspace/presentation/widgets/collection_export.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('only private spaces and folders offer both ZIP formats',
      (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        builder: (context, child) => AppFlowyTheme(
          data: Theme.of(context).brightness == Brightness.dark
              ? AppFlowyDefaultTheme().dark()
              : AppFlowyDefaultTheme().light(),
          child: child!,
        ),
        darkTheme: ThemeData.dark(),
        home: const Scaffold(),
      ),
    );
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    tester.view.devicePixelRatio = 1;
    for (final permission in [0, 2]) {
      await showCollectionExport(
        navigator.currentContext!,
        ViewPB(
          name: '协作',
          extra: '{"is_space":true,"space_permission":$permission}',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
    }
    for (final mobile in [true, false]) {
      tester.platformDispatcher.platformBrightnessTestValue =
          mobile ? Brightness.light : Brightness.dark;
      tester.view.physicalSize =
          mobile ? const Size(320, 568) : const Size(1100, 720);
      await tester.pumpAndSettle();
      final result = showCollectionExport(
        navigator.currentContext!,
        mobile
            ? ViewPB(layout: ViewLayoutPB.Folder, name: '文件夹' * 25)
            : ViewPB(
                name: '我的AI会话',
                extra: '{"is_space":true,"space_permission":1}',
              ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Markdown'), findsOneWidget);
      expect(find.text('PDF'), findsOneWidget);
      expect(find.textContaining('ZIP'), findsOneWidget);
      await tester.tap(find.byTooltip('取消'));
      await tester.pumpAndSettle();
      await result;
      expect(find.byType(Dialog), findsNothing);
    }
  });
}
