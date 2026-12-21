import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'agent_definition.dart';
import 'agent_service.dart';

typedef WorkspaceAgentScope = ({String workspace, String user});
typedef AgentWorkspaceEntry = ({String id, String name, String group});

enum WorkspaceAgentFilter { all, favorites, recent }

class WorkspaceAgentCatalog extends ChangeNotifier {
  WorkspaceAgentCatalog(this.scope, this.service);

  final WorkspaceAgentScope scope;
  final AgentService service;
  Future<
      ({
        List<AgentDefinition> agents,
        List<AgentWorkspaceEntry> workspaces,
      })>? _directory;
  Future<List<AgentDefinition>>? _pageItems;
  String? _selectedId;
  AgentWorkspaceEntry? _agentWorkspace;
  String? _directoryGroup;
  WorkspaceAgentFilter _filter = WorkspaceAgentFilter.all;
  // shortcut: activity is device-local, move it to Cloud if it needs to sync.
  SharedPreferences? _preferences;
  String? _activityKey;
  bool _savingFavorite = false;
  final _pendingChats = <String, String>{};
  bool _opening = false;

  static const groups = {'private': '私有智能体', 'shared': '协作智能体'};

  Future<({List<AgentDefinition> agents, List<AgentWorkspaceEntry> workspaces})>
      get directory => _directory ??= _load();
  Future<List<AgentDefinition>> get pageItems => _pageItems ??= _loadPage();
  String? get selectedId => _selectedId;
  AgentWorkspaceEntry? get agentWorkspace => _agentWorkspace;
  String? get directoryGroup => _directoryGroup;
  WorkspaceAgentFilter get filter => _filter;
  String get _favoritesKey => '$_activityKey:favorites';
  String get _recentKey => '$_activityKey:recent';
  List<String> get favoriteIds =>
      _preferences?.getStringList(_favoritesKey) ?? const [];
  List<String> get recentIds =>
      _preferences?.getStringList(_recentKey) ?? const [];

  void openDirectory({
    AgentWorkspaceEntry? agentWorkspace,
    String? agentId,
    String? directoryGroup,
  }) {
    if (_agentWorkspace == agentWorkspace &&
        _directoryGroup == directoryGroup &&
        _selectedId == agentId &&
        _filter == WorkspaceAgentFilter.all) {
      return;
    }
    if ((_agentWorkspace?.group == 'shared') !=
        (agentWorkspace?.group == 'shared')) {
      _pageItems = null;
    }
    _agentWorkspace = agentWorkspace;
    _directoryGroup = directoryGroup;
    _filter = WorkspaceAgentFilter.all;
    _selectedId = agentId;
    if (agentId != null) _recordRecent(agentId);
    notifyListeners();
  }

  void setFilter(WorkspaceAgentFilter filter) {
    _filter = filter;
    notifyListeners();
  }

  void select(String? id) {
    if (_selectedId == id) return;
    _selectedId = id;
    if (id != null) _recordRecent(id);
    notifyListeners();
  }

  Future<void> toggleFavorite(String id) async {
    if (_savingFavorite || _activityKey == null) return;
    _savingFavorite = true;
    try {
      final preferences = _preferences ?? await SharedPreferences.getInstance();
      _preferences = preferences;
      final key = _favoritesKey;
      final before = favoriteIds;
      final after = before.contains(id)
          ? before.where((favorite) => favorite != id).toList()
          : [id, ...before];
      try {
        if (!await preferences.setStringList(key, after)) {
          throw StateError('无法保存收藏');
        }
      } catch (_) {
        await preferences.setStringList(key, before);
        rethrow;
      }
    } finally {
      _savingFavorite = false;
      notifyListeners();
    }
  }

  Future<void> _recordRecent(String id) async {
    final preferences = _preferences;
    if (preferences == null || recentIds.firstOrNull == id) return;
    final history = [id, ...recentIds.where((recent) => recent != id)];
    try {
      await preferences.setStringList(_recentKey, history.take(30).toList());
    } catch (error) {
      debugPrint('Failed to save recent workspace agents: $error');
    }
  }

