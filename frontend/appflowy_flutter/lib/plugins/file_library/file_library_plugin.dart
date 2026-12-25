import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/workspace/presentation/home/home_stack.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pbenum.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import 'presentation/cloud_library_page.dart';
import 'presentation/file_library_page.dart';

enum FileLibrarySource { local, cloud }

class FileLibraryPluginBuilder extends PluginBuilder {
  @override
  Plugin build(dynamic data) {
    return FileLibraryPlugin(
      source: data is FileLibrarySource ? data : FileLibrarySource.local,
    );
  }

  @override
  String get menuName => LocaleKeys.sidebar_fileLibrary.tr();

  @override
  FlowySvgData get icon => FlowySvgs.icon_file_library_s;

  @override
  PluginType get pluginType => PluginType.fileLibrary;

  @override
  ViewLayoutPB get layoutType => ViewLayoutPB.Document;
}

class FileLibraryPluginConfig implements PluginConfig {
  @override
  bool get creatable => false;
}

class FileLibraryPlugin extends Plugin {
  FileLibraryPlugin({this.source = FileLibrarySource.local});

  final FileLibrarySource source;

  @override
  PluginWidgetBuilder get widgetBuilder =>
      FileLibraryPluginWidgetBuilder(source: source);

  @override
  PluginId get id =>
      source == FileLibrarySource.cloud ? 'cloud_library' : 'file_library';

  @override
  PluginType get pluginType => PluginType.fileLibrary;
}

class FileLibraryPluginWidgetBuilder extends PluginWidgetBuilder
    with NavigationItem {
  FileLibraryPluginWidgetBuilder({this.source = FileLibrarySource.local});

  final FileLibrarySource source;

  @override
  String get viewName => source == FileLibrarySource.cloud ? '资料库' : '文件库';

  @override
  Widget get leftBarItem => const SizedBox.shrink(); // 不显示左侧标题

  @override
  EdgeInsets get contentPadding => EdgeInsets.zero; // 去除所有留白

  @override
  Widget tabBarItem(String pluginId, [bool shortForm = false]) =>
      source == FileLibrarySource.cloud ? Text(viewName) : leftBarItem;

  @override
  Widget buildWidget({
    required PluginContext context,
    required bool shrinkWrap,
    Map<String, dynamic>? data,
  }) =>
      source == FileLibrarySource.cloud
          ? CloudLibraryPage(userProfile: context.userProfile)
          : const FileLibraryPage();

  @override
  List<NavigationItem> get navigationItems => [this];
}
