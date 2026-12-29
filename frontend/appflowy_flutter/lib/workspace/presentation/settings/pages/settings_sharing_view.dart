import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:appflowy/core/helpers/url_launcher.dart';
import 'package:appflowy/env/cloud_env.dart';
import 'package:appflowy/features/share_tab/data/collab_view_mapper.dart';
import 'package:appflowy/features/share_tab/data/repositories/rust_share_with_user_repository_impl.dart';
import 'package:appflowy/features/share_tab/data/stop_collab_sharing.dart';
import 'package:appflowy/features/share_tab/logic/share_section_refresh_notifier.dart';
import 'package:appflowy/features/share_tab/logic/share_tab_bloc.dart';
import 'package:appflowy/features/share_tab/presentation/share_tab.dart';
import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:appflowy/plugins/shared/share/constants.dart';
import 'package:appflowy/plugins/shared/share/publication_activity.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/user/application/user_service.dart';
import 'package:appflowy/workspace/application/view/view_publish_service.dart';
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:appflowy/workspace/presentation/panels/publish_notifier.dart';
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy_backend/log.dart';
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';

class SettingsSharingView extends StatefulWidget {
  const SettingsSharingView({
    super.key,
    required this.userProfile,
  });

  final UserProfilePB userProfile;

  @override
  State<SettingsSharingView> createState() => _SettingsSharingViewState();
}

enum _PublicationStatus { published, revoked, reviewing }

enum _PublicationAction { open, revoke, republish }

typedef _Publication = ({
  String viewId,
  String title,
  String publishName,
  int timestamp,
  _PublicationStatus status,
  String? reviewFailure,
});

class _SettingsSharingViewState extends State<SettingsSharingView> {
  static final _dateFormat = DateFormat('yyyy-MM-dd HH:mm');

  // 发布内容状态
  String _workspaceId = '';
  List<PublishInfoViewPB> _publishedViews = const [];
  final Set<String> _pendingActions = {};
  bool _isLoadingPublished = true;
  String? _loadError;

  // 共享内容状态
  List<SharedCollabView> _sharedNotes = const [];
  bool _isLoadingShared = true;
  String? _sharedError;
  final Set<String> _stoppingSharedViewIds = {};

