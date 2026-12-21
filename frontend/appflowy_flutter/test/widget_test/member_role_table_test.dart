import 'dart:io';
import 'dart:ui' as ui;

import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy/workspace/presentation/settings/widgets/members/workspace_member_bloc.dart';
import 'package:appflowy/workspace/presentation/settings/widgets/members/workspace_member_page.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:bloc_test/bloc_test.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemberBloc extends MockBloc<WorkspaceMemberEvent, WorkspaceMemberState>
    implements WorkspaceMemberBloc {
  final events = <WorkspaceMemberEvent>[];

  @override
  void add(WorkspaceMemberEvent event) => events.add(event);
}

class _Roles extends FeatureRoleService {
  final rows = <String, FeatureRoles>{
    '1': (knowledge: FeatureRole.admin, agent: FeatureRole.admin, owner: true),
    '2': (knowledge: FeatureRole.none, agent: FeatureRole.member, owner: false),
    '3': (knowledge: FeatureRole.member, agent: FeatureRole.none, owner: false),
    '4': (knowledge: FeatureRole.admin, agent: FeatureRole.admin, owner: false),
    '5': (
      knowledge: FeatureRole.member,
      agent: FeatureRole.admin,
      owner: false
    ),
  };
  final updates = <(String, String, String, WorkspaceFeature, FeatureRole)>[];
  bool fail = false;

  @override
  Future<Map<String, FeatureRoles>> members(
    String user,
    String workspace,
  ) async {
    if (fail) throw StateError('unavailable');
    return Map.of(rows);
  }

  @override
  Future<void> update(
    String user,
    String workspace,
    String uid,
    WorkspaceFeature feature,
    FeatureRole role,
  ) async {
    updates.add((user, workspace, uid, feature, role));
    final old = rows[uid]!;
    rows[uid] = (
      knowledge: feature == WorkspaceFeature.knowledge ? role : old.knowledge,
      agent: feature == WorkspaceFeature.agent ? role : old.agent,
      owner: old.owner
    );
  }
}

const _capture = String.fromEnvironment('MEMBER_ROLE_SCREENSHOT');

