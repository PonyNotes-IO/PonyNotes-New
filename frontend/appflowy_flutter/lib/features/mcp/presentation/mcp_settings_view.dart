import 'dart:async';
import 'dart:convert';

import 'package:appflowy/features/mcp/application/mcp_audit_log.dart';
import 'package:appflowy/features/mcp/application/mcp_permissions.dart';
import 'package:appflowy/features/mcp/application/mcp_server_service.dart';
import 'package:appflowy/features/mcp/application/mcp_tools.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flowy_infra_ui/flowy_infra_ui.dart';
import 'package:flowy_svg/flowy_svg.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// MCP 接入设置：服务开关、Token、Agent 配置、工具权限、审计日志。
class McpSettingsView extends StatefulWidget {
  const McpSettingsView({super.key}) : _isGuide = false;

  const McpSettingsView._guide() : _isGuide = true;

  final bool _isGuide;

  @override
  State<McpSettingsView> createState() => _McpSettingsViewState();
}

class _McpSettingsViewState extends State<McpSettingsView> {
  static const _accent = Color(0xFFFF3800);
  final _service = McpServerService.instance;
  final _scrollController = ScrollController();
  final _searchController = TextEditingController();
  late final Timer _statusTimer;
  bool _showSearch = false;
  bool _showToken = false;
  bool _resettingToken = false;

  /// 只用来读取工具清单，不参与实际注册。
  final _registry = McpTools(endpoint: '', version: '');

