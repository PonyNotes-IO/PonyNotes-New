import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:markdown/markdown.dart' as md;

import '../application/agent_automation.dart';
import '../application/agent_automation_service.dart';
import '../application/agent_permissions.dart';
import 'agent_automation_result_dialog.dart';

/// The saved instructions and run history for one workspace automation.
class AgentAutomationDetailPage extends StatefulWidget {
  const AgentAutomationDetailPage({
    super.key,
    required this.service,
    required this.workspace,
    required this.automation,
    required this.nextRunBuilder,
    required this.onEdit,
    required this.onChanged,
    required this.onActingChanged,
    required this.pending,
    this.onBack,
  });

  final AgentAutomationService service;
  final Future<String> Function() workspace;
  final AgentAutomation automation;
  final Widget Function(AgentAutomation, TextStyle) nextRunBuilder;
  final Future<bool> Function(BuildContext, AgentAutomation) onEdit;
  final VoidCallback onChanged;
  final ValueChanged<bool> onActingChanged;
  final bool pending;
  final VoidCallback? onBack;

  @override
  State<AgentAutomationDetailPage> createState() =>
      _AgentAutomationDetailPageState();
}

class _AgentAutomationDetailPageState extends State<AgentAutomationDetailPage> {
  late AgentAutomation automation = widget.automation;
  List<AgentAutomationRun> runs = const [];
  int? runCount;
  bool loading = true;
  bool acting = false;
  bool expanded = false;
  String? detailError;
  String? runError;
  String? actionError;
  bool get blocked => loading || acting || widget.pending;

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
      if (mounted) {
        setState(() {
          runs = latest.items;
          runCount = latest.total ?? (runs.length < 20 ? runs.length : null);
        });
      }
    } catch (e) {
      if (mounted) setState(() => runError = agentDisplayText('$e'));
    }
  }

  Future<void> _act(
    Future<void> Function(String workspace) action, {
    bool updateList = false,
  }) async {
    if (blocked) return;
    final onActingChanged = widget.onActingChanged;
    onActingChanged(true);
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
      onActingChanged(false);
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
    final foreground = theme.textColorScheme.primary;
    final muted = Theme.of(context).brightness == Brightness.light
        ? const Color(0xFF666666)
        : theme.textColorScheme.secondary;
    final surface = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF191919)
        : theme.surfaceColorScheme.primary;
    final line = foreground.withValues(alpha: .07);
    final supporting = TextStyle(fontSize: 13, color: muted);
    final timezone =
        automation.timezone == 'Asia/Shanghai' ? '亚洲/上海' : automation.timezone;
    final schedule = '${automation.scheduleSummary} · $timezone';
    final statusColor =
        automation.enabled ? theme.textColorScheme.success : muted;

    return LayoutBuilder(
      builder: (context, constraints) {
        final inset = constraints.maxWidth >= 460 ? 38.0 : 16.0;
        return Material(
          color: surface,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.symmetric(horizontal: inset),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 17),
                      child: Row(
                        children: [
                          if (widget.onBack != null)
                            AFBackButton(onPressed: widget.onBack)
                          else ...[
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: foreground.withValues(alpha: .05),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(5),
                                child: Icon(Icons.schedule,
                                    size: 22, color: foreground),
                              ),
                            ),
                            const SizedBox(width: 12),
                          ],
                          Expanded(
                            child: Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 22,
                              runSpacing: 4,
                              children: [
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Tooltip(
                                      message: automation.name,
                                      child: Text(
                                        automation.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                            fontSize: 17,
                                            fontWeight: FontWeight.w600,
                                            color: foreground),
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Tooltip(
                                      message: schedule,
                                      child: Text(schedule,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: supporting),
                                    ),
                                  ],
                                ),
                                Tooltip(
                                  message: automation.enabled ? '暂停' : '恢复',
                                  child: Material(
                                    color: foreground.withValues(alpha: .04),
                                    borderRadius: BorderRadius.circular(20),
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(20),
                                      onTap: blocked
                                          ? null
                                          : () => _control(automation.enabled
                                              ? 'pause'
                                              : 'resume'),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 4),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(Icons.circle,
                                                size: 7, color: statusColor),
                                            const SizedBox(width: 5),
                                            Flexible(
                                                child: Text(
                                                    automation.enabled
                                                        ? '开启'
                                                        : '已暂停',
                                                    style: supporting)),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          _action('立即运行', Icons.play_circle_outline,
                              () => _control('run')),
                          _action('刷新运行记录', Icons.history, _load),
                          _action('编辑自动化', Icons.edit_outlined, _edit),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: line),
                  ],
                ),
              ),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () async {
                    if (!blocked) await _load();
                  },
                  child: ListView(
                    key: PageStorageKey(automation.id),
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(inset, 18, inset, 32),
                    children: [
                      _instructionCard(context),
                      if (detailError != null) ...[
                        const SizedBox(height: 8),
                        _banner(context, '详情刷新失败：$detailError'),
                      ],
                      if (actionError != null) ...[
                        const SizedBox(height: 8),
                        _banner(context, actionError!),
                      ],
                      const SizedBox(height: 28),
                      Padding(
                        padding: const EdgeInsets.only(left: 18),
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 12,
                          runSpacing: 4,
                          children: [
                            Text.rich(TextSpan(
                              text: '运行记录',
                              style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                  color: foreground),
                              children: [
                                if (!loading &&
                                    runError == null &&
                                    runCount != null)
                                  TextSpan(
                                      text: '  $runCount',
                                      style: supporting.copyWith(
                                          fontWeight: FontWeight.w400)),
                              ],
                            )),
                            widget.nextRunBuilder(automation, supporting),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      if (loading)
                        LinearProgressIndicator(
                            minHeight: 2, color: muted, backgroundColor: line)
                      else if (runError != null)
                        _banner(context, '运行记录加载失败：$runError')
                      else if (runs.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(left: 18),
                          child: Text('还没有运行记录', style: supporting),
                        )
                      else
                        for (final run in runs) ...[
                          Padding(
                            padding: const EdgeInsets.only(left: 18),
                            child: _runTile(context, run),
                          ),
                          const SizedBox(height: 31),
                        ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _action(String label, IconData icon, VoidCallback onPressed) {
    final theme = AppFlowyTheme.of(context);
    final foreground = theme.textColorScheme.primary;
    return AFIconButton(
      tooltip: label,
      onPressed: blocked ? null : onPressed,
      style: IconButton.styleFrom(
        minimumSize: const Size.square(40),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: foreground,
        hoverColor: foreground.withValues(alpha: .05),
        focusColor: foreground.withValues(alpha: .18),
        highlightColor: foreground.withValues(alpha: .09),
      ),
      icon: Icon(icon, size: 21),
    );
  }

  Widget _instructionCard(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final text = Theme.of(context).textTheme;
    final foreground = theme.textColorScheme.primary;
    final supporting = text.bodySmall
        ?.copyWith(fontSize: 13, color: theme.textColorScheme.secondary);
    final instruction = automation.instruction;
    final hasInstruction = instruction.trim().isNotEmpty;
    final instructionStyle = text.bodyMedium?.copyWith(
        fontSize: 15,
        color: foreground,
        height: 1.5,
        fontWeight: FontWeight.w500);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: dark ? const Color(0xFF282828) : const Color(0xFFF7F7F7),
        borderRadius: const BorderRadius.all(Radius.circular(12)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: LayoutBuilder(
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
                Row(
                  children: [
                    Expanded(
                      child: Text('执行内容',
                          style: text.titleSmall?.copyWith(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: foreground)),
                    ),
                    if (long)
                      AFIconButton(
                        tooltip: expanded ? '收起执行内容' : '展开执行内容',
                        onPressed: () => setState(() => expanded = !expanded),
                        visualDensity: VisualDensity.compact,
                        color: theme.textColorScheme.secondary,
                        icon: Icon(
                            expanded ? Icons.expand_less : Icons.expand_more,
                            size: 18),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  [
                    '需审批的操作会等待确认',
                    automation.sessionMode == 'persistent' ? '沿用同一会话' : '每次新对话',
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
                const SizedBox(height: 18),
                if (!hasInstruction)
                  Text(loading ? '正在加载执行内容…' : '暂无执行内容', style: supporting)
                else if (long && !expanded)
                  Text(instruction,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: instructionStyle)
                else
                  SelectableText(instruction, style: instructionStyle),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _runTile(BuildContext context, AgentAutomationRun run) {
    final theme = AppFlowyTheme.of(context);
    final colors = theme.textColorScheme;
    final failed = run.status == 'failed' || run.status == 'needs_attention';
    final succeeded = run.status == 'succeeded';
    final icon = failed
        ? Icons.error_outline
        : succeeded
            ? Icons.check_circle_outline
            : Icons.schedule;
    final statusColor = failed
        ? (Theme.of(context).brightness == Brightness.light
            ? const Color(0xFFDB3677)
            : const Color(0xFFFF8EB7))
        : succeeded
            ? colors.success
            : colors.secondary;
    final at =
        DateTime.tryParse(run.startedAt ?? run.scheduledAt ?? '')?.toLocal();
    final details = [
      switch (run.triggerKind) {
        'manual' => '手动',
        'schedule' => '按计划',
        'misfire' => '补跑',
        _ => '',
      },
      run.durationLabel,
    ].where((part) => part.isNotEmpty).join(' · ');
    final meta = [
      details,
      if (!failed && !succeeded) run.statusLabel,
    ].where((part) => part.isNotEmpty).join(' · ');
    final hasOutput = run.error.isNotEmpty || run.answer.isNotEmpty;
    final resultStyle = TextStyle(
      fontSize: 15,
      height: 1.5,
      fontWeight: FontWeight.w500,
      color: failed || run.error.isNotEmpty
          ? (Theme.of(context).brightness == Brightness.light
              ? const Color(0xFFCD211A)
              : colors.error)
          : colors.primary,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (at != null) ...[
          Text(DateFormat('yyyy 年 M 月 d 日').format(at),
              style: TextStyle(fontSize: 15, color: colors.secondary)),
          const SizedBox(height: 7),
        ],
        Row(
          children: [
            Tooltip(
                message: run.statusLabel,
                child: Icon(icon, size: 17, color: statusColor)),
            const SizedBox(width: 7),
            if (at != null) ...[
              Text(DateFormat('HH:mm').format(at),
                  style: TextStyle(fontSize: 15, color: colors.primary)),
              const SizedBox(width: 12),
            ],
            Flexible(
              child: Text(meta,
                  style: TextStyle(fontSize: 14, color: colors.secondary),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
        if (hasOutput)
          Padding(
            padding: const EdgeInsets.only(left: 24, top: 8),
            child: Material(
              color: Theme.of(context).brightness == Brightness.dark
                  ? const Color(0xFF282828)
                  : const Color(0xFFF7F7F7),
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                hoverColor: Theme.of(context).brightness == Brightness.dark
                    ? const Color(0xFF333333)
                    : colors.primary.withValues(alpha: .04),
                focusColor: colors.primary.withValues(alpha: .12),
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (_) => AgentAutomationResultDialog(
                    name: automation.name,
                    run: run,
                    icon: icon,
                    statusColor: statusColor,
                    metadata: [
                      if (at != null) DateFormat('yyyy-MM-dd HH:mm').format(at),
                      if (details.isNotEmpty) details,
                    ].join(' · '),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 19, 12, 19),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                            run.error.isNotEmpty
                                ? run.error
                                : _preview(run.answer),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: resultStyle),
                      ),
                      const SizedBox(width: 8),
                      Icon(Icons.arrow_outward,
                          size: 16,
                          color: colors.secondary,
                          semanticLabel: '查看完整结果'),
                    ],
                  ),
                ),
              ),
            ),
          ),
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
              style: TextButton.styleFrom(foregroundColor: colors.secondary),
              icon: const Icon(Icons.stop_circle_outlined, size: 18),
              label: const Text('取消本次运行'),
            ),
          ),
      ],
    );
  }

  String _preview(String answer) {
    // Only parse enough for the two-line history preview.
    final excerpt = answer.characters.take(320).toString();
    return md.Document(
      encodeHtml: false,
      extensionSet: md.ExtensionSet.gitHubFlavored,
    )
        .parseLines(excerpt.split('\n'))
        .map((node) => node.textContent.trim())
        .firstWhere((text) => text.isNotEmpty, orElse: () => excerpt);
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
