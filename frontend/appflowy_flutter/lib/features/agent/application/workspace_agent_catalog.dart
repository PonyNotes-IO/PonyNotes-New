import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'agent_definition.dart';
import 'agent_service.dart';

typedef WorkspaceAgentScope = ({String workspace, String user});

class WorkspaceAgentCatalog extends ChangeNotifier {
  WorkspaceAgentCatalog(this.scope, this.service);

  final WorkspaceAgentScope scope;
  final AgentService service;
  Future<List<AgentDefinition>>? _items;
  String? _selectedId;
  final _pendingChats = <String, String>{};
  bool _opening = false;

  static const groups = {'private': '私有智能体', 'shared': '协作智能体'};

  Future<List<AgentDefinition>> get items => _items ??= _load();
  String? get selectedId => _selectedId;

  void select(String? id) {
    if (_selectedId == id) return;
    _selectedId = id;
    notifyListeners();
  }

  Future<String?> startConversation(
    AgentDefinition agent,
    bool Function() isActive,
  ) async {
    if (_opening) return null;
    _opening = true;
    try {
      final pending =
          _pendingChats.putIfAbsent(agent.id, () => const Uuid().v4());
      final id = agent.id.substring('workspace-'.length);
      final row = await request(
        method: 'PUT',
        path: '/$id/conversations/$pending',
        isActive: isActive,
      );
      _pendingChats.remove(agent.id);
      return row['id'] as String;
    } finally {
      _opening = false;
    }
  }

  void refresh() {
    _items = null;
    notifyListeners();
  }

  Future<List<AgentDefinition>> _load() async {
    final data = await request();
    return (data['items'] as List)
        .map((row) => AgentDefinition.fromJson(row as Map))
        .toList();
  }

  Future<Map<String, dynamic>> request({
    String method = 'GET',
    String path = '',
    Map<String, dynamic>? body,
    bool Function()? isActive,
  }) async {
    final workspace = scope.workspace;
    final identity = await service.identity(workspace);
    if ((isActive != null && !isActive()) ||
        !identity.endsWith('|${scope.user}|$workspace')) {
      throw StateError('账号或工作空间已切换');
    }
    return service.workspaceAgents(
      workspace,
      identity,
      method: method,
      path: path,
      body: body,
    );
  }
}