  @override
  void initState() {
    super.initState();
    PublishRefresh.notifier.addListener(_onPublishPing);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _loadSharedNotes();
      _loadPublishedViews();
    });
  }

  @override
  void dispose() {
    PublishRefresh.notifier.removeListener(_onPublishPing);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final colors = theme.textColorScheme;
    final tabHeight = MediaQuery.textScalerOf(context).scale(20) + 10;
    return DefaultTabController(
      length: 2,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '共享发布',
              style: theme.textStyle.heading2.enhanced(color: colors.primary),
            ),
            SizedBox(height: theme.spacing.xs),
            Text(
              '在这里管理您共享的笔记和发布的笔记',
              style: theme.textStyle.body.standard(color: colors.secondary),
            ),
            const SizedBox(height: 24),
            TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelColor: colors.primary,
              unselectedLabelColor: colors.secondary,
              labelStyle: theme.textStyle.heading4.enhanced(),
              unselectedLabelStyle: theme.textStyle.heading4.standard(),
              labelPadding: const EdgeInsets.symmetric(horizontal: 10),
              dividerHeight: 0,
              indicatorSize: TabBarIndicatorSize.tab,
              indicator: BoxDecoration(
                color: theme.fillColorScheme.contentHover,
                borderRadius: BorderRadius.circular(6),
              ),
              tabs: [
                Tab(height: tabHeight, text: '共享'),
                Tab(height: tabHeight, text: '发布'),
              ],
            ),
            const SizedBox(height: 18),
            Expanded(
              child: TabBarView(
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  _buildTable(),
                  ListenableBuilder(
                    listenable: PublicationActivity.instance,
                    builder: (_, __) =>
                        _buildTable(publications: _publications()),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _onPublishPing() {
    if (!_isLoadingPublished) _loadPublishedViews();
  }

  Future<void> _loadSharedNotes() async {
    setState(() {
      _isLoadingShared = true;
      _sharedError = null;
    });
    try {
      final cloudEnv = getIt<AppFlowyCloudSharedEnv>();
      final baseUrl = cloudEnv.appflowyCloudConfig.base_url.isNotEmpty
          ? cloudEnv.appflowyCloudConfig.base_url
          : 'http://localhost:8000';

      final profileResult = await UserBackendService.getCurrentUserProfile();
      final userProfile = profileResult.fold(
        (profile) => profile,
        (error) {
          throw Exception('获取用户信息失败: ${error.msg}');
        },
      );

      final token = userProfile.token;
      if (token.isEmpty) {
        if (!mounted) return;
        Log.warn(
          '[_loadUserSharedNotes] Token is empty, user may be in offline mode',
        );
        setState(() {
          _isLoadingShared = false;
          _sharedError = '需要登录才能查看共享笔记';
        });
        return;
      }

      final uri = Uri.parse(baseUrl).replace(
        path: '/api/collab/me/sent',
      );

      // 提取 access_token（可能是 JSON 格式）
      final accessToken = _extractAccessToken(token);
      if (accessToken == null || accessToken.isEmpty) {
        throw Exception('无法读取登录凭证');
      }

      final response = await http.get(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $accessToken',
        },
      ).timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          throw Exception('请求超时，请稍后重试');
        },
      );

      if (response.statusCode == 404) {
        // 后端返回 404（例如订阅信息不存在），默认展示空列表，不提示错误
        if (!mounted) {
          return;
        }
        setState(() {
          _sharedNotes = const [];
          _isLoadingShared = false;
          _sharedError = null;
        });
        return;
      }

      if (response.statusCode != 200) {
        final body = response.body;
        String message = '加载失败：HTTP ${response.statusCode}';
        if (body.isNotEmpty) {
          try {
            final decoded = jsonDecode(body);
            if (decoded is Map<String, dynamic>) {
              final serverMsg = decoded['message']?.toString();
              if (serverMsg != null && serverMsg.isNotEmpty) {
                message = serverMsg;
              }
            }
          } catch (e) {
            // ignore parse error
          }
        }
        throw Exception(message);
      }

      final decoded = jsonDecode(response.body);
      final views = _parseSharedNotesResponse(decoded);

      if (!mounted) {
        return;
      }

      setState(() {
        _sharedNotes = views;
        _isLoadingShared = false;
        _sharedError = null;
      });

      // 异步加载每个笔记的详细信息（包括标题）
      unawaited(_loadViewDetails(views));
    } catch (e) {
      Log.error('load shared pages exception: $e');
      if (!mounted) {
        return;
      }
      setState(() {
        _sharedNotes = const [];
        _isLoadingShared = false;
        // 默认失败展示空列表，不显示错误文案
        _sharedError = null;
      });
    }
  }

  /// 从 token 字段中提取 access_token
  /// 如果 token 是 JSON 格式，则解析并提取 access_token
  /// 否则直接返回 token
  String? _extractAccessToken(String token) {
    if (token.isEmpty) {
      return null;
    }

    final trimmedToken = token.trim();

    // 检查是否是 JSON 格式（以 { 开头）
    if (trimmedToken.startsWith('{')) {
      try {
        final tokenMap = jsonDecode(trimmedToken) as Map<String, dynamic>;
        final accessToken = tokenMap['access_token'] as String?;
        if (accessToken != null && accessToken.isNotEmpty) {
          Log.info('Extracted access_token from JSON token');
          return accessToken;
        } else {
          Log.error('access_token not found in JSON token');
          return null;
        }
      } catch (e) {
        Log.error('Failed to parse token as JSON: $e');
        return null;
      }
    }

    // 如果不是 JSON，直接返回 token
    return trimmedToken;
  }

  List<SharedCollabView> _parseSharedNotesResponse(dynamic decoded) {
    List<dynamic> items = const [];
    if (decoded is Map<String, dynamic>) {
      final code = decoded['code'];
      if (code is int && code != 0) {
        final message = decoded['message']?.toString() ?? '接口返回错误';
        throw Exception(message);
      }
      final data = decoded['data'];
      if (data is List<dynamic>) {
        items = data;
      } else if (data is Map<String, dynamic>) {
        final list = data['items'];
        if (list is List<dynamic>) {
          items = list;
        }
      }
    } else if (decoded is List<dynamic>) {
      items = decoded;
    } else {
      throw Exception('接口返回数据格式不正确');
    }

    final views = <SharedCollabView>[];
    for (final entry in items) {
      if (entry is! Map<String, dynamic>) {
        continue;
      }

      final sharedView = sharedCollabViewFromJson(entry);
      if (sharedView != null) {
        views.add(sharedView);
      }
    }

    views.sort(
      (a, b) => b.view.createTime.toInt() - a.view.createTime.toInt(),
    );
    return views;
  }

  /// 异步加载笔记的详细信息（包括标题）
  Future<void> _loadViewDetails(List<SharedCollabView> entries) async {
    if (entries.isEmpty || !mounted) {
      return;
    }

    final updatedViews = <SharedCollabView>[];
    bool hasUpdate = false;

    for (final entry in entries) {
      final view = entry.view;
      if (view.id.isEmpty) {
        updatedViews.add(entry);
        continue;
      }

      try {
        // 尝试通过 ViewBackendService 获取笔记详细信息
        final viewResult = await ViewBackendService.getView(view.id);
        viewResult.fold(
          (detailedView) {
            // 如果成功获取到详细信息，使用真实的标题
            if (detailedView.name.isNotEmpty) {
              updatedViews.add(
                entry.copyWith(
                  view: detailedView.deepCopy()..createTime = view.createTime,
                ),
              );
              hasUpdate = true;
            } else {
              // 如果标题为空，保持原视图
              updatedViews.add(entry);
            }
          },
          (error) {
            // 如果获取失败，保持原视图（使用临时标题）
            updatedViews.add(entry);
          },
        );
      } catch (e) {
        Log.error('Failed to load view details for ${view.id}: $e');
        updatedViews.add(entry);
      }
    }

    // 如果有更新，更新 UI
    if (hasUpdate && mounted) {
      setState(() {
        final details = {
          for (final entry in updatedViews) entry.view.id: entry,
        };
        _sharedNotes = _sharedNotes
            .map((entry) => details[entry.view.id] ?? entry)
            .toList();
      });
    }
  }

  Future<void> _loadPublishedViews() async {
    // 快速进入 / 本地用户不支持发布站点，这里直接展示空列表即可，不显示错误
    if (widget.userProfile.userAuthType != AuthTypePB.Server) {
      if (!mounted) return;
      setState(() {
        _publishedViews = const [];
        _isLoadingPublished = false;
        _loadError = null;
      });
      return;
    }

    setState(() {
      _isLoadingPublished = true;
      _loadError = null;
    });
    try {
      final revision = PublishRefresh.notifier.value;
      final currentId = context
          .read<UserWorkspaceBloc?>()
          ?.state
          .currentWorkspace
          ?.workspaceId;
      final String workspaceId;
      if (currentId == null || currentId.isEmpty) {
        final result = await UserBackendService.getCurrentWorkspace();
        workspaceId = result.fold((s) => s.id, (error) => throw error);
      } else {
        workspaceId = currentId;
      }
      if (workspaceId.isEmpty) throw FlowyError(msg: '未找到空间');
      await PublicationActivity.instance.restore(workspaceId);
      await ViewPublishService().refreshPublishedViews();
      final result = await FolderEventListPublishedViews().send();
      if (!mounted) return;
      setState(() {
        _workspaceId = workspaceId;
        _publishedViews = result.fold((s) => s.items, (error) {
          Log.error('load published views failed: $error');
          _loadError = error.msg;
          return const <PublishInfoViewPB>[];
        });
        _isLoadingPublished = false;
      });
      if (revision != PublishRefresh.notifier.value) _onPublishPing();
    } catch (e) {
      Log.error('load published views exception: $e');
      if (!mounted) return;
      setState(() {
        _publishedViews = const [];
        _isLoadingPublished = false;
        _loadError = '加载失败';
      });
    }
  }

  List<_Publication> _publications() {
    if (_workspaceId.isEmpty) return const [];
    final rows = <String, _Publication>{
      for (final item in _publishedViews)
        item.info.viewId: (
          viewId: item.info.viewId,
          title: item.view.name,
          publishName: item.info.publishName,
          timestamp: item.info.publishTimestampSec.toInt(),
          status: _PublicationStatus.published,
          reviewFailure: null,
        ),
    };
    for (final record in PublicationActivity.instance.records(_workspaceId)) {
      final live = record.reviewing ? null : rows[record.viewId];
      if (live != null && record.reviewFailure == null) continue;
      rows[record.viewId] = (
        viewId: record.viewId,
        title: live?.title ?? record.title,
        publishName: live?.publishName ?? record.publishName,
        timestamp: live?.timestamp ?? record.timestamp,
        status: record.reviewing
            ? _PublicationStatus.reviewing
            : live?.status ?? _PublicationStatus.revoked,
        reviewFailure: record.reviewDetails,
      );
    }
    return rows.values.toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
  }

  Widget _buildTable({List<_Publication>? publications}) {
    final shared = publications == null;
    final theme = AppFlowyTheme.of(context);
    final count = publications?.length ?? _sharedNotes.length;
    final isLoading = shared ? _isLoadingShared : _isLoadingPublished;
    final error = shared ? _sharedError : _loadError;
    final divider = Divider(
      height: 1,
      color: theme.textColorScheme.primary.withValues(alpha: 0.08),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
        return SingleChildScrollView(
          key: PageStorageKey(shared ? 'shared-table' : 'published-table'),
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: math.max(constraints.maxWidth, 576 * scale),
            height: constraints.maxHeight,
            child: Column(
              children: [
                divider,
                DefaultTextStyle(
                  style: theme.textStyle.body.enhanced(
                    color: theme.textColorScheme.secondary,
                  ),
                  child: shared
                      ? _tableRow(
                          title: const Text('文件标题名称'),
                          time: const Text('共享时间'),
                          access: const Text('访问权限'),
                          action: const Text('操作'),
                          minHeight: 36,
                        )
                      : _publicationRow(
                          title: const Text('文件标题名称'),
                          link: const Text('链接'),
                          status: const Text('状态'),
                          time: const Text('发布时间'),
                          action: const Text('操作'),
                          minHeight: 36,
                        ),
                ),
                divider,
                Expanded(
                  child: count == 0 || (shared && isLoading)
                      ? Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: SizedBox(
                            width: constraints.maxWidth,
                            child: Center(
                              child: isLoading
                                  ? const CircularProgressIndicator.adaptive()
                                  : Text(
                                      error ?? (shared ? '暂无共享内容' : '暂无发布'),
                                      textAlign: TextAlign.center,
                                      style: theme.textStyle.heading4.standard(
                                        color: error == null
                                            ? theme.textColorScheme.secondary
                                            : theme.textColorScheme.error,
                                      ),
                                    ),
                            ),
                          ),
                        )
                      : DefaultTextStyle(
                          style: theme.textStyle.heading4.standard(
                            color: theme.textColorScheme.primary,
                          ),
                          child: ListView.builder(
                            itemCount: count,
                            itemBuilder: (context, index) => Column(
                              children: [
                                if (shared)
                                  _buildSharedListItem(_sharedNotes[index])
                                else
                                  _buildPublishListItem(
                                    publications[index],
                                    constraints.maxWidth,
                                  ),
                                divider,
                              ],
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _tableRow({
    required Widget title,
    required Widget time,
    required Widget access,
    required Widget action,
    double minHeight = 46,
  }) {
    final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(0, 2, 4, 2),
        child: Row(
          children: [
            Expanded(flex: 12, child: title),
            const SizedBox(width: 12),
            Expanded(flex: 9, child: time),
            const SizedBox(width: 12),
            Expanded(flex: 8, child: access),
            const SizedBox(width: 12),
            SizedBox(
              width: 96 * scale,
              child: Align(
                alignment: AlignmentDirectional.centerEnd,
                child: action,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSharedListItem(SharedCollabView entry) {
    final view = entry.view;
    final title = view.name.isNotEmpty ? view.name : '无标题';
    final isStopping = _stoppingSharedViewIds.contains(view.id);
    final theme = AppFlowyTheme.of(context);

    return _tableRow(
      title: Tooltip(
        message: title,
        child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      time: Text(_formatTimestamp(view.createTime.toInt())),
      access: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Text('已共享'),
          TextButton(
            onPressed:
                isStopping ? null : () => _showInviteMembersDialog(entry),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFFF3800),
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: theme.textStyle.heading4.standard(
                weight: FontWeight.w500,
              ),
            ),
            child: const Text('查看成员'),
          ),
        ],
      ),
      action: _actionButton(
        isStopping ? '停止中…' : '停止共享',
        isStopping ? null : () => _stopSharing(entry),
      ),
    );
  }

  Widget _publicationRow({
    required Widget title,
    required Widget link,
    required Widget status,
    required Widget time,
    required Widget action,
    double minHeight = 45,
  }) {
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: Row(
        children: [
          Expanded(
            flex: 33,
            child: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: title,
            ),
          ),
          Expanded(
            flex: 30,
            child: Padding(
              padding: const EdgeInsets.only(right: 16),
              child: link,
            ),
          ),
          Expanded(flex: 12, child: status),
          Expanded(
            flex: 25,
            child: Row(
              children: [Expanded(child: time), action],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPublishListItem(_Publication item, double viewportWidth) {
    final theme = AppFlowyTheme.of(context);
    final colors = theme.textColorScheme;
    final name = item.title.isNotEmpty ? item.title : item.publishName;
    final title = name.isNotEmpty ? name : '无标题';
    final url = ShareConstants.buildPublishUrl(
      workspaceId: _workspaceId,
      viewId: item.viewId,
    );
    final failure = item.reviewFailure;
    final (label, color) = failure != null
        ? ('审核失败', colors.error)
        : switch (item.status) {
            _PublicationStatus.published => ('已发布', const Color(0xFFFF3800)),
            _PublicationStatus.revoked => ('已撤销', const Color(0xFF666666)),
            _PublicationStatus.reviewing => ('审核中', const Color(0xFF2883DE)),
          };
    final published = item.status == _PublicationStatus.published;
    final row = _publicationRow(
      title: Tooltip(
        message: title,
        child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      link: url.isEmpty
          ? const Text('—')
          : TextButton(
              onPressed: published ? () => _copyPublishUrl(url) : null,
              style: TextButton.styleFrom(
                alignment: Alignment.centerLeft,
                backgroundColor: theme.fillColorScheme.contentHover,
                foregroundColor: colors.secondary,
                disabledForegroundColor: colors.secondary,
                disabledBackgroundColor: theme.fillColorScheme.contentHover,
                textStyle: theme.textStyle.body.standard(),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                minimumSize: const Size(0, 26),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(5),
                ),
              ),
              child: Tooltip(
                message: published ? '复制链接：$url' : label,
                child: Text(url, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            ),
      status: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: AlignmentDirectional.centerStart,
        child: Text(label, maxLines: 1, style: TextStyle(color: color)),
      ),
      time: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(_formatTimestamp(item.timestamp), maxLines: 1),
      ),
      action: SizedBox(
        width: 32,
        height: 32,
        child: item.status == _PublicationStatus.reviewing
            ? null
            : _buildPublicationMenu(item, url, published: published),
      ),
    );
    if (failure == null) return row;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        row,
        SizedBox(
          width: viewportWidth,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              '审核原因：$failure',
              style: theme.textStyle.body.standard(color: colors.secondary),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPublicationMenu(
    _Publication item,
    String url, {
    required bool published,
  }) {
    final theme = AppFlowyTheme.of(context);
    final colors = theme.textColorScheme;
    final fills = theme.fillColorScheme;
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final width = 104.0 * math.max(1.0, textScale);
    const padding = 8.0;
    final enabled = !_pendingActions.contains(item.viewId) &&
        !PublicationActivity.instance.revoking(_workspaceId, item.viewId);
    final itemStyle = MenuItemButton.styleFrom(
      foregroundColor: colors.primary,
      disabledForegroundColor: colors.secondary,
      textStyle: theme.textStyle.body.enhanced(),
      minimumSize: Size(width - 2 * padding, 36),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      visualDensity: VisualDensity.standard,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
    ).copyWith(
      overlayColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.pressed)) {
          return fills.contentVisibleHover;
        }
        if (states.contains(WidgetState.hovered) ||
            states.contains(WidgetState.focused)) {
          return fills.contentHover;
        }
        return null;
      }),
    );

    return MenuAnchor(
      alignmentOffset: Offset(-width, 2),
      consumeOutsideTap: true,
      crossAxisUnconstrained: false,
      style: MenuStyle(
        alignment: AlignmentDirectional.bottomEnd,
        backgroundColor: WidgetStatePropertyAll(
          theme.surfaceColorScheme.primary,
        ),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shadowColor: const WidgetStatePropertyAll(Colors.black26),
        elevation: const WidgetStatePropertyAll(4),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(padding)),
        fixedSize: WidgetStatePropertyAll(Size.fromWidth(width)),
        visualDensity: VisualDensity.standard,
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
        side: WidgetStatePropertyAll(
          BorderSide(color: theme.borderColorScheme.primary, width: 0.5),
        ),
      ),
      menuChildren: [
        if (published) ...[
          MenuItemButton(
            autofocus: url.isNotEmpty,
            style: itemStyle,
            onPressed: url.isEmpty
                ? null
                : () => _runPublicationAction(
                      item,
                      _PublicationAction.open,
                      url,
                    ),
            child: const Text('打开', textAlign: TextAlign.center),
          ),
          const SizedBox(height: 2),
        ],
        MenuItemButton(
          autofocus: !published || url.isEmpty,
          style: itemStyle,
          onPressed: () => _runPublicationAction(
            item,
            published ? _PublicationAction.revoke : _PublicationAction.republish,
            url,
          ),
          child: Text(published ? '撤销' : '重新发布', textAlign: TextAlign.center),
        ),
      ],
      builder: (context, controller, child) => AFIconButton(
        tooltip: '更多操作',
        onPressed: enabled
            ? () => controller.isOpen ? controller.close() : controller.open()
            : null,
        style: IconButton.styleFrom(
          foregroundColor: colors.secondary,
          padding: EdgeInsets.zero,
          minimumSize: const Size(32, 32),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        icon: const Icon(Icons.more_horiz, size: 20),
      ),
    );
  }

  Widget _actionButton(String label, VoidCallback? onPressed) {
    final theme = AppFlowyTheme.of(context);
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: theme.textColorScheme.primary,
        side: BorderSide(
          color: theme.textColorScheme.primary.withValues(alpha: 0.14),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        minimumSize: const Size(0, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        textStyle: theme.textStyle.heading4.standard(),
      ),
      child: Text(label, maxLines: 1),
    );
  }

  String _formatTimestamp(int secondsSinceEpoch) => _dateFormat.format(
        DateTime.fromMillisecondsSinceEpoch(secondsSinceEpoch * 1000),
      );

  Future<void> _copyPublishUrl(String url) async {
    try {
      await Clipboard.setData(ClipboardData(text: url));
      if (mounted) showToastNotification(message: '已复制链接');
    } on PlatformException {
      if (mounted) {
        showToastNotification(message: '复制失败', type: ToastificationType.error);
      }
    }
  }

  Future<void> _runPublicationAction(
    _Publication item,
    _PublicationAction action,
    String url,
  ) async {
    if (action == _PublicationAction.open) {
      await afLaunchUrlString(url, context: context);
      return;
    }
    if (!_pendingActions.add(item.viewId)) return;
    setState(() {});
    final workspaceId = _workspaceId;
    try {
      if (action == _PublicationAction.revoke) {
        await PublicationActivity.instance.revoke(
          workspaceId: workspaceId,
          view: ViewPB(id: item.viewId, name: item.title),
          publishName: item.publishName,
          timestamp: item.timestamp,
        );
      } else {
        final result = await ViewBackendService.getView(item.viewId);
        final view = result.fold((view) => view, (error) => throw error);
        await PublicationActivity.instance.publish(
          workspaceId: workspaceId,
          view: view,
          publishName: item.publishName,
          selectedViewIds: const [],
        );
      }
    } catch (error) {
      if (!mounted) return;
      final reason = publicationError(error).msg;
      final fallback = action == _PublicationAction.revoke ? '撤销失败' : '重新发布失败';
      showToastNotification(
        message: reason.isEmpty ? fallback : reason,
        type: ToastificationType.error,
      );
    } finally {
      if (mounted) setState(() => _pendingActions.remove(item.viewId));
    }
  }

  Future<void> _stopSharing(SharedCollabView entry) async {
    if (!_stoppingSharedViewIds.add(entry.view.id)) return;
    setState(() {});
    try {
      final workspaceId = entry.ownerWorkspaceId.isNotEmpty
          ? entry.ownerWorkspaceId
          : entry.view.workspaceId;
      final baseUrl =
          getIt<AppFlowyCloudSharedEnv>().appflowyCloudConfig.base_url;
      final profileResult = await UserBackendService.getCurrentUserProfile();
      final accessToken = profileResult.fold(
        (profile) => _extractAccessToken(profile.token),
        (error) => throw Exception(error.msg),
      );
      if (workspaceId.isEmpty || baseUrl.isEmpty) {
        throw Exception('未找到笔记所属空间或服务器配置');
      }
      if (accessToken == null || accessToken.isEmpty) {
        throw Exception('请先登录');
      }

      await stopCollabSharing(
        Uri.parse(baseUrl).replace(
          path: '/api/workspace/$workspaceId/collab/${entry.view.id}/sharing',
        ),
        accessToken,
      );
      if (!mounted) return;
      setState(() {
        _sharedNotes = _sharedNotes
            .where((note) => note.view.id != entry.view.id)
            .toList();
      });
      ShareSectionRefreshNotifier.notify();
      showToastNotification(message: '已停止共享');
    } catch (e) {
      Log.error('stop sharing ${entry.view.id} failed: $e');
      if (mounted) {
        final reason = e is StopSharingFailure
            ? e.message
            : e.toString().replaceFirst(RegExp(r'^Exception: '), '');
        showToastNotification(
          message: '停止共享失败：$reason',
          type: ToastificationType.error,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _stoppingSharedViewIds.remove(entry.view.id));
      }
    }
  }

  Future<void> _showInviteMembersDialog(SharedCollabView entry) async {
    final view = entry.view;
    final workspaceState = context.read<UserWorkspaceBloc>().state;
    final workspace = workspaceState.currentWorkspace;
    final ownerWorkspaceId = entry.ownerWorkspaceId;

    if (ownerWorkspaceId.isEmpty && workspace == null) {
      showToastNotification(message: '未找到空间');
      return;
    }

    if (ownerWorkspaceId.isEmpty &&
        workspace?.workspaceType == WorkspaceTypePB.LocalW) {
      showToastNotification(message: '当前空间暂不支持共享权限管理');
      return;
    }

    await showDialog(
      context: context,
      builder: (dialogContext) {
        return BlocProvider(
          create: (_) => ShareTabBloc(
            repository: RustShareWithUserRepositoryImpl(),
            pageId: view.id,
            workspaceId: ownerWorkspaceId,
          )..add(ShareTabEvent.initialize()),
          child: CollaboratorsDialog(
            workspaceId: ownerWorkspaceId,
            pageId: view.id,
          ),
        );
      },
    );
  }
}
