import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/workspace/presentation/home/home_stack.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'agent_automations_page.dart';

class AgentAutomationPluginBuilder extends PluginBuilder {
  @override
  Plugin build(dynamic data) => AgentAutomationPlugin();
  @override
  String get menuName => '自动化';
  @override
  FlowySvgData get icon => FlowySvgs.icon_file_library_s;
  @override
  PluginType get pluginType => PluginType.agentAutomations;
  @override
  ViewLayoutPB? get layoutType => null;
}

class AgentAutomationPluginConfig implements PluginConfig {
  @override
  bool get creatable => false;
}

class AgentAutomationTarget {
  AgentAutomationTarget({
    required this.workspaceId,
    required this.automationId,
  });

  final String workspaceId;
  final String automationId;
}

class AgentAutomationPlugin extends Plugin {
  final _target = ValueNotifier<AgentAutomationTarget?>(null);

  static void open(TabsBloc tabs, {AgentAutomationTarget? target}) {
    // TabsBloc reselects an existing plugin by ID rather than replacing it.
    final plugin = tabs.state.pageManagers
            .map((page) => page.plugin)
            .whereType<AgentAutomationPlugin>()
            .firstOrNull ??
        AgentAutomationPlugin();
    plugin._target.value = target;
    tabs.add(TabsEvent.openPlugin(plugin: plugin, setLatest: target == null));
  }

  @override
  PluginId get id => 'agent_automations';
  @override
  PluginType get pluginType => PluginType.agentAutomations;
  @override
  PluginWidgetBuilder get widgetBuilder => _AutomationWidgetBuilder(_target);

  @override
  void dispose() {
    _target.dispose();
    super.dispose();
  }
}

class _AutomationWidgetBuilder extends PluginWidgetBuilder {
  _AutomationWidgetBuilder(this.target);

  final ValueListenable<AgentAutomationTarget?> target;

  @override
  String get viewName => '自动化';
  @override
  Widget get leftBarItem => const Text('自动化');
  @override
  Widget tabBarItem(String pluginId, [bool shortForm = false]) => leftBarItem;
  @override
  EdgeInsets get contentPadding => EdgeInsets.zero;
  @override
  List<NavigationItem> get navigationItems => [this];
  @override
  Widget buildWidget({
    required PluginContext context,
    required bool shrinkWrap,
    Map<String, dynamic>? data,
  }) =>
      ValueListenableBuilder(
        valueListenable: target,
        builder: (_, request, __) => AgentAutomationsPage(
          key: ObjectKey(request),
          embedded: true,
          workspace: request == null ? null : () async => request.workspaceId,
          initialAutomationId: request?.automationId,
        ),
      );
}
