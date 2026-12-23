import 'dart:ui';

import 'package:appflowy/plugins/database/widgets/card/container/accessory.dart';
import 'package:appflowy/plugins/database/widgets/card/container/card_container.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Accessory extends StatelessWidget with CardAccessory {
  const _Accessory(this.type);

  @override
  final AccessoryType type;

  @override
  Widget build(BuildContext context) => Text(type.name);
}

void main() {
  testWidgets('card keeps its laid-out height when accessories appear',
      (tester) async {
    final card = find.byType(RowCardContainer);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 196,
            child: RowCardContainer(
              onTap: (_) {},
              openAccessory: (_) {},
              accessories: const [
                _Accessory(AccessoryType.edit),
                _Accessory(AccessoryType.more),
              ],
              child: LayoutBuilder(
                builder: (_, constraints) => SizedBox(
                  height: constraints.maxWidth < 200 ? 37 : 36,
                  child: const Text('Card 1'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(tester.getSize(card).height, 37);
    expect(find.text('edit'), findsNothing);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(card));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('edit'), findsOneWidget);
    expect(find.text('more'), findsOneWidget);
    expect(tester.getSize(card).height, 37);
    await mouse.removePointer();
  });
}