void main() {
  late _Roles service;
  late _MemberBloc bloc;
  final boundary = GlobalKey();
  const names = ['林嘉禾', '许知夏', '周子安', '苏明月', '陈星宇'];
  setUpAll(() async {
    if (_capture.isEmpty) return;
    await (FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
        .load();
    final font = File('C:/Windows/Fonts/msyh.ttc');
    if (await font.exists()) {
      await (FontLoader('MemberTest')
            ..addFont(font.readAsBytes().then(ByteData.sublistView)))
          .load();
    }
  });
  setUp(() {
    service = _Roles();
    bloc = _MemberBloc();
  });
  tearDown(() => bloc.close());

  Future<void> show(
    WidgetTester tester, {
    double width = 880,
    String query = '',
    int user = 1,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width + 48, width < 640 ? 740 : 420);
    addTearDown(tester.view.reset);
    final members = [
      for (var i = 0; i < names.length; i++)
        WorkspaceMemberPB(
          uid: Int64(i + 1),
          name: names[i],
          email: 'team${i + 1}@example.org',
          role: i == 0
              ? AFRolePB.Owner
              : i == 2
                  ? AFRolePB.Guest
                  : AFRolePB.Member,
        ),
    ];
    await tester.pumpWidget(
      AppFlowyTheme(
        data: AppFlowyDefaultTheme()
            .light(fontFamily: _capture.isEmpty ? null : 'MemberTest'),
        child: MaterialApp(
          theme: ThemeData(
            fontFamily: _capture.isEmpty ? null : 'MemberTest',
            colorScheme: const ColorScheme.light(
              primary: Color(0xFFFF3800),
              onSurface: Color(0xFF333333),
              onSurfaceVariant: Color(0xFF777777),
              outlineVariant: Color(0xFFEEEEEE),
            ),
            scaffoldBackgroundColor: Colors.white,
          ),
          builder: (_, child) => RepaintBoundary(key: boundary, child: child),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: BlocProvider<WorkspaceMemberBloc>.value(
                value: bloc,
                child: MemberRoleTable(
                  members: members,
                  workspace: 'workspace',
                  workspaceName: '小马笔记',
                  query: query,
                  userProfile: UserProfilePB(id: Int64(user)),
                  myRole: members[user - 1].role,
                  service: service,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  Future<void> capture(WidgetTester tester, String name) async {
    if (_capture.isEmpty) return;
    await tester.runAsync(() async {
      final render =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await render.toImage(pixelRatio: 2);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      await File('$_capture-$name.png').writeAsBytes(png!.buffer.asUint8List());
    });
  }

  Future<void> open(WidgetTester tester, String feature) async {
    await tester.tap(find.byTooltip('许知夏的$feature角色'));
    await tester.pumpAndSettle();
  }

  testWidgets('owner edits knowledge and agent independently, never self',
      (tester) async {
    await show(tester);
    for (final label in ['用户', '工作区', '知识库角色', '笔记角色', '智能体角色', '操作']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('所有者'), findsNWidgets(2));
    expect(find.text('全部权限'), findsOneWidget);
    expect(find.byTooltip('成员操作'), findsNWidgets(4));
    for (final feature in ['知识库', '笔记', '智能体']) {
      expect(find.byTooltip('林嘉禾的$feature角色'), findsNothing);
    }
    await capture(tester, 'table');
    final previousShadows = debugDisableShadows;
    try {
      if (_capture.isNotEmpty) debugDisableShadows = false;
      await open(tester, '知识库');
      await capture(tester, 'menu');
    } finally {
      debugDisableShadows = previousShadows;
    }
    final choices = find.byType(PopupMenuItem<FeatureRole>);
    expect(choices, findsNWidgets(3));
    for (final hint in ['隐藏知识库，禁止访问', '可以使用，不能编辑', '可以创建、编辑和删除']) {
      expect(find.text(hint), findsNothing);
    }
    await tester.tap(find.descendant(of: choices, matching: find.text('管理员')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byTooltip('许知夏的知识库角色'),
        matching: find.text('管理员'),
      ),
      findsOneWidget,
    );
    await open(tester, '智能体');
    expect(choices, findsNWidgets(3));
    for (final hint in ['隐藏智能体，禁止访问', '可以使用，不能编辑', '可以创建和编辑']) {
      expect(find.text(hint), findsNothing);
    }
    await tester.tap(find.descendant(of: choices, matching: find.text('无权限')));
    await tester.pumpAndSettle();
    expect(service.updates, [
      ('1', 'workspace', '2', WorkspaceFeature.knowledge, FeatureRole.admin),
      ('1', 'workspace', '2', WorkspaceFeature.agent, FeatureRole.none),
    ]);
    expect(
      service.rows['2'],
      (knowledge: FeatureRole.admin, agent: FeatureRole.none, owner: false),
    );
    expect(bloc.events, isEmpty);
  });

  testWidgets('note permissions show access levels and retain member events',
      (tester) async {
    await show(tester);
    expect(find.text('仅修改'), findsNWidgets(3));
    expect(find.text('只读'), findsOneWidget);
    expect(find.text('受限成员'), findsNothing);
    final previousShadows = debugDisableShadows;
    try {
      if (_capture.isNotEmpty) debugDisableShadows = false;
      await open(tester, '笔记');
      await capture(tester, 'notes');
    } finally {
      debugDisableShadows = previousShadows;
    }
    final choices = find.byType(PopupMenuItem<AFRolePB>);
    expect(
      tester
          .widgetList<PopupMenuItem<AFRolePB>>(choices)
          .map((entry) => entry.value),
      [AFRolePB.Guest, AFRolePB.Member, AFRolePB.Owner],
    );
    for (final label in ['只读', '仅修改', '全部权限']) {
      expect(
        find.descendant(of: choices, matching: find.text(label)),
        findsOneWidget,
      );
    }
    for (final label in ['所有者', '成员', '受限成员']) {
      expect(
        find.descendant(of: choices, matching: find.text(label)),
        findsNothing,
      );
    }
    expect(find.byTooltip('全部权限包括删除笔记和管理成员'), findsOneWidget);
    await tester.tap(find.descendant(of: choices, matching: find.text('只读')));
    await tester.pumpAndSettle();
    await open(tester, '笔记');
    await tester.tap(find.descendant(of: choices, matching: find.text('全部权限')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('周子安的笔记角色'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: choices, matching: find.text('仅修改')));
    await tester.pumpAndSettle();
    expect(bloc.events, [
      const WorkspaceMemberEvent.updateWorkspaceMember('2', AFRolePB.Guest),
      const WorkspaceMemberEvent.updateWorkspaceMember('2', AFRolePB.Owner),
      const WorkspaceMemberEvent.updateWorkspaceMember('3', AFRolePB.Member),
    ]);
    expect(service.updates, isEmpty);
  });

  testWidgets(
      'narrow layout filters names and contacts without losing row identity',
      (tester) async {
    await show(tester, width: 336);
    expect(find.text('知识库角色'), findsNWidgets(5));
    await capture(tester, 'compact');
    await show(tester, width: 336, query: 'team2@');
    expect(find.text('许知夏'), findsOneWidget);
    expect(find.text('仅修改'), findsOneWidget);
    expect(find.text('林嘉禾'), findsNothing);
    await show(tester, width: 336, query: '嘉禾');
    expect(find.byTooltip('成员操作'), findsNothing);
    await show(tester, width: 336, query: 'missing');
    expect(find.text('没有匹配的成员'), findsOneWidget);
  });

  testWidgets('ordinary members can only read roles', (tester) async {
    await show(tester, user: 2);
    expect(find.text('只读'), findsOneWidget);
    expect(find.text('仅修改'), findsNWidgets(3));
    expect(find.text('全部权限'), findsOneWidget);
    expect(find.byType(PopupMenuButton<FeatureRole>), findsNothing);
    expect(find.byType(PopupMenuButton<AFRolePB>), findsNothing);
    expect(find.byTooltip('成员操作'), findsNothing);
    expect(find.text('管理员'), findsNWidgets(3));
  });

  testWidgets('unavailable feature roles remain read-only until retry succeeds',
      (tester) async {
    service.fail = true;
    await show(tester);
    expect(find.byType(PopupMenuButton<FeatureRole>), findsNothing);
    service.fail = false;
    await tester.tap(find.text('权限加载失败，点击重试'));
    await tester.pumpAndSettle();
    expect(find.byType(PopupMenuButton<FeatureRole>), findsNWidgets(8));
  });
}
