import 'package:appflowy/env/cloud_env.dart';
import 'package:appflowy/env/env.dart';
import 'package:appflowy/startup/startup.dart';

class ShareConstants {
  static const String testBaseWebDomain = 'http://47.94.42.183';
  static const String defaultBaseWebDomain = Env.baseWebDomain;

  static String buildNamespaceUrl({
    required String nameSpace,
    bool withHttps = false,
  }) {
    final baseShareDomain =
        getIt<AppFlowyCloudSharedEnv>().appflowyCloudConfig.base_web_domain;
    String url = baseShareDomain.addSchemaIfNeeded();
    if (!withHttps) {
      url = url.replaceFirst('https://', '');
    }
    return '$url/$nameSpace';
  }

  /// An empty URL means the publication context isn't ready yet.
  static String buildPublishUrl({
    required String workspaceId,
    required String viewId,
  }) {
    if (workspaceId.trim().isEmpty || viewId.trim().isEmpty) return '';
    final domain =
        getIt<AppFlowyCloudSharedEnv>().appflowyCloudConfig.base_web_domain;
    final host = domain.trim();
    final base = Uri.tryParse(host.contains('://') ? host : 'https://$host');
    if (base == null ||
        base.host.isEmpty ||
        (base.scheme != 'https' && base.scheme != 'http')) {
      return '';
    }
    final path = Uri(pathSegments: ['', 's', workspaceId, viewId]);
    return base.resolveUri(path).toString();
  }

  static String buildShareUrl({
    required String workspaceId,
    required String viewId,
    String? blockId,
    int? permissionId,
    int? layout,
  }) {
    final baseShareDomain =
        getIt<AppFlowyCloudSharedEnv>().appflowyCloudConfig.base_web_domain;
    final host = baseShareDomain.addSchemaIfNeeded();

    final query = Uri(
      queryParameters: <String, String>{
        'viewId': viewId,
        if (workspaceId.isNotEmpty) 'workspaceId': workspaceId,
        'type': 'share',
        if (blockId != null && blockId.isNotEmpty) 'blockId': blockId,
        if (permissionId != null) 'permission': permissionId.toString(),
        if (layout != null) 'layout': layout.toString(),
      },
    ).query;

    return '$host/share?$query';
  }
}

extension on String {
  String addSchemaIfNeeded() {
    final schema = Uri.parse(this).scheme;
    // if the schema is empty, add https schema by default
    if (schema.isEmpty) {
      return 'https://$this';
    }
    return this;
  }
}
