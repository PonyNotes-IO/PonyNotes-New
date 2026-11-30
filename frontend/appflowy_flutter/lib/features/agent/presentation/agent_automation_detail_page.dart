import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';

import '../application/agent_automation.dart';
import '../application/agent_automation_service.dart';
import '../application/agent_permissions.dart';

/// The saved instructions and run history for one workspace automation.
class AgentAutomationDetailPage extends StatefulWidget {
  const AgentAutomationDetailPage({
    super.key,
    required this.service,
    required this.workspace,
    required this.automation,
    required this.onEdit,
    required this.onChanged,
  });

  final AgentAutomationService service;
  final Future<String> Function() workspace;
  final AgentAutomation automation;
  final Future<bool> Function(BuildContext, AgentAutomation) onEdit;
  final VoidCallback onChanged;

  @override
  State<AgentAutomationDetailPage> createState() =>
      _AgentAutomationDetailPageState();
}

class _AgentAutomationDetailPageState extends State<AgentAutomationDetailPage> {
  late AgentAutomation automation = widget.automation;
  List<AgentAutomationRun> runs = const [];
  bool loading = true;
  bool acting = false;
  bool expanded = true;
  String? detailError;
  String? runError;
  String? actionError;
  bool get blocked => loading || acting;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      detailError = null;
      runError = null;
    });
    try {
      final workspace = await widget.workspace();
      await Future.wait([
        _loadDetail(workspace),
        _loadRuns(workspace),
      ]);
    } catch (e) {
      if (mounted) setState(() => runError = agentDisplayText('$e'));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _loadDetail(String workspace) async {
    try {
      final latest = await widget.service.detail(workspace, automation.id);
      if (mounted) setState(() => automation = latest);
    } catch (e) {
      if (mounted) setState(() => detailError = agentDisplayText('$e'));
    }
  }

  Future<void> _loadRuns(String workspace) async {
    try {
      final latest = await widget.service.runs(workspace, automation.id);
      if (mounted) setState(() => runs = latest);
    } catch (e) {
      if (mounted) setState(() => runError = agentDisplayText('$e'));
    }
  }

  Future<void> _act(
    Future<void> Function(String workspace) action, {
    bool updateList = false,
  }) async {
    if (blocked) return;
    setState(() {
      acting = true;
      actionError = null;
    });
    try {
      await action(await widget.workspace());
      if (updateList) widget.onChanged();
      if (mounted) await _load();
    } catch (e) {
      if (mounted) setState(() => actionError = agentDisplayText('$e'));
    } finally {
      if (mounted) setState(() => acting = false);
    }
  }

  Future<void> _control(String action) => _act(
        (workspace) => widget.service.control(workspace, automation.id, action),
        updateList: true,
      );

  Future<void> _edit() async {
    if (await widget.onEdit(context, automation) && mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final material = Theme.of(context);
    final foreground = theme.textColorScheme.primary;
    final muted = theme.textColorScheme.secondary;
    final surface = theme.surfaceColorScheme.primary;
    final line = foreground.withValues(alpha: .12);
    final schedule = '${automation.scheduleSummary} · ${automation.timezone}';
    final titleStyle = material.textTheme.titleMedium?.copyWith(
      fontWeight: FontWeight.w700,
      color: foreground,
    );
    final supporting = material.textTheme.bodySmall?.copyWith(color: muted);

    return Theme(
      data: material.copyWith(
        hoverColor: foreground.withValues(alpha: .05),
        focusColor: foreground.withValues(alpha: .18),
        highlightColor: foreground.withValues(alpha: .09),
        splashColor: Colors.transparent,
        expansionTileTheme: ExpansionTileThemeData(
          iconColor: muted,
          collapsedIconColor: muted,
          shape: const Border(),
          collapsedShape: const Border(),
        ),
      ),
      child: Scaffold(
        backgroundColor: surface,
        appBar: AppBar(
          backgroundColor: surface,
          foregroundColor: foreground,
          surfaceTintColor: Colors.transparent,
          scrolledUnderElevation: 0,
          toolbarHeight: 66,
          titleSpacing: 0,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(automation.name,
                  style: titleStyle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
              const SizedBox(height: 2),
              Tooltip(
                message: schedule,
                child: Text(schedule,
                    style: supporting,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
          actions: [
            _action('立即运行', Icons.play_circle_outline, () => _control('run')),
            _action(
              automation.enabled ? '暂停' : '恢复',
              automation.enabled
                  ? Icons.pause_circle_outline
                  : Icons.play_arrow_outlined,
              () => _control(automation.enabled ? 'pause' : 'resume'),
            ),
            _action('编辑任务', Icons.edit_outlined, _edit),
            _action('刷新', Icons.refresh, _load),
            const SizedBox(width: 8),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(1),
            child: Divider(height: 1, color: line),
          ),
        ),
        body: RefreshIndicator(
          onRefresh: () async {
            if (!blocked) await _load();
          },
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            children: [
              Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1000),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _taskContent(context),
                      if (detailError != null) ...[
                        const SizedBox(height: 8),
                        _banner(context, '任务详情刷新失败：$detailError'),
                      ],
                      if (actionError != null) ...[
                        const SizedBox(height: 8),
                        _banner(context, actionError!),
                      ],
                      const SizedBox(height: 26),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('运行记录', style: titleStyle),
                              if (!loading &&
                                  runError == null &&
                                  runs.length < 20) ...[
                                const SizedBox(width: 8),
                                Text('${runs.length}', style: supporting),
                              ],
                            ],
                          ),
                          Text(
                              automation.enabled
                                  ? automation.nextRunLabel
                                  : '已暂停',
                              style: supporting),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (loading)
                        LinearProgressIndicator(
                          minHeight: 2,
                          color: muted,
                          backgroundColor: line,
                        )
                      else if (runError != null)
                        _banner(context, '运行记录加载失败：$runError')
                      else if (runs.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Text('还没有运行记录', style: supporting),
                        )
                      else
                        for (final run in runs) ...[
                          _runTile(context, run),
                          const SizedBox(height: 8),
                        ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _action(String label, IconData icon, VoidCallback onPressed) {
    final theme = AppFlowyTheme.of(context);
    final foreground = theme.textColorScheme.primary;
    final narrow = MediaQuery.sizeOf(context).width < 480;
    return IconButton(
      tooltip: label,
      onPressed: blocked ? null : onPressed,
      style: IconButton.styleFrom(
        minimumSize: narrow ? const Size(36, 44) : null,
        padding: narrow ? EdgeInsets.zero : null,
        tapTargetSize: narrow ? MaterialTapTargetSize.shrinkWrap : null,
        foregroundColor: theme.textColorScheme.secondary,
        hoverColor: foreground.withValues(alpha: .05),
        focusColor: foreground.withValues(alpha: .18),
        highlightColor: foreground.withValues(alpha: .09),
      ),
      icon: Icon(icon, size: 19),
    );
  }

  Widget _taskContent(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final text = Theme.of(context).textTheme;
    final foreground = theme.textColorScheme.primary;
    final supporting =
        text.bodySmall?.copyWith(color: theme.textColorScheme.secondary);
    final instruction = automation.instruction;
    final hasInstruction = instruction.trim().isNotEmpty;
    final instructionStyle =
        text.bodyMedium?.copyWith(color: foreground, height: 1.65);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Color.alphaBlend(foreground.withValues(alpha: .03),
            theme.surfaceColorScheme.primary),
        borderRadius: const BorderRadius.all(Radius.circular(8)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('任务内容',
                style: text.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700, color: foreground)),
            const SizedBox(height: 4),
            Text(
              [
                automation.enabled ? '已启用' : '已暂停',
                automation.sessionMode == 'persistent' ? '沿用同一会话' : '每次新建会话',
              ].join(' · '),
              style: supporting,
            ),
            if (automation.pausedReason?.isNotEmpty == true) ...[
              const SizedBox(height: 4),
              Text('暂停原因：${automation.pausedReason}', style: supporting),
            ],
            if (automation.description.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(automation.description, style: supporting),
            ],
            const SizedBox(height: 14),
            LayoutBuilder(
              builder: (context, constraints) {
                final painter = TextPainter(
                  text: TextSpan(text: instruction, style: instructionStyle),
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                  maxLines: 4,
                )..layout(maxWidth: constraints.maxWidth);
                final long = painter.didExceedMaxLines;
                painter.dispose();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!hasInstruction)
                      Text(
                        loading ? '正在加载任务内容…' : '暂无任务内容',
                        style: supporting,
                      )
                    else if (long && !expanded)
                      Text(instruction,
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: instructionStyle)
                    else
                      SelectableText(instruction, style: instructionStyle),
                    if (long)
                      Center(
                        child: IconButton(
                          tooltip: expanded ? '收起任务内容' : '展开任务内容',
                          onPressed: () => setState(() => expanded = !expanded),
                          style: IconButton.styleFrom(
                            foregroundColor: theme.textColorScheme.secondary,
                            hoverColor: foreground.withValues(alpha: .05),
                            focusColor: foreground.withValues(alpha: .18),
                          ),
                          icon: Icon(
                              expanded ? Icons.expand_less : Icons.expand_more,
                              size: 18),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _runTile(BuildContext context, AgentAutomationRun run) {
    final failed = run.status == 'failed' || run.status == 'needs_attention';
    final theme = AppFlowyTheme.of(context);
    final color =
        failed ? theme.textColorScheme.error : theme.textColorScheme.secondary;
    return Material(
      color: theme.surfaceColorScheme.primary,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(8)),
        side: BorderSide(
            color: theme.textColorScheme.primary.withValues(alpha: .12)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 14),
        childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        leading: Icon(
          failed ? Icons.error_outline : Icons.check_circle_outline,
          color: color,
          size: 20,
        ),
        title: Row(
          children: [
            Text(run.statusLabel, style: TextStyle(color: color)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                run.startedLabel,
                style: Theme.of(context).textTheme.bodySmall,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (run.durationLabel.isNotEmpty)
              Text(
                run.durationLabel,
                style: Theme.of(context).textTheme.labelSmall,
              ),
          ],
        ),
        subtitle: run.error.isEmpty && run.answer.isEmpty
            ? null
            : Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  run.error.isNotEmpty ? run.error : run.answer,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
        children: [
          if (run.answer.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: SelectableText(run.answer),
            ),
          if (run.error.isNotEmpty) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                run.error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          ],
          if (run.cancellable)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: blocked
                    ? null
                    : () => _act(
                          (workspace) =>
                              widget.service.cancelRun(workspace, run.id),
                          updateList: true,
                        ),
                style: TextButton.styleFrom(
                    foregroundColor: theme.textColorScheme.secondary),
                icon: const Icon(Icons.stop_circle_outlined, size: 18),
                label: const Text('取消本次运行'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _banner(BuildContext context, String message) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.errorContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          message,
          style:
              TextStyle(color: Theme.of(context).colorScheme.onErrorContainer),
        ),
      );
}
