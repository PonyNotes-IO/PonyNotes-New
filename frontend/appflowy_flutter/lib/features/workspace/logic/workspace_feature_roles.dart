import 'dart:async';
import 'dart:convert';

import 'package:appflowy/features/agent/application/agent_internal_service.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

enum WorkspaceFeature { knowledge, agent }

enum FeatureRole {
  none('无权限'),
  member('成员'),
  admin('管理员');

  const FeatureRole(this.label);
  final String label;
  bool get canUse => this != none;
  bool get canManage => this == admin;
}

typedef FeatureRoles = ({FeatureRole knowledge, FeatureRole agent, bool owner});

const noFeatureAccess =
    (knowledge: FeatureRole.none, agent: FeatureRole.none, owner: false);

class FeatureRoleService {
  const FeatureRoleService({
    this.client,
    this.account = AgentCloudAccount.current,
  });
  final http.Client? client;
  final Future<AgentCloudAccount> Function() account;

  Future<dynamic> _request(
    String user,
    String path, {
    Map<String, String>? change,
  }) async {
    final credentials = await account();
    if (credentials.userId != user) throw StateError('账号已切换');
    final request = http.Request(
      change == null ? 'GET' : 'PUT',
      Uri.parse('${credentials.baseUrl}/api/feature-roles$path'),
    )..headers['Authorization'] = 'Bearer ${credentials.accessToken}';
    if (change != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(change);
    }
    final response = await (client?.send(request) ?? request.send())
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) throw StateError('无法读取或修改工作区权限');
    return (jsonDecode(utf8.decode(response.bodyBytes)) as Map)['data'];
  }

  FeatureRoles _parse(Map row) => (
        knowledge: FeatureRole.values.byName(row['knowledge_role'] as String),
        agent: FeatureRole.values.byName(row['agent_role'] as String),
        owner: row['owner'] == true,
      );

  Future<FeatureRoles> mine(String user, String workspace) async {
    final rows = await _request(user, '') as List;
    for (final row in rows.cast<Map>()) {
      if (row['workspace_id'] == workspace) return _parse(row);
    }
    return noFeatureAccess;
  }

  Future<Map<String, FeatureRoles>> members(
    String user,
    String workspace,
  ) async {
    final rows = await _request(user, '/$workspace') as List;
    return {
      for (final row in rows.cast<Map>()) row['uid'] as String: _parse(row),
    };
  }

  Future<void> update(
    String user,
    String workspace,
    String uid,
    WorkspaceFeature feature,
    FeatureRole role,
  ) async {
    final saved = await _request(
      user,
      '/$workspace/$uid',
      change: {'feature': feature.name, 'role': role.name},
    );
    if (saved != role.name) throw StateError('角色保存失败');
  }
}

class WorkspaceAccess extends InheritedWidget {
  const WorkspaceAccess({super.key, required this.roles, required super.child});
  final FeatureRoles roles;

  static FeatureRoles? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WorkspaceAccess>()?.roles;

  @override
  bool updateShouldNotify(WorkspaceAccess oldWidget) =>
      roles != oldWidget.roles;
}

/// One role subscription for all open tabs and sidebar entries in this workspace.
class WorkspaceRoleListener extends StatefulWidget {
  const WorkspaceRoleListener({
    super.key,
    required this.user,
    required this.workspace,
    required this.child,
    this.service = const FeatureRoleService(),
    this.onKnowledgeChanged,
  });
  final String user;
  final String? workspace;
  final Widget child;
  final FeatureRoleService service;
  final VoidCallback? onKnowledgeChanged;
  @override
  State<WorkspaceRoleListener> createState() => _WorkspaceRoleListenerState();
}

class _WorkspaceRoleListenerState extends State<WorkspaceRoleListener>
    with WidgetsBindingObserver {
  FeatureRoles _roles = noFeatureAccess;
  Timer? _timer;
  int _version = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void didUpdateWidget(WorkspaceRoleListener oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.user != oldWidget.user ||
        widget.workspace != oldWidget.workspace) {
      _roles = noFeatureAccess;
      unawaited(_refresh());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final version = ++_version;
    _timer?.cancel();
    final workspace = widget.workspace;
    if (workspace == null || workspace.isEmpty) return;
    FeatureRoles next;
    try {
      next = await widget.service.mine(widget.user, workspace);
    } catch (_) {
      next = noFeatureAccess;
    }
    if (!mounted || version != _version) return;
    if (_roles != next) {
      if (_roles.knowledge != next.knowledge) widget.onKnowledgeChanged?.call();
      setState(() => _roles = next);
    }
    _timer = Timer(const Duration(seconds: 15), _refresh);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      WorkspaceAccess(roles: _roles, child: widget.child);
}
