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
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/user/application/user_service.dart';
import 'package:appflowy/workspace/application/view/view_publish_service.dart';
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:appflowy/workspace/presentation/panels/publish_notifier.dart';
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:protobuf/protobuf.dart' show GeneratedMessageGenericExtensions;

import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy_backend/log.dart';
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

class _SettingsSharingViewState extends State<SettingsSharingView> {
  static final _dateFormat = DateFormat('yyyy-MM-dd HH:mm');

  // 发布内容状态
  List<PublishInfoViewPB> _publishedViews = const [];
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
    return DefaultTabController(
      length: 2,
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(14, 18, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '共享发布',
              style: theme.textStyle.title
                  .enhanced(color: colors.primary)
                  .copyWith(fontSize: 18, height: 22 / 18),
            ),
            const SizedBox(height: 2),
            Text(
              '在这里管理您共享的笔记和发布的笔记',
              style: theme.textStyle.caption.standard(color: colors.secondary),
            ),
            const SizedBox(height: 14),
            TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              padding: const EdgeInsetsDirectional.only(start: 6),
              labelColor: colors.primary,
              unselectedLabelColor: colors.secondary,
              labelStyle: theme.textStyle.caption.enhanced(),
              unselectedLabelStyle: theme.textStyle.caption.standard(),
              labelPadding: const EdgeInsets.symmetric(horizontal: 9),
              dividerHeight: 0,
              indicatorSize: TabBarIndicatorSize.tab,
              indicator: BoxDecoration(
                color: theme.fillColorScheme.contentHover,
                borderRadius: BorderRadius.circular(6),
              ),
              tabs: const [
                Tab(height: 24, text: '共享'),
                Tab(height: 24, text: '发布'),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: TabBarView(
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  _buildTable(shared: true),
                  _buildTable(shared: false),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _onPublishPing() {
    if (_isLoadingPublished) {
      return;
    }
    _loadPublishedViews();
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
      // 与 SidebarPublishButton 保持一致的刷新逻辑
      await ViewPublishService().refreshPublishedViews();
      final result = await FolderEventListPublishedViews().send();
      final items = result.fold((s) {
        final views = List<PublishInfoViewPB>.from(s.items);
        // 按发布时间倒序
        views.sort(
          (a, b) =>
              b.info.publishTimestampSec.toInt() -
              a.info.publishTimestampSec.toInt(),
        );
        return views;
      }, (f) {
        Log.error('load published views failed: $f');
        _loadError = f.msg;
        return <PublishInfoViewPB>[];
      });
      if (!mounted) return;
      setState(() {
        _publishedViews = items;
        _isLoadingPublished = false;
      });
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

  Widget _buildTable({required bool shared}) {
    final theme = AppFlowyTheme.of(context);
    final count = shared ? _sharedNotes.length : _publishedViews.length;
    final isLoading = shared ? _isLoadingShared : _isLoadingPublished;
    final error = shared ? _sharedError : _loadError;
    final divider = Divider(
      height: 1,
      color: theme.textColorScheme.primary.withValues(alpha: 0.08),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
        return SingleChildScrollView(
          key: PageStorageKey(shared ? 'shared-table' : 'published-table'),
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: math.max(constraints.maxWidth, 500 * scale),
            height: constraints.maxHeight,
            child: Column(
              children: [
                divider,
                DefaultTextStyle(
                  style: theme.textStyle.caption
                      .standard(color: theme.textColorScheme.secondary)
                      .copyWith(fontSize: 11),
                  child: _tableRow(
                    title: const Text('文件标题名称'),
                    time: Text(shared ? '共享时间' : '发布时间'),
                    access: const Text('访问权限'),
                    action: const Text('操作'),
                    minHeight: 26,
                  ),
                ),
                divider,
                Expanded(
                  child: count == 0 || isLoading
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
                                      style: theme.textStyle.body.standard(
                                        color: error == null
                                            ? theme.textColorScheme.secondary
                                            : theme.textColorScheme.error,
                                      ),
                                    ),
                            ),
                          ),
                        )
                      : DefaultTextStyle(
                          style: theme.textStyle.body
                              .standard(
                                color: theme.textColorScheme.primary,
                              )
                              .copyWith(fontSize: 12),
                          child: ListView.builder(
                            itemCount: count,
                            itemBuilder: (context, index) => Column(
                              children: [
                                if (shared)
                                  _buildSharedListItem(_sharedNotes[index])
                                else
                                  _buildPublishListItem(_publishedViews[index]),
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
    double minHeight = 31,
  }) {
    final scale = MediaQuery.textScalerOf(context).scale(13) / 13;
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(0, 2, 4, 2),
        child: Row(
          children: [
            Expanded(flex: 12, child: title),
            const SizedBox(width: 12),
            Expanded(flex: 8, child: time),
            const SizedBox(width: 12),
            Expanded(flex: 5, child: access),
            const SizedBox(width: 12),
            SizedBox(
              width: 76 * scale,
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
              minimumSize: const Size(0, 27),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              textStyle: theme.textStyle.caption.enhanced(),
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

  Widget _buildPublishListItem(PublishInfoViewPB item) {
    final name =
        item.view.name.isNotEmpty ? item.view.name : item.info.publishName;
    final title = name.isNotEmpty ? name : '无标题';

    return _tableRow(
      title: Tooltip(
        message: title,
        child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      time: Text(_formatTimestamp(item.info.publishTimestampSec.toInt())),
      access: const Text('公开访问'),
      action: _actionButton('打开网址', () => _openPublishUrl(item)),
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
        minimumSize: const Size(0, 27),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        textStyle: theme.textStyle.caption.standard(),
      ),
      child: Text(label, maxLines: 1),
    );
  }

  String _formatTimestamp(int secondsSinceEpoch) => _dateFormat.format(
        DateTime.fromMillisecondsSinceEpoch(secondsSinceEpoch * 1000),
      );

  Future<void> _openPublishUrl(PublishInfoViewPB item) async {
    final workspaceId =
        context.read<UserWorkspaceBloc>().state.currentWorkspace?.workspaceId ??
            '';
    await afLaunchUrlString(
      ShareConstants.buildPublishUrl(
        workspaceId: workspaceId,
        viewId: item.info.viewId,
      ),
    );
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
