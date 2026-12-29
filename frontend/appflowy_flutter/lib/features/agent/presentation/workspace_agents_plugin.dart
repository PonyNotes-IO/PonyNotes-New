import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/workspace/presentation/home/home_stack.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:flutter/material.dart';

import '../application/workspace_agent_catalog.dart';
import 'workspace_agents_page.dart';

const workspaceAgentIcon = FlowySvgData('assets/images/icons/sidebar_agent.svg');

class WorkspaceAgentsPluginBuilder extends PluginBuilder {
  @override
  Plugin build(dynamic data) =>
      WorkspaceAgentsPlugin(data as WorkspaceAgentCatalog);
  @override
  String get menuName => '智能体';
  @override
  FlowySvgData get icon => workspaceAgentIcon;
  @override
  PluginType get pluginType => PluginType.workspaceAgents;
  @override
  ViewLayoutPB? get layoutType => null;
}

class WorkspaceAgentsPluginConfig implements PluginConfig {
  @override
  bool get creatable => false;
}

class WorkspaceAgentsPlugin extends Plugin {
  WorkspaceAgentsPlugin(this.catalog);
  final WorkspaceAgentCatalog catalog;

  @override
  PluginId get id =>
      'workspace_agents:${catalog.scope.workspace}:${catalog.scope.user}';
  @override
  PluginType get pluginType => PluginType.workspaceAgents;
  @override
  PluginWidgetBuilder get widgetBuilder =>
      _WorkspaceAgentsWidgetBuilder(catalog);
}

class _WorkspaceAgentsWidgetBuilder extends PluginWidgetBuilder {
  _WorkspaceAgentsWidgetBuilder(this.catalog);
  final WorkspaceAgentCatalog catalog;

  @override
  String get viewName => '智能体';
  @override
  Widget get leftBarItem => const Text('智能体');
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
      WorkspaceAgentsPage(catalog: catalog);
}
