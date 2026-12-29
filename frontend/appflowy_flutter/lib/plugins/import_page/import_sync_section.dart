import 'dart:async';

import 'package:appflowy/plugins/knowledge_base/knowledge_base_data_source_editor.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';

import 'import_page_widgets.dart';

enum _Provider {
  feishu(
    '飞书',
    'Feishu',
    '同步飞书 Wiki 文档到「私有」',
    'Sync Feishu Wiki documents to Private',
  ),
  notion(
    'Notion',
    'Notion',
    '同步选中的 Notion 页面到「私有」',
    'Sync selected Notion pages to Private',
  ),
  yuque(
    '语雀',
    'Yuque',
    '同步语雀知识库文档到「私有」',
    'Sync Yuque documents to Private',
  ),
  gitlab(
    'GitLab',
    'GitLab',
    '同步 GitLab 项目的 Markdown、TXT 文件',
    'Sync GitLab Markdown and TXT files to Private',
  );

  const _Provider(this.zh, this.en, this.descriptionZh, this.descriptionEn);

  final String zh;
  final String en;
  final String descriptionZh;
  final String descriptionEn;

  String label(BuildContext context) => kbText(context, zh, en);

  String get guide => switch (this) {
        feishu =>
          'https://open.feishu.cn/document/home/introduction-to-custom-app-development/self-built-application-development-process',
        notion =>
          'https://www.notion.com/help/create-integrations-with-the-notion-api',
        yuque => 'https://www.yuque.com/settings/tokens',
        gitlab =>
          'https://docs.gitlab.com/user/profile/personal_access_tokens/',
      };

  Widget logo(BuildContext context, double size) {
    final suffix =
        Theme.of(context).brightness == Brightness.dark ? '_dark' : '';
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Image.asset(
        'assets/images/icons/sync_$name$suffix.png',
        semanticLabel: zh,
        width: size,
        height: size,
        fit: BoxFit.contain,
      ),
    );
  }
}

final importSyncProviders =
    Set.unmodifiable(_Provider.values.map((p) => p.name));

String? _syncStatus(Map<String, dynamic> source) =>
    source['note_sync']?['status'] as String?;

class ImportSyncSection extends StatefulWidget {
  const ImportSyncSection({
    super.key,
    required this.workspaceId,
    required this.service,
    this.base,
    this.onChanged,
    this.otherConnectors = const [],
    this.onEditLegacy,
  });

  final String? workspaceId;
  final KnowledgeBaseService? service;
  final KnowledgeBase? base;
  final VoidCallback? onChanged;
  final List<PopupMenuEntry<VoidCallback>> otherConnectors;
  final void Function(Map<String, dynamic>, Map<String, dynamic>?)?
      onEditLegacy;

  @override
  State<ImportSyncSection> createState() => _ImportSyncSectionState();
}

class _ImportSyncSectionState extends State<ImportSyncSection> {
  List<Map<String, dynamic>>? _connections;
  Object? _error;
  bool _loading = false;
  bool _working = false;
  bool _usingLegacy = false;
  _Provider? _testingProvider;
  final _checkErrors = <Object?, String>{};
  Timer? _poll;

  KnowledgeBaseService get _service => widget.service!;
  bool get _available => widget.service != null && widget.workspaceId != null;
  bool get _current => mounted && (ModalRoute.of(context)?.isCurrent ?? true);

