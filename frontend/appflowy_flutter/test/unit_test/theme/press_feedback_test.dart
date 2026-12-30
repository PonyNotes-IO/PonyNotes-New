import 'dart:ui' as ui;

import 'package:appflowy/features/ai_internal/presentation/knowledge_model_form_controls.dart';
import 'package:appflowy/workspace/application/settings/appearance/base_appearance.dart';
import 'package:appflowy/workspace/application/settings/appearance/desktop_appearance.dart';
import 'package:appflowy/workspace/application/settings/appearance/mobile_appearance.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flowy_infra/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

Future<int> _centerPixel(WidgetTester tester, GlobalKey key) async {
  final layer =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = layer.toImageSync();
  final offset = (image.height ~/ 2 * image.width + image.width ~/ 2) * 4;
  final bytes = await tester.runAsync(() => image.toByteData());
  image.dispose();
  return bytes!.getUint32(offset);
}

void main() {
  for (final appearance in [DesktopAppearance(), MobileAppearance()]) {
    for (final brightness in Brightness.values) {
      testWidgets('${appearance.runtimeType} $brightness buttons never ripple',
          (tester) async {
        final theme = AppFlowyDefaultTheme();
        final key = GlobalKey();
        await tester.pumpWidget(
          AppFlowyTheme(
            data: brightness == Brightness.dark ? theme.dark() : theme.light(),
            child: MaterialApp(
              theme: appearance.getThemeData(
                AppTheme.fallback,
                brightness,
                defaultFontFamily,
                builtInCodeFontFamily,
              ),
              home: Scaffold(
                body: Column(
                  children: [
                    RepaintBoundary(
                      key: key,
                      child: ModelSelect(
                        filled: true,
                        entries: const [
                          DropdownMenuEntry(value: 'a', label: 'Qwen'),
                          DropdownMenuEntry(value: 'b', label: 'DeepSeek'),
                        ],
                        value: 'a',
                        onChanged: (_) {},
                      ),
                    ),
                    TextButton(onPressed: () {}, child: const Text('Text')),
                    ElevatedButton(
                      onPressed: () {},
                      child: const Text('Elevated'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        for (final type in [OutlinedButton, TextButton, ElevatedButton]) {
          final ink = tester.widget<InkWell>(
            find.descendant(
              of: find.byType(type),
              matching: find.byType(InkWell),
            ),
          );
          expect(ink.splashFactory, NoSplash.splashFactory, reason: '$type');
        }
        final mouse =
            await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        final idle = await _centerPixel(tester, key);
        final center = tester.getCenter(find.byType(ModelSelect));
        await mouse.addPointer();
        await mouse.moveTo(center);
        await tester.pumpAndSettle();
        final hover = await _centerPixel(tester, key);
        await mouse.down(center);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(await _centerPixel(tester, key), hover);
        await mouse.up();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));
        final fading = await _centerPixel(tester, key);
        expect(fading, isNot(hover));
        expect(fading, isNot(idle));
        await tester.pumpAndSettle();
        expect(await _centerPixel(tester, key), idle);
        final option = find.text('DeepSeek');
        await mouse.moveTo(tester.getCenter(option));
        await tester.pumpAndSettle();
        expect(await _centerPixel(tester, key), idle);
        await tester.tap(option);
        await tester.pumpAndSettle();
        expect(option, findsNothing);
        expect(await _centerPixel(tester, key), idle);
      });

      testWidgets('${appearance.runtimeType} $brightness keeps hover on press',
          (tester) async {
        final key = GlobalKey();
        var tapped = false;
        await tester.pumpWidget(
          MaterialApp(
            theme: appearance.getThemeData(
              AppTheme.fallback,
              brightness,
              defaultFontFamily,
              builtInCodeFontFamily,
            ),
            home: Center(
              child: RepaintBoundary(
                key: key,
                child: SizedBox(
                  width: 300,
                  child: Material(
                    child: CheckboxListTile(
                      hoverColor: Colors.grey,
                      value: false,
                      onChanged: (value) => tapped = value!,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        final idle = await _centerPixel(tester, key);
        final mouse =
            await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        final center = tester.getCenter(find.byKey(key));
        await mouse.addPointer();
        await mouse.moveTo(center);
        await tester.pumpAndSettle();
        final hover = await _centerPixel(tester, key);
        expect(hover, isNot(idle));
        await mouse.down(center);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));
        expect(await _centerPixel(tester, key), hover);
        await mouse.up();
        await tester.pumpAndSettle();
        expect(tapped, isTrue);
      });
    }
  }
}
