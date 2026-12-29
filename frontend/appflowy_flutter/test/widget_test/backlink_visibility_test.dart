import 'package:appflowy/plugins/document/presentation/editor_plugins/backlinks/backlink_visibility.dart';
import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('backlinks start hidden and toggle across open documents',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              BacklinkVisibilityAction(),
              BacklinkVisibility(child: Text('A')),
              BacklinkVisibility(child: Text('B')),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final panels = find.textContaining(RegExp(r'^[AB]$'));
    expect(panels, findsNothing);
    await tester.tap(find.text('Backlinks'));
    await tester.pumpAndSettle();
    expect(panels, findsNWidgets(2));
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    expect(prefs.getBool('document.showBacklinks'), isTrue);
    await tester.tap(find.byType(CupertinoSwitch));
    await tester.pumpAndSettle();
    expect(panels, findsNothing);
    await prefs.reload();
    expect(prefs.getBool('document.showBacklinks'), isFalse);
  });
}
