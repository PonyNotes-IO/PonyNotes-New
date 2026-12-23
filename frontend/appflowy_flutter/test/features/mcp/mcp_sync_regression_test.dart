import 'package:appflowy/user/application/reminder/reminder_service.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-user/reminder.pb.dart';
import 'package:appflowy_result/appflowy_result.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _Reminders extends Mock implements IReminderService {}

void main() {
  final loading = FlowyError(msg: 'User awareness is not loaded');

  test('a cold workspace waits for actual reminder data', () async {
    final service = _Reminders();
    var cold = true;
    when(service.fetchReminders).thenAnswer((_) async {
      if (cold) {
        cold = false;
        return FlowyResult.failure(loading);
      }
      return FlowyResult.success([ReminderPB(id: 'existing')]);
    });
    final reminders = await service.fetchRemindersWhenReady();
    expect(reminders?.single.id, 'existing');
  });

  testWidgets('a workspace that never loads is not an empty reminder list',
      (tester) async {
    final service = _Reminders();
    when(service.fetchReminders).thenAnswer((_) async => FlowyResult.failure(loading));
    final pending = service.fetchRemindersWhenReady();
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(await pending, isNull);
  });

  test('unrelated reminder failures are propagated without retry', () async {
    final service = _Reminders();
    final failure = FlowyError(msg: 'storage unavailable');
    when(service.fetchReminders).thenAnswer((_) async => FlowyResult.failure(failure));
    await expectLater(service.fetchRemindersWhenReady(), throwsA(same(failure)));
    verify(service.fetchReminders).called(1);
  });
}