  @override
  void initState() {
    super.initState();
    if (!_available) return;
    unawaited(_load());
    _poll = Timer.periodic(const Duration(seconds: 5), (timer) {
      if (_current &&
          !_working &&
          _error == null &&
          _connections?.any(
                (item) =>
                    _syncStatus(item) == 'running' ||
                    (timer.tick % 12 == 0 &&
                        (item['sync_interval_minutes'] != null ||
                            (item['sync_schedule'] as String?)?.isNotEmpty ==
                                true)),
              ) ==
              true) {
        unawaited(_load());
      }
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<Map<String, dynamic>> _call(String operation, {Object? sourceId}) =>
      _service.post(
          _usingLegacy
              ? 'data_source'
              : widget.base == null
                  ? 'workspace_sync'
                  : 'base_sync',
          {
            if (widget.base case final base?)
              ...base.target
            else
              'workspace_id': widget.workspaceId,
            'operation':
                _usingLegacy && operation == 'note_sync' ? 'sync' : operation,
            if (sourceId != null) 'source_id': sourceId,
          });

  Map<String, dynamic> _legacyStatus(Object? value, {Object? lastSync}) {
    final log = value as Map<String, dynamic>?;
    return {
      'status': log?['status'] ?? (lastSync == null ? 'idle' : 'success'),
      if ((log?['finished_at'] ?? lastSync) case final stamp?)
        'finished_at': stamp,
      'deleted': log?['items_deleted'],
    };
  }

  Future<Map<String, dynamic>> _list() async {
    try {
      return await _call('list');
    } on KnowledgeBaseException catch (error) {
      if (error.status != 404 ||
          error.action != 'base_sync' ||
          widget.onEditLegacy == null) {
        rethrow;
      }
      final result = await _service.post('data_source', {
        ...widget.base!.target,
        'operation': 'list',
      });
      _usingLegacy = true;
      return result;
    }
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final result = await _list();
      if (!mounted) return;
      final sources = (result['sources'] as List).cast<Map<String, dynamic>>();
      final previous = {
        for (final item in _connections ?? <Map<String, dynamic>>[])
          item['id']: item['note_sync'],
      };
      setState(() {
        _connections = [
          for (final item in sources)
            if (_usingLegacy)
              {
                ...item,
                'note_sync': _legacyStatus(
                  item['latest_sync_log'],
                  lastSync: item['last_sync_at'],
                ),
              }
            else if (_syncStatus(item) == 'running' &&
                previous[item['id']]?['finished_at'] != null)
              {
                ...item,
                'note_sync': {
                  ...(item['note_sync'] as Map<String, dynamic>),
                  'finished_at': previous[item['id']]['finished_at'],
                },
              }
            else
              item,
        ];
        _error = null;
      });
      if (widget.onChanged != null &&
          _connections!.any((item) =>
              _syncStatus(item) != null &&
              _syncStatus(item) != 'running' &&
              (previous[item['id']]?['status'] != _syncStatus(item) ||
                  previous[item['id']]?['finished_at'] !=
                      item['note_sync']?['finished_at']))) {
        widget.onChanged?.call();
      }
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<T?> _choose<T>(
    String title,
    List<T> options,
    String Function(T) label,
  ) {
    if (options.length <= 1) return Future.value(options.firstOrNull);
    return showDialog<T>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(title),
        children: [
          for (final option in options)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, option),
              child: Text(label(option)),
            ),
        ],
      ),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_working || _loading) return;
    setState(() => _working = true);
    try {
      await action();
    } catch (error) {
      if (mounted && _current) _notice(kbError(context, error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  void _notice(String message) => ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );

  Future<void> _edit(String type, {Map<String, dynamic>? source}) async {
    final result = await _call('types');
    if (!mounted || !_current) return;
    final types = (result['types'] as List).cast<Map<String, dynamic>>();
    final definition =
        types.where((definition) => definition['type'] == type).firstOrNull;
    if (definition == null) {
      _notice(
        kbText(
          context,
          '当前服务未启用此连接器。',
          'This connector is unavailable on the server.',
        ),
      );
      return;
    }
    if (_usingLegacy) {
      widget.onEditLegacy!(definition, source);
      return;
    }
    final provider = _Provider.values.byName(type);
    var changed = false;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.60),
      builder: (context) {
        final theme = Theme.of(context);
        final dark = theme.brightness == Brightness.dark;
        return Dialog(
          backgroundColor: dark ? theme.colorScheme.surface : Colors.white,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.all(16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(26),
            side: BorderSide(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.10),
            ),
          ),
          child: SizedBox(
            width: 686,
            height: 686,
            child: KnowledgeBaseDataSourceEditor(
              workspaceId: widget.base == null ? widget.workspaceId : null,
              base: widget.base,
              workspaceLogo: provider.logo(context, 44),
              workspaceGuide: Uri.parse(provider.guide),
              service: _service,
              definition: definition,
              source: source,
              onBack: () => Navigator.pop(context),
              onChanged: () => changed = true,
            ),
          ),
        );
      },
    );
    if (mounted && changed) {
      widget.onChanged?.call();
      if (source != null) {
        setState(() => _checkErrors.remove(source['id']));
      }
      await _load();
    }
  }