  @override
  void initState() {
    super.initState();
    _refreshClientStatuses();
    _statusTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => _refreshClientStatuses(),
    );
  }

  void _refreshClientStatuses() {
    for (final client in _service.clients) {
      unawaited(_service.refreshClientStatus(client.name));
    }
  }

  @override
  void dispose() {
    _statusTimer.cancel();
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        _service,
        McpPermissions.instance,
        McpAuditLog.instance,
      ]),
      builder: (context, _) {
        final theme = AppFlowyTheme.of(context);
        return Theme(
          data: Theme.of(context).copyWith(
            textButtonTheme: TextButtonThemeData(
              style: TextButton.styleFrom(
                splashFactory: NoSplash.splashFactory,
                foregroundColor: theme.textColorScheme.primary,
                textStyle: Theme.of(context)
                    .textTheme
                    .labelLarge
                    ?.copyWith(fontSize: 12),
              ),
            ),
            outlinedButtonTheme: OutlinedButtonThemeData(
              style: OutlinedButton.styleFrom(
                splashFactory: NoSplash.splashFactory,
                foregroundColor: theme.textColorScheme.primary,
                side: BorderSide(color: theme.borderColorScheme.primary),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
                textStyle: Theme.of(context)
                    .textTheme
                    .labelLarge
                    ?.copyWith(fontSize: 12),
              ),
            ),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) => Scrollbar(
              controller: _scrollController,
              child: SingleChildScrollView(
                controller: _scrollController,
                padding: EdgeInsets.fromLTRB(
                  constraints.maxWidth < 640 ? 16 : 28,
                  28,
                  constraints.maxWidth < 640 ? 16 : 28,
                  32,
                ),
                child: widget._isGuide
                    ? _buildGuide(context)
                    : _buildConfiguration(context),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildConfiguration(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'MCP服务器配置',
          style: TextStyle(
            fontSize: 22,
            height: 1.4,
            fontWeight: FontWeight.w600,
            color: theme.textColorScheme.primary,
          ),
        ),
        const VSpace(6),
        Text(
          '管理您的MCP服务器API访问凭证',
          style: TextStyle(
            fontSize: 14,
            color: theme.textColorScheme.secondary,
          ),
        ),
      ],
    );
    final guide = TextButton(
      onPressed: () => showDialog<void>(
        context: context,
        builder: (context) => Dialog(
          backgroundColor: theme.backgroundColorScheme.primary,
          insetPadding: const EdgeInsets.all(16),
          child: const SizedBox(
            width: 900,
            height: 750,
            child: McpSettingsView._guide(),
          ),
        ),
      ),
      style: TextButton.styleFrom(
        foregroundColor: _accent,
        textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
      ),
      child: const Text('查看完整设置指南'),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LayoutBuilder(
          builder: (context, constraints) => constraints.maxWidth <
                  440 * MediaQuery.textScalerOf(context).scale(14) / 14
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [heading, const VSpace(8), guide],
                )
              : Row(
                  children: [
                    Expanded(child: heading),
                    const HSpace(16),
                    guide,
                  ],
                ),
        ),
        const VSpace(24),
        _buildServiceCard(context),
        if (_service.isRunning) ...[
          const VSpace(20),
          _buildAccessCard(context),
        ],
      ],
    );
  }

  Widget _card(BuildContext context, Widget child) {
    final theme = AppFlowyTheme.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.backgroundColorScheme.primary,
        border: Border.all(
          color: theme.borderColorScheme.primary.withValues(alpha: 0.5),
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.025),
            blurRadius: 12,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: child,
    );
  }

  Widget _buildServiceCard(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '启用MCP服务器',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: theme.textColorScheme.primary,
                      ),
                    ),
                    const VSpace(6),
                    Text(
                      '启用后将允许使用MCP服务器功能',
                      style: TextStyle(
                        fontSize: 13,
                        color: theme.textColorScheme.secondary,
                      ),
                    ),
                  ],
                ),
              ),
              const HSpace(12),
              if (_service.isStarting)
                const SizedBox.square(
                  dimension: 24,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Semantics(
                  label: '启用MCP服务器',
                  child: CupertinoSwitch(
                    value: _service.isRunning,
                    activeTrackColor: _accent,
                    inactiveTrackColor:
                        theme.textColorScheme.primary.withValues(alpha: 0.18),
                    onChanged: _resettingToken ? null : _toggle,
                  ),
                ),
            ],
          ),
          if (_service.lastError != null) ...[
            const VSpace(8),
            Text(
              _service.lastError!,
              style: TextStyle(
                fontSize: 12,
                color: theme.textColorScheme.error,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAccessCard(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final specs = _registry.toolSpecs;
    final selected = McpPermissions.instance.presetFor(specs);
    const labels = ['只读模式', '安全编辑', '完全控制'];
    const descriptions = ['仅查询，不可编辑', '可编辑可修改，不可删除', '可编辑、修改、删除，谨慎使用'];
    final config = _agentPresets(_service.token ?? '').last.json;
    final preview = _agentPresets('••••••••').last.json;
    final used = _service.clients
        .map((c) => c.lastUsedAt)
        .whereType<DateTime>()
        .toList()
      ..sort();
    String date(DateTime? at) {
      if (at == null) return '—';
      final local = at.toLocal();
      return '${local.year}/${_formatTime(local)}';
    }

    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionTitle(context, '权限控制'),
          const VSpace(20),
          LayoutBuilder(
            builder: (context, constraints) {
              final minCardWidth =
                  100 * MediaQuery.textScalerOf(context).scale(16) / 16;
              final narrow = constraints.maxWidth < minCardWidth * 3 + 16;
              final width = narrow
                  ? constraints.maxWidth
                  : (constraints.maxWidth - 16) / 3;
              final cards = <Widget>[
                for (final preset in McpPermissionPreset.values)
                  SizedBox(
                    width: width,
                    child: Semantics(
                      selected: selected == preset,
                      child: TextButton(
                        onPressed: () =>
                            McpPermissions.instance.applyPreset(preset, specs),
                        style: TextButton.styleFrom(
                          alignment: Alignment.centerLeft,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 12,
                          ),
                          backgroundColor: selected == preset
                              ? _accent.withValues(alpha: 0.06)
                              : theme.textColorScheme.primary
                                  .withValues(alpha: 0.025),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(
                              color: selected == preset
                                  ? _accent.withValues(alpha: 0.4)
                                  : Colors.transparent,
                            ),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              labels[preset.index],
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: selected == preset
                                    ? _accent
                                    : theme.textColorScheme.primary,
                              ),
                            ),
                            const VSpace(6),
                            Text(
                              descriptions[preset.index],
                              style: TextStyle(
                                fontSize: 12,
                                color: selected == preset
                                    ? _accent
                                    : theme.textColorScheme.secondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ];
              if (narrow) {
                return Wrap(runSpacing: 12, children: cards);
              }
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < cards.length; i++) ...[
                      if (i > 0) const HSpace(8),
                      Expanded(child: cards[i]),
                    ],
                  ],
                ),
              );
            },
          ),
          const VSpace(18),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: theme.textColorScheme.primary.withValues(alpha: 0.025),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 4, right: 36),
                  child: SelectableText(
                    preview,
                    style: TextStyle(
                      fontFamily: 'RobotoMono',
                      fontSize: 13,
                      height: 1.6,
                      color: theme.textColorScheme.primary,
                    ),
                  ),
                ),
                Positioned(
                  top: 0,
                  right: 0,
                  child: AFIconButton(
                    tooltip: '复制 MCP 配置',
                    onPressed: _service.token == null
                        ? null
                        : () => _copy(config, 'MCP 配置已复制'),
                    icon: const Icon(Icons.code, size: 20),
                    color: theme.iconColorScheme.secondary,
                  ),
                ),
              ],
            ),
          ),
          const VSpace(20),
          Wrap(
            spacing: 48,
            runSpacing: 8,
            children: [
              Text(
                '创建时间：${date(_service.tokenCreatedAt)}',
                style: TextStyle(
                  fontSize: 13,
                  color: theme.textColorScheme.secondary,
                ),
              ),
              Text(
                '最后使用：${date(used.lastOrNull)}',
                style: TextStyle(
                  fontSize: 13,
                  color: theme.textColorScheme.secondary,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildGuide(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: _sectionTitle(context, 'MCP 完整设置指南')),
              AFIconButton(
                tooltip: '关闭指南',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close, size: 20),
              ),
            ],
          ),
          const VSpace(16),
          Row(
            children: [
              Expanded(child: SelectableText(_service.endpoint)),
              AFIconButton(
                tooltip: '复制连接地址',
                icon: const Icon(Icons.copy_outlined, size: 18),
                onPressed: () => _copy(_service.endpoint, '连接地址已复制'),
              ),
            ],
          ),
          const VSpace(16),
          _buildRecentClients(context),
          const VSpace(20),
          _buildAgentCards(context),
          const VSpace(24),
          _buildTokenCard(context),
          const VSpace(24),
          _buildDisconnectAll(context),
          const VSpace(24),
          _buildToolPermissions(context),
          const VSpace(24),
          _buildAuditLog(context),
        ],
      );

  Widget _buildRecentClients(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final clients = _service.clients;
    final presets = _agentPresets(_service.token ?? '');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionTitle(context, '最近使用的客户端 (${clients.length})'),
        const VSpace(16),
        if (clients.isEmpty)
          Text(
            '还没有使用记录。从下方选择客户端，完成配置后即可开始。',
            style: TextStyle(
              fontSize: 12,
              height: 1.6,
              color: theme.textColorScheme.secondary,
            ),
          )
        else
          Wrap(
            spacing: 20,
            runSpacing: 16,
            children: [
              for (final client in clients.take(8))
                SizedBox(
                  width: 88,
                  child: TextButton(
                    onPressed: () => _openClientDetails(client.name),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    child: Column(
                      children: [
                        Stack(
                          clipBehavior: Clip.none,
                          children: [
                            _ClientLogo(
                              asset: presets
                                  .where(
                                    (p) => client.name
                                        .toLowerCase()
                                        .contains(p.id),
                                  )
                                  .firstOrNull
                                  ?.asset,
                              size: 44,
                            ),
                            Positioned(
                              top: -2,
                              right: -2,
                              child: Semantics(
                                label: _service.isClientOnline(client.name)
                                    ? '在线'
                                    : '离线',
                                child: Container(
                                  width: 12,
                                  height: 12,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: _service.isClientOnline(client.name)
                                        ? theme.textColorScheme.success
                                        : Colors.grey,
                                    border: Border.all(
                                      color:
                                          theme.backgroundColorScheme.primary,
                                      width: 2,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const VSpace(8),
                        Tooltip(
                          message: client.name,
                          child: Text(
                            client.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: theme.textColorScheme.primary,
                            ),
                          ),
                        ),
                        const VSpace(3),
                        Text(
                          client.lastUsedAt == null
                              ? '尚未使用'
                              : '上次 ${_formatTime(client.lastUsedAt!.toLocal())}',
                          style: TextStyle(
                            fontSize: 10,
                            color: theme.textColorScheme.tertiary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Future<void> _openClientDetails(String name) async {
    final theme = AppFlowyTheme.of(context);
    final initialCheck = _service.refreshClientStatus(name);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => FutureBuilder<void>(
        future: initialCheck,
        builder: (context, snapshot) => ListenableBuilder(
          listenable: _service,
          builder: (context, _) {
            final client = _service.client(name);
            final checking = snapshot.connectionState != ConnectionState.done;
            final online = _service.isClientOnline(name);
            final stateless = _service.isStatelessClient(name);
            return AlertDialog(
              backgroundColor: theme.backgroundColorScheme.primary,
              scrollable: true,
              title: Text(name, maxLines: 3, overflow: TextOverflow.ellipsis),
              titleTextStyle: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: theme.textColorScheme.primary,
              ),
              contentTextStyle: TextStyle(
                fontSize: 13,
                color: theme.textColorScheme.primary,
              ),
              content: SizedBox(
                width: 360,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('连接状态'),
                    const VSpace(8),
                    Row(
                      children: [
                        Icon(
                          Icons.circle,
                          size: 8,
                          color: online && !checking
                              ? theme.textColorScheme.success
                              : theme.textColorScheme.tertiary,
                        ),
                        const HSpace(8),
                        Text(
                          checking
                              ? '检测中…'
                              : online
                                  ? stateless
                                      ? '近期活跃'
                                      : '在线'
                                  : stateless
                                      ? '未活跃'
                                      : '离线',
                        ),
                      ],
                    ),
                    const VSpace(20),
                    const Text('首次连接时间'),
                    const VSpace(8),
                    SelectableText(
                      _formatConnectionTime(client?.firstConnectedAt) ??
                          '未知（历史记录未保存）',
                    ),
                    const VSpace(20),
                    const Text('上次使用时间'),
                    const VSpace(8),
                    SelectableText(
                      _formatConnectionTime(client?.lastUsedAt) ?? '尚未使用',
                    ),
                    const VSpace(20),
                    Text(
                      stateless
                          ? '客户端未保持长连接，按最近 60 秒的请求显示活跃状态，每 15 秒更新。'
                          : '在线状态每 15 秒更新。',
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.textColorScheme.secondary,
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('关闭'),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  String? _formatConnectionTime(DateTime? at) {
    if (at == null) return null;
    final local = at.toLocal();
    return '${local.year}/${_formatTime(local)}:'
        '${local.second.toString().padLeft(2, '0')}';
  }

  Widget _sectionTitle(BuildContext context, String text) => Text(
        text,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: AppFlowyTheme.of(context).textColorScheme.primary,
        ),
      );

  // ---------------------------------------------------------------- Token

  Widget _buildTokenCard(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final token = _service.token;
    return _Section(
      title: '连接凭证',
      trailing: TextButton(
        onPressed: _resettingToken || _service.isStarting ? null : _resetToken,
        child: Text(_service.hasToken ? '重置' : '生成'),
      ),
      children: [
        if (token == null)
          FlowyText(
            '开启本机服务后会自动生成 Token，也可以手动生成。',
            maxLines: null,
            fontSize: 13,
            color: theme.textColorScheme.secondary,
          )
        else ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SelectableText(
                  _showToken ? token : '••••••••••••••••••••••••',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 13,
                    color: theme.textColorScheme.primary,
                  ),
                ),
              ),
              AFIconButton(
                tooltip: _showToken ? '隐藏 Token' : '显示 Token',
                onPressed: () => setState(() => _showToken = !_showToken),
                icon: Icon(
                  _showToken
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 18,
                ),
              ),
              TextButton(
                onPressed: () => _copy(token, 'Token 已复制'),
                child: const Text('复制'),
              ),
            ],
          ),
          const VSpace(6),
          FlowyText(
            'Token 用于授权客户端访问笔记，请妥善保管。重置后需要重新配置客户端。',
            maxLines: null,
            fontSize: 12,
            color: theme.textColorScheme.secondary,
          ),
        ],
        const VSpace(12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton(
              onPressed: _service.isRunning ? _probe : null,
              child: const Text('服务自检'),
            ),
            TextButton(
              onPressed: _service.hasToken && !_resettingToken ? _revoke : null,
              style: TextButton.styleFrom(
                foregroundColor: theme.textColorScheme.error,
              ),
              child: const Text('撤销授权'),
            ),
          ],
        ),
        const VSpace(8),
        Text(
          '服务仅在本机运行，关闭小马笔记后停止。客户端以当前账号权限访问当前工作区。',
          style: TextStyle(
            fontSize: 12,
            height: 1.6,
            color: theme.textColorScheme.secondary,
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------- Agent 配置

  Widget _buildAgentCards(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final query = _searchController.text.trim().toLowerCase();
    final presets = _agentPresets(_service.token ?? '')
        .where(
          (preset) => '${preset.name} ${preset.description}'
              .toLowerCase()
              .contains(query),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            _sectionTitle(context, '可与小马笔记配合使用的客户端'),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AFIconButton(
                  tooltip: _showSearch ? '收起搜索' : '搜索客户端',
                  icon: const Icon(Icons.search, size: 18),
                  color: theme.iconColorScheme.secondary,
                  onPressed: () => setState(() {
                    _showSearch = !_showSearch;
                    if (!_showSearch) _searchController.clear();
                  }),
                ),
                const HSpace(4),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: theme.fillColorScheme.infoThick,
                    foregroundColor: theme.textColorScheme.onFill,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    minimumSize: const Size(0, 30),
                    textStyle: Theme.of(context)
                        .textTheme
                        .labelLarge
                        ?.copyWith(fontSize: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  onPressed: () => _openAgentConfig(
                    _agentPresets(_service.token ?? '').last.id,
                  ),
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('连接客户端'),
                ),
              ],
            ),
          ],
        ),
        if (_showSearch) ...[
          const VSpace(12),
          TextField(
            controller: _searchController,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            style:
                TextStyle(fontSize: 13, color: theme.textColorScheme.primary),
            decoration: InputDecoration(
              hintText: '搜索客户端',
              prefixIcon: const Icon(Icons.search, size: 18),
              isDense: true,
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
            ),
          ),
        ],
        const VSpace(16),
        if (presets.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(
              '没有找到匹配的客户端，试试其他关键词。',
              style: TextStyle(
                fontSize: 13,
                color: theme.textColorScheme.secondary,
              ),
            ),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final columns = constraints.maxWidth >= 490 ? 2 : 1;
              final width =
                  (constraints.maxWidth - (columns - 1) * 24) / columns;
              return Wrap(
                spacing: 24,
                runSpacing: 12,
                children: [
                  for (final preset in presets)
                    SizedBox(
                      width: width,
                      child: _ClientTile(
                        preset: preset,
                        onConnect: () => _openAgentConfig(preset.id),
                      ),
                    ),
                ],
              );
            },
          ),
      ],
    );
  }

  List<_AgentPreset> _agentPresets(String token) {
    final endpoint = _service.endpoint;
    final bridgePath =
        '<PonyNotes-New>/frontend/tools/mcp_stdio_bridge/bin/mcp_stdio_bridge.dart';
    return [
      _AgentPreset(
        id: 'codex',
        name: 'Codex',
        description: '读取和整理笔记，协助完成任务。',
        asset: 'assets/images/setting/mcp_codex.svg',
        hint: '~/.codex/config.toml',
        json: '[mcp_servers.ponynotes]\n'
            'url = "$endpoint"\n\n'
            '[mcp_servers.ponynotes.http_headers]\n'
            'Authorization = "Bearer $token"',
      ),
      _AgentPreset(
        id: 'claude',
        name: 'Claude Desktop',
        description: '与 Claude 协作，整理和创作笔记。',
        asset: 'assets/images/setting/mcp_claude.svg',
        hint: 'claude_desktop_config.json',
        json: _pretty({
          'mcpServers': {
            'ponynotes': {
              'command': 'dart',
              'args': ['run', bridgePath],
              'env': {
                'PONYNOTES_MCP_URL': endpoint,
                'PONYNOTES_MCP_TOKEN': token,
              },
            },
          },
        }),
      ),
      _AgentPreset(
        id: 'cursor',
        name: 'Cursor',
        description: '编程时检索笔记，获取项目上下文。',
        asset: 'assets/images/setting/mcp_cursor.svg',
        hint: '~/.cursor/mcp.json',
        json: _pretty({
          'mcpServers': {
            'ponynotes': {
              'type': 'streamable-http',
              'url': endpoint,
              'headers': {'Authorization': 'Bearer $token'},
            },
          },
        }),
      ),
      _AgentPreset(
        id: 'other',
        name: '其他 MCP 客户端',
        description: '连接 Cline、Continue 等 HTTP 客户端。',
        hint: '在客户端的 MCP 设置中添加以下配置',
        json: _pretty({
          'mcpServers': {
            'ponynotes': {
              'url': endpoint,
              'headers': {'Authorization': 'Bearer $token'},
            },
          },
        }),
      ),
    ];
  }

  String _pretty(Map<String, dynamic> value) =>
      const JsonEncoder.withIndent('  ').convert(value);

  Future<void> _openAgentConfig(String id) async {
    final theme = AppFlowyTheme.of(context);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => ListenableBuilder(
        listenable: _service,
        builder: (context, _) {
          final preset = _agentPresets(_service.token ?? '')
              .firstWhere((preset) => preset.id == id);
          final ready = _service.isRunning && _service.token != null;
          return Dialog(
            backgroundColor: theme.backgroundColorScheme.primary,
            insetPadding: const EdgeInsets.all(24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _ClientLogo(asset: preset.asset, size: 44),
                        const HSpace(12),
                        Expanded(
                          child: Text(
                            '连接 ${preset.name}',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                              color: theme.textColorScheme.primary,
                            ),
                          ),
                        ),
                        AFIconButton(
                          tooltip: '关闭',
                          onPressed: () => Navigator.of(dialogContext).pop(),
                          icon: const Icon(Icons.close, size: 20),
                        ),
                      ],
                    ),
                    const VSpace(20),
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              ready
                                  ? '将配置添加到 ${preset.name}，保存后在客户端中启用小马笔记。'
                                  : '先开启本机服务，再复制配置到客户端。',
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.6,
                                color: theme.textColorScheme.secondary,
                              ),
                            ),
                            if (ready) ...[
                              const VSpace(16),
                              SelectableText(
                                preset.hint,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: theme.textColorScheme.secondary,
                                ),
                              ),
                              const VSpace(8),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: theme.surfaceColorScheme.layer01,
                                  border: Border.all(
                                    color: theme.borderColorScheme.primary,
                                  ),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: SelectableText(
                                  preset.json,
                                  style: TextStyle(
                                    fontFamily: 'RobotoMono',
                                    fontSize: 12,
                                    height: 1.6,
                                    color: theme.textColorScheme.primary,
                                  ),
                                ),
                              ),
                              if (id == 'claude') ...[
                                const VSpace(10),
                                Text(
                                  '需要安装 Dart，并将 <PonyNotes-New> 替换为本机项目的实际路径。',
                                  style: TextStyle(
                                    fontSize: 12,
                                    height: 1.6,
                                    color: theme.textColorScheme.secondary,
                                  ),
                                ),
                              ],
                              const VSpace(10),
                              Text(
                                '配置含有访问凭证，请仅粘贴到你信任的客户端。',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: theme.textColorScheme.secondary,
                                ),
                              ),
                            ],
                            if (_service.lastError != null) ...[
                              const VSpace(12),
                              Text(
                                _service.lastError!,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: theme.textColorScheme.error,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const VSpace(20),
                    if (ready) ...[
                      Text(
                        '将连接提示词发给 AI，让它帮你配置并验证连接。',
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.5,
                          color: theme.textColorScheme.secondary,
                        ),
                      ),
                      const VSpace(12),
                    ],
                    Align(
                      alignment: Alignment.centerRight,
                      child: Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          if (ready)
                            OutlinedButton.icon(
                              onPressed: () => _copy(
                                preset.aiConnectionPrompt,
                                'AI 连接提示词已复制，可直接发送给 AI',
                              ),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: theme.textColorScheme.primary,
                                side: BorderSide(
                                  color: theme.borderColorScheme.primary,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(6),
                                ),
                              ),
                              icon: const Icon(
                                Icons.auto_awesome_outlined,
                                size: 16,
                              ),
                              label: const Text('复制 AI 连接提示词'),
                            ),
                          FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: theme.fillColorScheme.infoThick,
                              foregroundColor: theme.textColorScheme.onFill,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                            onPressed: _service.isStarting
                                ? null
                                : ready
                                    ? () => _copy(
                                          preset.json,
                                          '${preset.name} 配置已复制',
                                        )
                                    : () async {
                                        if (_service.isRunning) {
                                          await _resetToken();
                                        } else {
                                          await _toggle(true);
                                        }
                                      },
                            child: Text(
                              ready
                                  ? '复制配置'
                                  : _service.isStarting
                                      ? '正在开启…'
                                      : _service.isRunning
                                          ? '生成连接凭证'
                                          : '开启本机服务',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildDisconnectAll(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final description = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '解除所有与小马笔记 MCP 的连接',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: theme.textColorScheme.primary,
          ),
        ),
        const VSpace(6),
        Text(
          '断开所有客户端连接并刷新 Token。客户端需使用新凭证重新配置后才能连接。',
          style: TextStyle(
            fontSize: 12,
            height: 1.5,
            color: theme.textColorScheme.secondary,
          ),
        ),
      ],
    );
    final button = TextButton(
      onPressed: _service.hasToken && !_service.isStarting && !_resettingToken
          ? _resetToken
          : null,
      style: TextButton.styleFrom(
        foregroundColor: theme.textColorScheme.error,
        backgroundColor: theme.textColorScheme.error.withValues(alpha: 0.08),
      ),
      child: Text(_resettingToken ? '正在断开…' : '断开所有连接'),
    );
    return LayoutBuilder(
      builder: (context, constraints) => constraints.maxWidth >= 520
          ? Row(
              children: [
                Expanded(child: description),
                const HSpace(24),
                button,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [description, const VSpace(12), button],
            ),
    );
  }

  // ------------------------------------------------------------ 工具权限

  Widget _buildToolPermissions(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final specs = _registry.toolSpecs;
    final readOnly = specs.where((s) => s.readOnly).toList();
    final writable = specs.where((s) => !s.readOnly).toList();
    final disabled = McpPermissions.instance.disabledTools;
    return _Section(
      title: '工具权限',
      trailing: disabled.isEmpty
          ? null
          : TextButton(
              onPressed: McpPermissions.instance.allowAll,
              child: const Text('全部开启'),
            ),
      children: [
        FlowyText(
          '选择客户端可以使用的工具。关闭后立即阻止后续调用；工具列表的变化对新连接生效。',
          maxLines: null,
          fontSize: 12,
          color: theme.textColorScheme.secondary,
        ),
        const VSpace(8),
        _toolGroup(context, '只读（${readOnly.length}）', readOnly),
        const VSpace(8),
        _toolGroup(context, '写入（${writable.length}）', writable),
      ],
    );
  }

  Widget _toolGroup(
    BuildContext context,
    String title,
    List<McpToolSpec> specs,
  ) {
    final theme = AppFlowyTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FlowyText(
          title,
          fontSize: 12,
          color: theme.textColorScheme.secondary,
        ),
        for (final spec in specs)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              children: [
                SizedBox(
                  width: 124,
                  child: Text(
                    spec.name,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      color: theme.textColorScheme.primary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Expanded(
                  child: FlowyText(
                    spec.description.split('。').first,
                    maxLines: null,
                    fontSize: 12,
                    lineHeight: 1.3,
                    color: theme.textColorScheme.secondary,
                  ),
                ),
                Switch.adaptive(
                  value: McpPermissions.instance.isAllowed(spec.name),
                  onChanged: (allowed) =>
                      McpPermissions.instance.setAllowed(spec.name, allowed),
                ),
              ],
            ),
          ),
      ],
    );
  }

  // ------------------------------------------------------------ 审计日志

  Widget _buildAuditLog(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final entries = McpAuditLog.instance.entries;
    return _Section(
      title: '审计日志',
      trailing: entries.isEmpty
          ? null
          : TextButton(
              onPressed: McpAuditLog.instance.clear,
              child: const Text('清空'),
            ),
      children: [
        if (entries.isEmpty)
          FlowyText(
            '还没有 Agent 调用记录。'
            '连上 Agent 后，这里会显示每次调用的时间、客户端、工具、目标 ID 和耗时。',
            maxLines: null,
            fontSize: 12,
            color: theme.textColorScheme.secondary,
          )
        else
          for (final entry in entries.take(20))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  SizedBox(
                    width: 88,
                    child: Text(
                      _formatTime(entry.at),
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 12,
                        color: theme.textColorScheme.secondary,
                      ),
                    ),
                  ),
                  Expanded(
                    child: FlowyText(
                      [
                        entry.tool,
                        if (entry.agent.isNotEmpty) entry.agent,
                        if (entry.target.isNotEmpty) entry.target,
                        '${entry.durationMs}ms',
                        if (entry.isError) '失败',
                      ].join(' · '),
                      maxLines: null,
                      fontSize: 12,
                      lineHeight: 1.3,
                      color: entry.isError
                          ? theme.textColorScheme.error
                          : theme.textColorScheme.secondary,
                    ),
                  ),
                ],
              ),
            ),
      ],
    );
  }

  String _formatTime(DateTime at) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(at.month)}/${two(at.day)} ${two(at.hour)}:${two(at.minute)}';
  }

  // ------------------------------------------------------------ 动作

  Future<void> _probe() async {
    final error = await _service.probe();
    _showMessage(error ?? '自检通过：服务可达且要求 Token');
  }

  Future<void> _revoke() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('撤销 MCP 授权'),
        content: const Text('撤销后将停止本地服务并删除 Token，已连接的 Agent 会立即失效。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('撤销'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _service.revoke();
    _showMessage('已撤销授权并关闭服务');
  }

  Future<void> _toggle(bool enabled) async {
    try {
      if (enabled) {
        if (!_service.hasToken) {
          await _service.generateToken();
        }
        await _service.start();
        if (!_service.isRunning && _service.lastError != null) {
          _showMessage(_service.lastError!);
        }
      } else {
        await _service.stop();
      }
    } on StateError catch (e) {
      _showMessage(e.message.toString());
    }
  }

  Future<void> _resetToken() async {
    if (_resettingToken) return;
    final wasRunning = _service.isRunning;
    setState(() => _resettingToken = true);
    try {
      await _service.resetToken();
      _showMessage(
        wasRunning && !_service.isRunning
            ? '已刷新 Token 并断开所有连接，但服务重启失败：${_service.lastError}'
            : '已刷新 Token 并断开所有连接，请使用新凭证重新配置客户端',
      );
    } on StateError catch (e) {
      _showMessage(e.message.toString());
    } catch (e) {
      _showMessage('刷新连接凭证失败：$e');
    } finally {
      if (mounted) setState(() => _resettingToken = false);
    }
  }

  Future<void> _copy(String text, String message) async {
    await Clipboard.setData(ClipboardData(text: text));
    _showMessage(message);
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.children,
    this.trailing,
  });

  final String title;
  final Widget? trailing;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.surfaceColorScheme.layer01,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: FlowyText(
                  title,
                  fontSize: 15,
                  color: theme.textColorScheme.primary,
                ),
              ),
              if (trailing != null) trailing!,
            ],
          ),
          const VSpace(10),
          ...children,
        ],
      ),
    );
  }
}

