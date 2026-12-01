import 'package:appflowy/workspace/application/view/ai_chat_view_service.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:dotted_border/dotted_border.dart';
import 'package:flutter/material.dart';

import '../application/agent_automation.dart';
import '../application/agent_automation_service.dart';
import '../application/agent_conversations.dart';
import 'agent_automation_create_dialog.dart';
import 'agent_automation_editor.dart';
import 'agent_automation_detail_page.dart';
import 'ai_mode_button.dart';

/// Task grid for scheduled Agent runs. WeKnora owns scheduling and execution;
/// this page only shows and controls what Cloud has scoped to the workspace.
class AgentAutomationsPage extends StatefulWidget {
  const AgentAutomationsPage({
    super.key,
    this.service,
    this.workspace,
    this.embedded = false,
  });

  final AgentAutomationService? service;
  final Future<String?> Function()? workspace;
  final bool embedded;

  @override
  State<AgentAutomationsPage> createState() => _AgentAutomationsPageState();
}

class _AgentAutomationsPageState extends State<AgentAutomationsPage> {
  static const _tileRadius = BorderRadius.all(Radius.circular(8));
  static const _gridGap = 12.0;
  static const _maxTileWidth = 340.0;

  late final service = widget.service ?? AgentAutomationService();
  Future<String?> Function() get workspace =>
      widget.workspace ?? AIChatViewService.getCurrentWorkspaceId;

  List<AgentAutomation> automations = const [];
  final busy = <String>{};
  bool loading = true;
  String? error;
  String? _loadedWorkspace;
  int _loadVersion = 0;

  @override
  void initState() {
    super.initState();
    AgentAutomationService.createdInWorkspace.addListener(_onCreated);
    _load();
  }

  @override
  void dispose() {
    AgentAutomationService.createdInWorkspace.removeListener(_onCreated);
    super.dispose();
  }

  void _onCreated() {
    if (_loadedWorkspace != null &&
        AgentAutomationService.createdInWorkspace.value == _loadedWorkspace) {
      _load();
    }
  }

  Future<String> _workspace() async {
    final id = await workspace();
    if (id == null) throw StateError('请先打开工作区');
    return id;
  }