  Future<void> _manage(List<Map<String, dynamic>> options, String operation) =>
      _run(() async {
        final source = await _choose(
          kbText(context, '选择连接', 'Choose a connection'),
          options,
          (item) => item['name'] as String,
        );
        if (!mounted || !_current || source == null) return;
        if (operation == 'edit') {
          await _edit(source['type'] as String, source: source);
          return;
        }
        if (operation == 'validate') {
          final id = source['id'];
          setState(() {
            _testingProvider =
                _Provider.values.byName(source['type'] as String);
            _checkErrors.remove(id);
          });
          try {
            await _call('validate', sourceId: id);
          } catch (error) {
            if (mounted) {
              setState(() {
                _checkErrors[id] = kbError(context, error);
              });
            }
          } finally {
            if (mounted) setState(() => _testingProvider = null);
          }
          return;
        }
        if (operation == 'delete') {
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: Text(kbText(context, '断开此连接？', 'Disconnect this source?')),
              content: Text(
                kbText(
                  context,
                  widget.base == null
                      ? '已同步的页面会保留在「私有」。'
                      : '已同步的文档会保留在「${widget.base!.name}」。',
                  widget.base == null
                      ? 'Synced pages will remain in Private.'
                      : 'Synced documents will remain in ${widget.base!.name}.',
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: Text(kbText(context, '取消', 'Cancel')),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(kbText(context, '断开连接', 'Disconnect')),
                ),
              ],
            ),
          );
          if (!_current || confirmed != true) return;
        }
        final result = await _call(operation, sourceId: source['id']);
        if (!mounted) return;
        setState(() {
          _connections = [
            for (final item in _connections!)
              if (item != source)
                item
              else if (operation == 'note_sync')
                {
                  ...source,
                  'note_sync': {
                    if (source['note_sync']?['finished_at'] case final stamp?)
                      'finished_at': stamp,
                    ...(_usingLegacy ? _legacyStatus(result['log']) : result),
                  },
                },
          ];
          if (operation == 'delete') {
            _checkErrors.remove(source['id']);
          }
        });
        widget.onChanged?.call();
      });

  @override
  Widget build(BuildContext context) {
    final initialized = _connections != null;
    final actionable = initialized && _error == null && !_working && !_loading;
    final additional = widget.base == null
        ? const <_Provider>[]
        : _Provider.values
            .where((provider) =>
                _connections?.any(
                  (item) => item['type'] == provider.name,
                ) ==
                true)
            .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          kbText(context, '连接外部应用', 'Connect external apps'),
          style: const TextStyle(
            fontSize: 14,
            height: 1.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 12),
        if (!_available)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              kbText(
                context,
                '请打开云端工作空间后使用同步。',
                'Open a cloud workspace to sync notes.',
              ),
            ),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(kbError(context, _error)),
                TextButton(
                  onPressed: _loading || _working ? null : () => _load(),
                  child: Text(kbText(context, '重试', 'Retry')),
                ),
              ],
            ),
          ),
        if (_usingLegacy && _error == null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(kbText(
              context,
              '当前服务使用旧版同步设置。更新服务后可使用新版向导。',
              'This server uses classic sync settings. Update it to use the new setup wizard.',
            )),
          ),
        ImportCardGrid(
          fitPane: widget.base != null,
          cards: [
            for (final provider in _Provider.values)
              _buildCard(provider, actionable: actionable),
          ],
        ),
        if (additional.isNotEmpty || widget.otherConnectors.isNotEmpty)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: AFPopupMenuButton<VoidCallback>(
              tooltip: kbText(context, '添加其他连接', 'Add another connection'),
              icon: const Icon(Icons.add_link, size: 19),
              enabled: actionable || widget.otherConnectors.isNotEmpty,
              onSelected: (open) => open(),
              itemBuilder: (context) => [
                for (final provider in additional)
                  PopupMenuItem(
                    enabled: actionable,
                    value: () => _run(() => _edit(provider.name)),
                    child: Text(provider.label(context)),
                  ),
                ...widget.otherConnectors,
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildCard(_Provider provider, {required bool actionable}) {
    final options = (_connections ?? const <Map<String, dynamic>>[])
        .where((item) => item['type'] == provider.name)
        .toList();
    final idle =
        options.where((item) => _syncStatus(item) != 'running').toList();
    final testable = options
        .where((item) => item['credentials_configured'] == true)
        .toList();
    return _SyncCard(
      key: ValueKey('sync-${provider.name}'),
      provider: provider,
      base: widget.base,
      connections: options,
      loading: _connections == null && _loading,
      unknown: _error != null,
      failedChecks:
          options.where((item) => _checkErrors.containsKey(item['id'])).length,
      testing: _testingProvider == provider,
      checkError:
          options.length == 1 ? _checkErrors[options.single['id']] : null,
      onTest: actionable && testable.isNotEmpty
          ? () => _manage(testable, 'validate')
          : null,
      onConnect: options.isEmpty && actionable
          ? () => _run(() => _edit(provider.name))
          : null,
      onSync: actionable && idle.isNotEmpty
          ? () => _manage(idle, 'note_sync')
          : null,
      onEdit:
          actionable && idle.isNotEmpty ? () => _manage(idle, 'edit') : null,
      onDisconnect:
          actionable && idle.isNotEmpty ? () => _manage(idle, 'delete') : null,
    );
  }
}

class _SyncCard extends StatelessWidget {
  const _SyncCard({
    super.key,
    required this.provider,
    required this.base,
    required this.connections,
    required this.loading,
    required this.unknown,
    required this.failedChecks,
    required this.testing,
    required this.checkError,
    this.onTest,
    this.onConnect,
    this.onSync,
    this.onEdit,
    this.onDisconnect,
  });

  final _Provider provider;
  final KnowledgeBase? base;
  final List<Map<String, dynamic>> connections;
  final bool loading;
  final bool unknown;
  final int failedChecks;
  final bool testing;
  final String? checkError;
  final VoidCallback? onTest;
  final VoidCallback? onConnect;
  final VoidCallback? onSync;
  final VoidCallback? onEdit;
  final VoidCallback? onDisconnect;

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _header(context),
          const SizedBox(height: 12),
          Wrap(
            spacing: 14,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: _status(context),
          ),
        ],
      ),
    );
    final card = ImportCard(minHeight: 136, onTap: onConnect, child: content);
    if (onDisconnect != null) {
      void menu() => _showCardMenu(context);
      return Semantics(
        customSemanticsActions: {
          CustomSemanticsAction(label: kbText(context, '断开连接', 'Disconnect')):
              onDisconnect!,
        },
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.contextMenu): menu,
            const SingleActivator(LogicalKeyboardKey.f10, shift: true): menu,
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onSecondaryTapDown: (details) =>
                _showCardMenu(context, details.globalPosition),
            onLongPressStart: (details) =>
                _showCardMenu(context, details.globalPosition),
            child: card,
          ),
        ),
      );
    }
    return onConnect == null
        ? card
        : Tooltip(
            message: kbText(
              context,
              '连接${provider.zh}',
              'Connect ${provider.en}',
            ),
            child: card,
          );
  }

  Future<void> _showCardMenu(BuildContext context, [Offset? pointer]) async {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final card = context.findRenderObject()! as RenderBox;
    final position =
        pointer ?? card.localToGlobal(card.size.topRight(Offset.zero));
    final anchor = overlay.globalToLocal(position);
    final disconnect = await showMenu<bool>(
      context: context,
      position: RelativeRect.fromSize(anchor & Size.zero, overlay.size),
      items: [
        PopupMenuItem(
          value: true,
          child: Text(kbText(context, '断开连接', 'Disconnect')),
        ),
      ],
    );
    if (disconnect == true && context.mounted) onDisconnect?.call();
  }

  Widget _header(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final identity = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        provider.logo(context, 48),
        const SizedBox(width: 18),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                provider.label(context),
                style: const TextStyle(
                  fontSize: 18,
                  height: 1.3,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                kbText(
                  context,
                  base == null
                      ? provider.descriptionZh
                      : provider == _Provider.gitlab
                          ? '${provider.descriptionZh}到「${base!.name}」'
                          : provider.descriptionZh
                              .replaceFirst('私有', base!.name),
                  base == null
                      ? provider.descriptionEn
                      : '${provider.descriptionEn.split(' to Private').first} to ${base!.name}',
                ),
                style: TextStyle(
                  fontSize: 14,
                  height: 1.4,
                  color: colors.onSurface.withValues(alpha: 0.68),
                ),
              ),
            ],
          ),
        ),
        if (onConnect != null) ...[
          const SizedBox(width: 8),
          Icon(Icons.chevron_right, size: 18, color: colors.onSurfaceVariant),
        ],
      ],
    );
    if (connections.isEmpty) {
      return identity;
    }
    final actions = Row(
      spacing: 8,
      mainAxisSize: MainAxisSize.min,
      children: [
        _action(
          context,
          Icons.sync,
          kbText(context, '立即同步', 'Sync now'),
          onSync,
        ),
        _action(
          context,
          Icons.edit_outlined,
          kbText(context, '编辑连接', 'Edit connection'),
          onEdit,
        ),
        _action(
          context,
          Icons.link,
          kbText(context, '测试联通性', 'Test connectivity'),
          onTest,
          background: true,
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 340 ||
            MediaQuery.textScalerOf(context).scale(12) > 16) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [identity, const SizedBox(height: 4), actions],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: identity),
            actions,
          ],
        );
      },
    );
  }

  Widget _action(
    BuildContext context,
    IconData icon,
    String label,
    VoidCallback? action, {
    bool background = false,
  }) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurface;
    return Material(
      color: background ? color.withValues(alpha: 0.045) : Colors.transparent,
      borderRadius: BorderRadius.circular(6),
      clipBehavior: Clip.antiAlias,
      child: AFIconButton(
        tooltip: label,
        onPressed: action,
        icon: Icon(icon),
        iconSize: 17,
        color: color.withValues(alpha: 0.8),
        disabledColor: color.withValues(alpha: 0.3),
        hoverColor: color.withValues(alpha: 0.08),
        focusColor: color.withValues(alpha: 0.16),
        highlightColor: color.withValues(alpha: 0.12),
        splashColor: Colors.transparent,
        splashRadius: 13,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 26, height: 26),
        visualDensity: VisualDensity.standard,
      ),
    );
  }

  List<Widget> _status(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (loading) return [_SyncPill(kbText(context, '正在读取', 'Loading'))];
    if (unknown) {
      return [_SyncPill(kbText(context, '状态未知', 'Status unavailable'))];
    }
    if (connections.isEmpty) {
      return [
        _SyncPill(kbText(context, '未连接', 'Not connected'), dot: colors.outline),
      ];
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final green = dark ? const Color(0xFFA1DABD) : const Color(0xFF286249);
    final singleFailed = connections.length == 1 && failedChecks > 0;
    final connected = testing
        ? kbText(context, '正在测试连接…', 'Testing connection…')
        : singleFailed
            ? kbText(context, '连接失败', 'Connection failed')
            : connections.length == 1
                ? kbText(context, '已连接', 'Connected')
                : kbText(
                    context,
                    '已连接 ${connections.length} 项',
                    '${connections.length} connections',
                  );
    final running = connections.any((item) => _syncStatus(item) == 'running');
    final source = connections.length == 1 ? connections.single : null;
    final status = source == null ? null : _syncStatus(source);
    final last = source?['note_sync']?['finished_at'] as String?;
    final stamp = last == null ? null : DateTime.tryParse(last)?.toLocal();
    final (label, tint) = switch ((running, status)) {
      (true, _) => (
          kbText(context, '同步中', 'Syncing'),
          dark ? const Color(0xFFFFB084) : const Color(0xFFAD3B14)
        ),
      (_, 'canceled') => (
          kbText(context, '已取消', 'Canceled'),
          colors.onSurfaceVariant
        ),
      (_, 'failed') => (kbText(context, '同步失败', 'Failed'), colors.error),
      (_, 'success') => (kbText(context, '成功', 'Succeeded'), green),
      (_, 'partial') => (
          kbText(context, '部分完成', 'Partial'),
          colors.onSurfaceVariant
        ),
      (_, null || 'idle') => (kbText(context, '未同步', 'Not synced'), null),
      _ => (null, null),
    };
    final connectionTint = testing
        ? colors.onSurface
        : singleFailed
            ? (dark ? const Color(0xFFFF9B95) : const Color(0xFFB42318))
            : green;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final indicator = _SyncPill(
      connected,
      key: ValueKey(connected),
      tint: connectionTint,
      fill: connectionTint.withValues(alpha: testing ? 0.08 : 0.18),
      dot: !testing && !singleFailed
          ? (dark ? green : const Color(0xFF56AA80))
          : null,
      leading: testing
          ? reduceMotion
              ? Icon(Icons.more_horiz, size: 12, color: connectionTint)
              : SizedBox.square(
                  dimension: 11,
                  child: CircularProgressIndicator(
                    key: const ValueKey('sync-connection-spinner'),
                    strokeWidth: 1.6,
                    color: connectionTint,
                  ),
                )
          : singleFailed
              ? Icon(Icons.error_outline, size: 12, color: connectionTint)
              : null,
    );
    return [
      Semantics(
        liveRegion: true,
        child: Tooltip(
          message: !testing ? (checkError ?? '') : '',
          child: AnimatedSwitcher(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 180),
            layoutBuilder: (current, _) => current ?? const SizedBox.shrink(),
            child: indicator,
          ),
        ),
      ),
      if (!singleFailed && failedChecks > 0)
        _SyncPill(
          kbText(
            context,
            '$failedChecks 项连接测试失败',
            '$failedChecks connection tests failed',
          ),
          tint: colors.error,
        ),
      if (source != null)
        _SyncPill(
          switch ((source['sync_interval_minutes'], source['sync_schedule'])) {
            (30, _) => kbText(context, '每 30 分钟', 'Every 30 minutes'),
            (60, _) => kbText(context, '每 1 小时', 'Every hour'),
            (360, _) => kbText(context, '每 6 小时', 'Every 6 hours'),
            (720, _) => kbText(context, '每 12 小时', 'Every 12 hours'),
            (1440, _) => kbText(context, '每天（24 小时）', 'Every 24 hours'),
            (_, final String schedule)
                when schedule.isNotEmpty && source['status'] == 'paused' =>
              kbText(context, '定时同步已暂停', 'Scheduled sync paused'),
            (_, final String schedule) when schedule.isNotEmpty =>
              kbText(context, '定时同步', 'Scheduled sync'),
            _ => kbText(context, '手动同步', 'Manual sync'),
          },
          suffix: label,
          suffixTint: tint,
        )
      else if (running)
        _SyncPill(label!, tint: tint),
      if (source?['note_sync']?['deleted'] case final int deleted
          when deleted > 0)
        _SyncPill(
          base == null
              ? kbText(context, '$deleted 篇移到回收站', '$deleted moved to Trash')
              : kbText(context, '已删除 $deleted 项', '$deleted deleted'),
        ),
      if (source?['note_sync']?['failed'] case final int failed when failed > 0)
        TextButton(
          onPressed: () => _showIssues(context, source!['note_sync']),
          style: TextButton.styleFrom(foregroundColor: colors.error),
          child: Text(
            kbText(
              context,
              '$failed 项未完成 · 查看详情',
              '$failed incomplete · View details',
            ),
          ),
        ),
      if (source != null)
        _SyncPill(
          stamp == null
              ? kbText(context, '最近同步：—', 'Last sync: —')
              : _lastSync(context, stamp),
          outlined: true,
        ),
    ];
  }

  void _showIssues(BuildContext context, Map<String, dynamic> result) {
    final issues = (result['issues'] as List?) ?? const [];
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(kbText(context, '上次同步详情', 'Last sync details')),
        scrollable: true,
        content: issues.isEmpty
            ? Text(
                kbText(
                  context,
                  '上次同步没有记录具体页面。请点击「立即同步」重试。',
                  'The last sync did not record which pages were affected. Use Sync now to retry.',
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final issue in issues)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: '${issue['title']}\n',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            TextSpan(
                              text: _issueReason(context, issue['reason']),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(kbText(context, '关闭', 'Close')),
          ),
        ],
      ),
    );
  }

  String _issueReason(BuildContext context, Object? reason) {
    final (zh, en) = switch (reason) {
      'local_edit' => (
          '小马笔记中的内容已修改，为保留改动，未覆盖这篇笔记。',
          'The note was edited in PonyNotes. Your edits were kept.'
        ),
      'in_trash' => (
          '笔记在回收站。要继续同步，请先恢复。',
          'The note is in Trash. Restore it to resume syncing.'
        ),
      'moved' => (
          '笔记已移出「私有」顶层。移回后可重试。',
          'The note was moved. Return it to the top level of Private and retry.'
        ),
      'scope_unavailable' => (
          '无法确认同步范围，请检查连接后重试。',
          'Could not verify the sync scope. Check the connection and retry.'
        ),
      'parent_unavailable' => (
          '无法确定或同步父页面。请检查 Notion 页面权限后重试。',
          'The parent page could not be located or synced. Check Notion page access and retry.'
        ),
      'delete_failed' => (
          '无法删除知识库文档，请重试。',
          'Could not delete the knowledge base document. Try syncing again.'
        ),
      'read_failed' => (
          '无法读取来源内容，请重试。',
          'Could not read the source content. Try syncing again.'
        ),
      'trash_failed' => (
          '无法将笔记移到回收站，请重试。',
          'Could not move the note to Trash. Try syncing again.'
        ),
      _ when base != null => (
          '无法保存到知识库，请重试。',
          'Could not save to the knowledge base. Try syncing again.'
        ),
      _ => ('无法保存笔记，请重试。', 'Could not save the note. Try syncing again.'),
    };
    return kbText(context, zh, en);
  }

  String _lastSync(BuildContext context, DateTime stamp) {
    final formats = MaterialLocalizations.of(context);
    final day = DateUtils.isSameDay(DateTime.now(), stamp)
        ? kbText(context, '今天', 'Today')
        : formats.formatShortDate(stamp);
    final time = formats.formatTimeOfDay(
      TimeOfDay.fromDateTime(stamp),
      alwaysUse24HourFormat:
          Localizations.localeOf(context).languageCode == 'zh' ||
              MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return kbText(context, '最近同步：$day $time', 'Last sync: $day $time');
  }
}

class _SyncPill extends StatelessWidget {
  const _SyncPill(
    this.label, {
    super.key,
    this.tint,
    this.dot,
    this.leading,
    this.fill,
    this.outlined = false,
    this.suffix,
    this.suffixTint,
  });

  final String label;
  final Color? tint;
  final Color? dot;
  final Widget? leading;
  final Color? fill;
  final bool outlined;
  final String? suffix;
  final Color? suffixTint;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: fill ??
            (outlined ? null : colors.onSurface.withValues(alpha: 0.042)),
        border: outlined
            ? Border.all(color: colors.onSurface.withValues(alpha: 0.06))
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: 5)],
          if (dot != null) ...[
            Icon(Icons.circle, size: 6, color: dot),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text.rich(
              TextSpan(
                text: label,
                children: [
                  if (suffix != null)
                    TextSpan(
                      text: ' · $suffix',
                      style: TextStyle(color: suffixTint),
                    ),
                ],
              ),
              style: TextStyle(
                fontSize: 12,
                height: 1.25,
                fontWeight: FontWeight.w500,
                color: tint ?? colors.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
