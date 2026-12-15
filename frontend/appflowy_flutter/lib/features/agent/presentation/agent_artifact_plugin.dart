import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/workspace/presentation/home/home_stack.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:flutter/material.dart';
import 'agent_artifact_library.dart';

class AgentArtifactPluginBuilder extends PluginBuilder {
  @override
  Plugin build(dynamic data) => AgentArtifactPlugin(members: data == true);
  @override
  String get menuName => '产物';
  @override
  FlowySvgData get icon => FlowySvgs.icon_file_library_s;
  @override
  PluginType get pluginType => PluginType.agentArtifacts;
  @override
  ViewLayoutPB? get layoutType => null;
}

class AgentArtifactPluginConfig implements PluginConfig {
  @override
  bool get creatable => false;
}

class AgentArtifactPlugin extends Plugin {
  AgentArtifactPlugin({this.members = false});
  final bool members;
  @override
  PluginId get id => members ? 'agent_artifacts:members' : 'agent_artifacts';
  @override
  PluginType get pluginType => PluginType.agentArtifacts;
  @override
  PluginWidgetBuilder get widgetBuilder => _ArtifactWidgetBuilder(members);
}

class _ArtifactWidgetBuilder extends PluginWidgetBuilder {
  _ArtifactWidgetBuilder(this.members);
  final bool members;
  @override
  String get viewName => members ? '成员的产物' : '我的产物';
  @override
  Widget get leftBarItem => Text(viewName);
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
      AgentArtifactLibrary(embedded: true, members: members);
}