  Future<void> _load() async {
    if (!mounted) return;
    final version = ++_loadVersion;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final id = await _workspace();
      final items = await service.list(id);
      if (!mounted || version != _loadVersion) return;
      _loadedWorkspace = id;
      setState(() {
        automations = items;
        loading = false;
      });
    } catch (e) {
      if (!mounted || version != _loadVersion) return;
      setState(() {
        error = '$e'.replaceFirst('Bad state: ', '');
        loading = false;
      });
    }
  }

  Future<void> _guard(String id, Future<void> Function() action) async {
    setState(() => busy.add(id));
    try {
      await action();
      await _load();
    } catch (e) {
      if (!mounted) return;
      setState(() => error = '$e'.replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => busy.remove(id));
    }
  }

  Future<void> _toggle(AgentAutomation automation, bool enabled) => _guard(
        automation.id,
        () async => service.update(
          await _workspace(),
          automation.id,
          automation.toSaveBody(enabledOverride: enabled),
        ),
      );

  Future<void> _run(AgentAutomation automation) => _guard(
        automation.id,
        () async => service.control(await _workspace(), automation.id, 'run'),
      );

  Future<void> _pause(AgentAutomation automation) => _guard(
        automation.id,
        () async => service.control(
          await _workspace(),
          automation.id,
          automation.enabled ? 'pause' : 'resume',
        ),
      );

  Future<void> _delete(AgentAutomation automation) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除自动化任务'),
        content: Text('删除「${automation.name}」后，它的运行记录将不再可用。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _guard(
      automation.id,
      () async => service.remove(await _workspace(), automation.id),
    );
  }

  Future<void> _newAutomation() async {
    final result = await showDialog<(AutomationCreationMode, String)>(
      context: context,
      builder: (_) => const AgentAutomationCreateDialog(),
    );
    if (!mounted || result == null) return;
    final (mode, description) = result;
    if (mode == AutomationCreationMode.manual) {
      await _openEditor(initialInstruction: description);
      return;
    }
    AgentConversations.requestedPrompt.value = (
      text: '请帮我创建以下自动化任务。缺少运行时间或时区时先问我；'
          '信息齐全后调用创建自动化工具，并由我确认。\n\n$description',
      files: [],
      automation: true,
    );
    openIndependentAiConversation(context);
  }

  Future<bool> _openEditor({
    BuildContext? dialogContext,
    AgentAutomation? automation,
    String initialInstruction = '',
  }) async {
    final changed = await showDialog<bool>(
      context: dialogContext ?? context,
      barrierDismissible: false,
      builder: (_) => AgentAutomationEditor(
        service: service,
        workspace: _workspace,
        automation: automation,
        initialInstruction: initialInstruction,
      ),
    );
    if (changed == true && automation != null) await _load();
    return changed == true;
  }

  void _openDetail(AgentAutomation automation) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => AgentAutomationDetailPage(
          service: service,
          workspace: _workspace,
          automation: automation,
          onEdit: (context, latest) =>
              _openEditor(dialogContext: context, automation: latest),
          onChanged: _load,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final material = Theme.of(context);
    final theme = AppFlowyTheme.of(context);
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _header(context),
        if (error != null) _errorBanner(context),
        Expanded(child: _content(context)),
      ],
    );
    final surface = Theme(
      data: material.copyWith(
        hoverColor: _feedback(theme, .05),
        focusColor: _feedback(theme, .18),
        highlightColor: _feedback(theme, .09),
        splashColor: Colors.transparent,
        popupMenuTheme: material.popupMenuTheme.copyWith(
          color: theme.surfaceColorScheme.primary,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: _tileRadius,
            side: BorderSide(color: theme.borderColorScheme.primary),
          ),
        ),
      ),
      child: ColoredBox(color: theme.surfaceColorScheme.primary, child: body),
    );
    return widget.embedded ? surface : Scaffold(body: SafeArea(child: surface));
  }

  Widget _header(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.timer_outlined,
                  size: 22, color: theme.textColorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text('自动化',
                    style: Theme.of(context)
                        .textTheme
                        .titleLarge
                        ?.copyWith(fontWeight: FontWeight.w700)),
              ),
              if (automations.isNotEmpty || error != null)
                IconButton(
                  tooltip: '刷新',
                  onPressed: loading ? null : _load,
                  style: IconButton.styleFrom(
                    foregroundColor: theme.textColorScheme.secondary,
                    hoverColor: _feedback(theme, .05),
                    focusColor: _feedback(theme, .18),
                    highlightColor: _feedback(theme, .09),
                  ),
                  icon: const Icon(Icons.refresh, size: 18),
                ),
              AFOutlinedIconTextButton.normal(
                onTap: _newAutomation,
                disabled: loading,
                iconBuilder: (_, __, ___) => const Icon(Icons.add, size: 18),
                text: '新建自动化',
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '让小马助手按计划替你执行任务，运行结果和待审批事项会通知你。',
            style: TextStyle(color: theme.textColorScheme.secondary),
          ),
        ],
      ),
    );
  }

  Widget _errorBanner(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.errorContainer,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  error!,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onErrorContainer,
                  ),
                ),
              ),
              IconButton(
                tooltip: '关闭',
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => setState(() => error = null),
              ),
            ],
          ),
        ),
      );

  Widget _content(BuildContext context) {
    if (loading && automations.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        const inset = 24.0;
        final available = constraints.maxWidth - 2 * inset;
        final columns =
            ((available + _gridGap) / (280 + _gridGap)).floor().clamp(1, 4);
        final gridWidth = columns * _maxTileWidth + (columns - 1) * _gridGap;
        final trailing = (available - gridWidth).clamp(0.0, double.infinity);
        final extraHeight = MediaQuery.textScalerOf(context).scale(60) - 60;
        return GridView.builder(
          padding: EdgeInsets.fromLTRB(inset, 4, inset + trailing, 24),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: _gridGap,
            mainAxisSpacing: _gridGap,
            mainAxisExtent: 132 + extraHeight.clamp(0.0, double.infinity),
          ),
          itemCount: automations.length + 1,
          itemBuilder: (context, index) => index == automations.length
              ? _createCard(context)
              : _tile(context, automations[index]),
        );
      },
    );
  }

  static Color _feedback(AppFlowyThemeData theme, double opacity) =>
      theme.textColorScheme.primary.withValues(alpha: opacity);

  Widget _card({
    required BuildContext context,
    required String label,
    required VoidCallback? onTap,
    required Widget child,
    bool dashed = false,
  }) {
    final theme = AppFlowyTheme.of(context);
    final surface = theme.surfaceColorScheme.primary;
    final frame = Material(
      color:
          dashed ? surface : Color.alphaBlend(_feedback(theme, .025), surface),
      shape: RoundedRectangleBorder(
        borderRadius: _tileRadius,
        side:
            dashed ? BorderSide.none : BorderSide(color: _feedback(theme, .13)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        label: label,
        button: true,
        child: InkWell(
          onTap: onTap,
          borderRadius: _tileRadius,
          splashFactory: NoSplash.splashFactory,
          overlayColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.focused)) {
              return _feedback(theme, .18);
            }
            if (states.contains(WidgetState.pressed)) {
              return _feedback(theme, .09);
            }
            if (states.contains(WidgetState.hovered)) {
              return _feedback(theme, .05);
            }
            return Colors.transparent;
          }),
          child: child,
        ),
      ),
    );
    if (!dashed) return frame;
    return DottedBorder(
      borderType: BorderType.RRect,
      radius: _tileRadius.topLeft,
      dashPattern: const [4, 4],
      padding: EdgeInsets.zero,
      color: _feedback(theme, .23),
      child: frame,
    );
  }

  Widget _createCard(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final text = Theme.of(context).textTheme;
    return _card(
      context: context,
      label: '新建自动化',
      onTap: loading ? null : _newAutomation,
      dashed: true,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: _feedback(theme, .06),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    Icons.add,
                    size: 20,
                    color: theme.textColorScheme.secondary,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '新建自动化',
              textAlign: TextAlign.center,
              style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 3),
            Text(
              '也可以直接在对话里请小马助手创建',
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: text.bodySmall
                  ?.copyWith(color: theme.textColorScheme.secondary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, AgentAutomation automation) {
    final theme = AppFlowyTheme.of(context);
    final text = Theme.of(context).textTheme;
    final busyNow = busy.contains(automation.id);
    final secondary = theme.textColorScheme.secondary;
    final status = automation.activeRunStatus ?? automation.lastRunStatus;
    final failed = status == 'failed' || status == 'needs_attention';
    final String? statusLabel = !automation.enabled
        ? '已暂停'
        : status == null
            ? null
            : AgentAutomationRun.labelOf(status);
    final statusColor = !automation.enabled
        ? secondary
        : failed
            ? theme.textColorScheme.error
            : status == 'succeeded'
                ? theme.textColorScheme.success
                : secondary;

    return _card(
      context: context,
      label: '查看${automation.name}的详情',
      onTap: busyNow ? null : () => _openDetail(automation),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 6, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.schedule_outlined, size: 17, color: secondary),
                const SizedBox(width: 7),
                Expanded(
                  child: Tooltip(
                    message: automation.name,
                    child: Text(
                      automation.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleSmall?.copyWith(
                        color: theme.textColorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                if (busyNow)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else
                  Tooltip(
                    message: automation.enabled ? '停用任务' : '启用任务',
                    child: Transform.scale(
                      scale: .80,
                      transformHitTests: false,
                      child: Switch(
                        value: automation.enabled,
                        onChanged: (value) => _toggle(automation, value),
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        activeThumbColor: theme.textColorScheme.success,
                        activeTrackColor: theme.textColorScheme.success
                            .withValues(alpha: .22),
                        inactiveThumbColor: secondary,
                        inactiveTrackColor: _feedback(theme, .07),
                        trackOutlineColor:
                            WidgetStatePropertyAll(_feedback(theme, .18)),
                        overlayColor: WidgetStateProperty.resolveWith(
                            (states) => _feedback(
                                theme,
                                states.contains(WidgetState.focused)
                                    ? .18
                                    : .05)),
                      ),
                    ),
                  ),
                PopupMenuButton<String>(
                  tooltip: '更多',
                  enabled: !busyNow,
                  padding: EdgeInsets.zero,
                  style: IconButton.styleFrom(
                    minimumSize: const Size.square(36),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    foregroundColor: secondary,
                    hoverColor: _feedback(theme, .05),
                    focusColor: _feedback(theme, .18),
                    highlightColor: _feedback(theme, .09),
                  ),
                  icon: const Icon(Icons.more_horiz, size: 19),
                  onSelected: (value) {
                    switch (value) {
                      case 'edit':
                        _openEditor(automation: automation);
                      case 'run':
                        _run(automation);
                      case 'pause':
                        _pause(automation);
                      case 'delete':
                        _delete(automation);
                    }
                  },
                  itemBuilder: (context) => [
                    const PopupMenuItem(value: 'edit', child: Text('编辑')),
                    const PopupMenuItem(value: 'run', child: Text('立即运行')),
                    PopupMenuItem(
                      value: 'pause',
                      child: Text(automation.enabled ? '暂停' : '恢复'),
                    ),
                    const PopupMenuDivider(),
                    const PopupMenuItem(value: 'delete', child: Text('删除')),
                  ],
                ),
              ],
            ),
            Tooltip(
              message: automation.scheduleLabel,
              child: Text(
                automation.scheduleSummary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.bodySmall?.copyWith(color: secondary),
              ),
            ),
            if (automation.description.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  automation.description,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.bodySmall?.copyWith(color: secondary),
                ),
              ),
            const Spacer(),
            Divider(height: 10, color: _feedback(theme, .10)),
            Row(
              children: [
                Expanded(
                  child: Text(
                    automation.nextRunLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.labelSmall?.copyWith(color: secondary),
                  ),
                ),
                if (statusLabel != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Tooltip(
                      message: automation.consecutiveFailures > 0
                          ? '连续失败 ${automation.consecutiveFailures} 次'
                          : statusLabel,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.circle, size: 6, color: statusColor),
                          const SizedBox(width: 5),
                          Text(statusLabel,
                              style:
                                  text.labelSmall?.copyWith(color: secondary)),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