  Future<String?> startConversation(
    AgentDefinition agent,
    bool Function() isActive,
  ) async {
    if (_opening) return null;
    _opening = true;
    try {
      final sharedBuiltin =
          agent.isBuiltin && _agentWorkspace?.group == 'shared';
      final retryKey = sharedBuiltin ? '${agent.id}:shared' : agent.id;
      final pending =
          _pendingChats.putIfAbsent(retryKey, () => const Uuid().v4());
      final id =
          agent.isBuiltin ? agent.id : agent.id.substring('workspace-'.length);
      final query = sharedBuiltin ? '?visibility=shared' : '';
      final identity = await _identity(isActive);
      final row = await service.workspaceAgents(
        scope.workspace,
        identity,
        method: 'PUT',
        path: '/$id/conversations/$pending$query',
      );
      _pendingChats.remove(retryKey);
      await _loadActivity(identity);
      await _recordRecent(agent.id);
      notifyListeners();
      return row['id'] as String;
    } finally {
      _opening = false;
    }
  }

  void invalidateAccess({required bool privateOnly}) {
    _directory = null;
    _pageItems = null;
    _pendingChats.clear();
    if (privateOnly &&
        (_directoryGroup != 'private' || _agentWorkspace?.group == 'shared')) {
      // An existing tab may still point to a shared folder or selection.
      _agentWorkspace = null;
      _directoryGroup = 'private';
      _selectedId = null;
      _filter = WorkspaceAgentFilter.all;
    }
  }

  void refresh({bool builtinsOnly = false}) {
    if (!builtinsOnly) _directory = null;
    _pageItems = null;
    notifyListeners();
  }

  Future<({List<AgentDefinition> agents, List<AgentWorkspaceEntry> workspaces})>
      _load() async {
    final data = await request();
    return (
      agents: (data['items'] as List)
          .map((row) => AgentDefinition.fromJson(row as Map))
          .toList(),
      workspaces: [
        for (final row in data['folders'] as List? ?? const [])
          (
            id: row['id'] as String,
            name: row['name'] as String,
            group: row['group'] as String,
          ),
      ],
    );
  }

  Future<void> moveAgent(
    AgentDefinition agent,
    String? agentWorkspaceId,
    bool Function() isActive,
  ) async {
    final id = agent.id.substring('workspace-'.length);
    await request(
      method: 'PUT',
      path: '/$id/folder',
      body: {'folder_id': agentWorkspaceId},
      isActive: isActive,
    );
    refresh();
  }

  Future<List<AgentDefinition>> _loadPage() async {
    final sharedBuiltins = _agentWorkspace?.group == 'shared';
    final identity = await _identity();
    final agents = await service.agents(
      scope.workspace,
      expectedIdentity: identity,
      sharedBuiltins: sharedBuiltins,
    );
    final initializing = _preferences == null;
    await _loadActivity(identity);
    final id = _selectedId;
    if (initializing && id != null && agents.any((agent) => agent.id == id)) {
      await _recordRecent(id);
    }
    return agents;
  }

  Future<void> _loadActivity(String identity) async {
    _activityKey = 'workspace-agents:$identity';
    try {
      _preferences ??= await SharedPreferences.getInstance();
    } catch (error) {
      debugPrint('Failed to load workspace agent activity: $error');
    }
  }

  Future<String> _identity([bool Function()? isActive]) async {
    final workspace = scope.workspace;
    final identity = await service.identity(workspace);
    if ((isActive != null && !isActive()) ||
        !identity.endsWith('|${scope.user}|$workspace')) {
      throw StateError('账号或工作空间已切换');
    }
    return identity;
  }

  Future<Map<String, dynamic>> request({
    String method = 'GET',
    String path = '',
    Map<String, dynamic>? body,
    bool Function()? isActive,
  }) async {
    return service.workspaceAgents(
      scope.workspace,
      await _identity(isActive),
      method: method,
      path: path,
      body: body,
    );
  }

  Future<List<Map<String, dynamic>>> libraryModelOptions(
    bool Function() isActive,
  ) async =>
      service.libraryModelOptions(scope.workspace, await _identity(isActive));
}