class _AgentPreset {
  const _AgentPreset({
    required this.id,
    required this.name,
    required this.description,
    required this.hint,
    required this.json,
    this.asset,
  });

  final String id;
  final String name;
  final String description;
  final String hint;
  final String json;
  final String? asset;

  String get aiConnectionPrompt {
    final client = id == 'other' ? '你当前所在的 AI 客户端' : name;
    final location = id == 'other'
        ? '请先识别当前客户端支持的 MCP 配置格式与保存位置。以下是通用 HTTP 配置，请按客户端要求适配。'
        : '配置文件：$hint';
    final bridgeInstructions = id == 'claude'
        ? '\n此配置使用本机 stdio 桥接：请检查 Dart 是否可用，找到 PonyNotes-New 项目目录，'
            '将配置中的 <PonyNotes-New> 替换为实际绝对路径，并确认桥接脚本存在。'
            '找不到目录时请向我询问，不要猜测路径。\n'
        : '';
    final format = id == 'codex' ? 'toml' : 'json';
    return '''请帮我将小马笔记（PonyNotes）的 MCP 服务接入$client，服务名称为 ponynotes，并完成连接验证。

$location
$bridgeInstructions
请按以下步骤操作：
1. 在运行小马笔记的这台电脑上检查现有 MCP 配置，保留其他服务，将下面的 ponynotes 配置合并到正确位置。若你不能操作本机文件或管理 MCP 连接，请给我对应客户端的具体操作步骤。
2. 保存配置后重新加载 MCP 服务；若需要我启用服务或重启客户端，请告诉我具体操作。
3. 连接后先发现可用工具，再实际调用 ponynotes 的 get_context，向我确认当前账号、工作区和连接状态。只有真实调用成功后，才能报告连接成功；本次验证只读取信息，不修改笔记。
4. 如果连接失败，请根据实际错误检查小马笔记是否已打开、MCP 服务是否已开启、地址是否可达、Authorization 是否正确，以及客户端是否支持此连接方式。配置中的 127.0.0.1 是运行小马笔记的本机地址，云端 AI 无法直接访问；无法访问时请说明原因，不要虚构结果。

以下配置已包含连接地址和访问凭证，请直接用于本机配置，不要在回复中回显 Token，也不要将凭证提交到代码仓库。

```$format
$json
```
''';
  }
}

