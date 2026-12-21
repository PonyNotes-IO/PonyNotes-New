import 'package:appflowy/ai/widgets/prompt_input/knowledge_search_access.dart';
import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy/plugins/standalone_ai_chat/presentation/widgets/ai_input_area.dart';
import 'package:appflowy/user/application/user_service.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Roles extends FeatureRoleService {
  FeatureRole knowledge = FeatureRole.member;
  int calls = 0;

  @override
  Future<FeatureRoles> mine(String user, String workspace) async {
    calls++;
    return (knowledge: knowledge, agent: FeatureRole.none, owner: false);
  }
}

void main() {
  for (final mobile in [false, true]) {
    testWidgets(
        'history retrieval is removable after revocation, mobile=$mobile',
        (tester) async {
      final selection = ValueNotifier(true);
      addTearDown(selection.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WorkspaceAccess(
              roles: noFeatureAccess,
              child: ChatKnowledgeToggle(
                selection: selection,
                onlyWhenSelected: mobile,
              ),
            ),
          ),
        ),
      );
      final context = tester.element(find.byType(ChatKnowledgeToggle));
      expect(
        await canSendWithKnowledgeSearch(context, selection.value),
        isFalse,
      );
      await tester.pumpAndSettle();
      expect(find.text('没有知识库访问权限'), findsOneWidget);
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('关闭知识库检索'));
      await tester.pumpAndSettle();
      expect(find.text('知识库检索'), findsNothing);
      expect(
        await canSendWithKnowledgeSearch(context, selection.value),
        isTrue,
      );
    });
  }

  for (final width in [390.0, 1280.0]) {
    testWidgets('revoked retrieval keeps the draft at width $width',
        (tester) async {
      tester.view.physicalSize = Size(width, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Dispatch.requestProxy = (_) async => throw StateError('offline');
      addTearDown(() {
        Dispatch.requestProxy = null;
        UserBackendService.clearCurrentUserProfileCache();
      });
      final roles = _Roles();
      final sent = <String>[];
      await tester.pumpWidget(
        AppFlowyTheme(
          data: AppFlowyDefaultTheme().light(),
          child: MaterialApp(
            home: Scaffold(
              body: WorkspaceRoleListener(
                service: roles,
                user: '11',
                workspace: 'team',
                child: AIInputArea(
                  showWelcome: true,
                  onMessageSent:
                      (text, model, images, thinking, search, library) {
                    expect(library, isFalse);
                    sent.add(text);
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('知识库检索'));
      await tester.enterText(find.byType(TextField), '保留草稿');
      await tester.pump();
      roles.knowledge = FeatureRole.none;
      // One case receives the role update; the other submits before the poll.
      if (width < 500) await tester.pump(const Duration(seconds: 15));
      await tester.tap(find.byTooltip('发送消息'));
      await tester.pumpAndSettle();
      expect(sent, isEmpty);
      expect(find.text('没有知识库访问权限'), findsOneWidget);
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();
      expect(find.text('保留草稿'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭知识库检索'));
      await tester.pumpAndSettle();
      final checks = roles.calls;
      await tester.tap(find.byTooltip('发送消息'));
      await tester.pumpAndSettle();
      expect(sent, ['保留草稿']);
      expect(roles.calls, checks);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