class _ClientLogo extends StatelessWidget {
  const _ClientLogo({this.asset, this.size = 48});

  final String? asset;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.23),
      decoration: BoxDecoration(
        color: theme.backgroundColorScheme.primary,
        border: Border.all(color: theme.borderColorScheme.primary),
        borderRadius: BorderRadius.circular(12),
      ),
      child: asset == null
          ? Icon(
              Icons.hub_outlined,
              size: size * 0.54,
              color: theme.iconColorScheme.secondary,
            )
          : FlowySvg(
              FlowySvgData(asset!),
              size: Size.square(size * 0.54),
              color: theme.iconColorScheme.primary,
              blendMode: asset!.contains('claude') ? null : BlendMode.srcIn,
            ),
    );
  }
}

class _ClientTile extends StatelessWidget {
  const _ClientTile({required this.preset, required this.onConnect});

  final _AgentPreset preset;
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onConnect,
        borderRadius: BorderRadius.circular(8),
        hoverColor: theme.surfaceColorScheme.primaryHover,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ClientLogo(asset: preset.asset),
              const HSpace(12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      preset.name,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: theme.textColorScheme.primary,
                      ),
                    ),
                    const VSpace(5),
                    Text(
                      preset.description,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: theme.textColorScheme.secondary,
                      ),
                    ),
                  ],
                ),
              ),
              const HSpace(8),
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: OutlinedButton(
                  onPressed: onConnect,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 28),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('连接'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
