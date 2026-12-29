import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy/workspace/application/view/ai_chat_view_service.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:dotted_border/dotted_border.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../application/agent_automation.dart';
import '../application/agent_automation_service.dart';
import '../application/agent_conversations.dart';
import 'agent_automation_create_dialog.dart';
import 'agent_automation_editor.dart';
import 'agent_automation_detail_page.dart';
import 'ai_mode_button.dart';

/// Workspace list and details for scheduled Agent runs. WeKnora owns scheduling and execution;
/// this page only shows and controls what Cloud has scoped to the workspace.
class AgentAutomationsPage extends StatefulWidget {
  const AgentAutomationsPage({
    super.key,
    this.service,
    this.workspace,
    this.initialAutomationId,
    this.embedded = false,
  });

  final AgentAutomationService? service;
  final Future<String?> Function()? workspace;
  final String? initialAutomationId;
  final bool embedded;

  static Future<void> openHistory(
    BuildContext context, {
    required String workspaceId,
    required String automationId,
  }) =>
      Navigator.of(context, rootNavigator: true).push<void>(
        MaterialPageRoute(
          builder: (_) => AgentAutomationsPage(
            workspace: () async => workspaceId,
            initialAutomationId: automationId,
          ),
        ),
      );

  @override
  State<AgentAutomationsPage> createState() => _AgentAutomationsPageState();
}

class _AgentAutomationsPageState extends State<AgentAutomationsPage> {
  static const _tileRadius = BorderRadius.all(Radius.circular(8));
  static final _cardTime = DateFormat('yyyy/M/d HH:mm', 'en_US');
  static final _detailTime = DateFormat('yyyy-MM-dd HH:mm', 'en_US');
  final _previews = <(String, String), Future<List<String>>>{};

  late final service = widget.service ?? AgentAutomationService();
  Future<String?> Function() get workspace =>
      widget.workspace ?? AIChatViewService.getCurrentWorkspaceId;

  List<AgentAutomation> automations = const [];
  final busy = <String>{};
  bool loading = true;
  String? error;
  String? _loadedWorkspace;
  int _loadVersion = 0;
  int _detailVersion = 0;
  late String? selectedId = widget.initialAutomationId;
  late bool showCompactDetail = widget.initialAutomationId != null;
  final search = TextEditingController();
  String query = '';

  @override
  void initState() {
    super.initState();
    AgentAutomationService.createdInWorkspace.addListener(_onCreated);
    _load();
  }

  @override
  void dispose() {
    AgentAutomationService.createdInWorkspace.removeListener(_onCreated);
    search.dispose();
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
      _previews.clear();
      setState(() {
        automations = items;
        if ((widget.initialAutomationId == null ||
                selectedId != widget.initialAutomationId) &&
            !items.any((item) => item.id == selectedId)) {
          selectedId = items.firstOrNull?.id;
          showCompactDetail = false;
        }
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
    if (busy.contains(id)) return;
    setState(() => busy.add(id));
    try {
      await action();
      await _load();
      if (mounted && selectedId == id) setState(() => _detailVersion++);
    } catch (e) {
      if (!mounted) return;
      setState(() => error = '$e'.replaceFirst('Bad state: ', ''));
    } finally {
      if (mounted) setState(() => busy.remove(id));
    }
  }

  Future<void> _toggle(AgentAutomation automation) => _guard(
        automation.id,
        () async => service.update(
          await _workspace(),
          automation.id,
          automation.toSaveBody(enabledOverride: !automation.enabled),
        ),
      );

  Future<void> _run(AgentAutomation automation) => _guard(
        automation.id,
        () async => service.control(await _workspace(), automation.id, 'run'),
      );

  Future<void> _delete(AgentAutomation automation) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除自动化'),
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
      if (await _openEditor(initialInstruction: description) && mounted) {
        search.clear();
        setState(() => query = '');
      }
      return;
    }
    AgentConversations.requestedPrompt.value = (
      text: '请帮我创建以下自动化。缺少运行时间或时区时先问我；'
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

  @override
  Widget build(BuildContext context) {
    final material = Theme.of(context);
    final theme = AppFlowyTheme.of(context);
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
      ),
      child: ColoredBox(
        color: material.brightness == Brightness.dark
            ? const Color(0xFF191919)
            : theme.surfaceColorScheme.primary,
        child: body,
      ),
    );
    return widget.embedded
        ? surface
        : Scaffold(
            appBar: widget.initialAutomationId == null
                ? null
                : AppBar(title: const Text('自动化')),
            body: SafeArea(child: surface),
          );
  }

  Widget _header(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 19, 24, 15),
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
                        ?.copyWith(fontSize: 19, fontWeight: FontWeight.w700)),
              ),
              AFOutlinedIconTextButton.normal(
                onTap: _newAutomation,
                disabled: loading,
                iconBuilder: (_, __, ___) => const Icon(Icons.add, size: 18),
                text: '新建自动化',
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '让小马助手按计划运行，运行结果和待审批事项会通知你。',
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
              AFIconButton(
                tooltip: '重试加载列表',
                icon: const Icon(Icons.refresh, size: 18),
                onPressed: loading ? null : _load,
              ),
              AFIconButton(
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
    final selected =
        automations.where((item) => item.id == selectedId).firstOrNull;
    if (selected == null && selectedId != null) {
      return Center(
        child: error == null ? const Text('此自动化已不存在或你无权查看。') : null,
      );
    }
    if (selected == null) {
      return ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          _header(context),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Align(
              alignment: Alignment.topLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 342),
                child: _createCard(context),
              ),
            ),
          ),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final split = constraints.maxWidth >= 720;
        final showDetail = split || showCompactDetail;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (split)
              SizedBox(width: 256, child: _list(context))
            else if (!showCompactDetail)
              Expanded(child: _list(context)),
            if (split)
              VerticalDivider(
                width: 1,
                color: _feedback(AppFlowyTheme.of(context), .10),
              ),
            if (showDetail)
              Expanded(
                child: AgentAutomationDetailPage(
                  key: ValueKey((selected.id, _detailVersion)),
                  service: service,
                  workspace: _workspace,
                  automation: selected,
                  nextRunBuilder: _nextRun,
                  onBack: split ||
                          (!widget.embedded &&
                              widget.initialAutomationId != null)
                      ? null
                      : () => setState(() => showCompactDetail = false),
                  onEdit: (context, latest) =>
                      _openEditor(dialogContext: context, automation: latest),
                  onChanged: _load,
                  pending: busy.contains(selected.id),
                  onActingChanged: (acting) {
                    if (!mounted) return;
                    setState(() {
                      if (acting) {
                        busy.add(selected.id);
                      } else {
                        busy.remove(selected.id);
                      }
                    });
                  },
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _list(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final filtered = automations
        .where(
          (item) => item.name.toLowerCase().contains(query),
        )
        .toList(growable: false);
    final searchBorder = OutlineInputBorder(
      borderRadius: _tileRadius,
      borderSide: BorderSide(color: _feedback(theme, .10)),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '自动化',
                  style: TextStyle(
                    color: theme.textColorScheme.primary,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              AFIconButton(
                tooltip: '新建自动化',
                onPressed: loading ? null : _newAutomation,
                icon: const Icon(Icons.add, size: 20),
                color: theme.textColorScheme.secondary,
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: search,
            onChanged: (value) =>
                setState(() => query = value.trim().toLowerCase()),
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              hintText: '搜索自动化',
              hintStyle: TextStyle(color: theme.textColorScheme.tertiary),
              prefixIcon: Icon(Icons.search,
                  size: 17, color: theme.textColorScheme.tertiary),
              prefixIconConstraints: const BoxConstraints(minWidth: 32),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
              isDense: true,
              enabledBorder: searchBorder,
              border: searchBorder,
              focusedBorder: searchBorder.copyWith(
                borderSide: BorderSide(color: theme.textColorScheme.secondary),
              ),
            ),
          ),
          const SizedBox(height: 18),
          if (filtered.isEmpty)
            Text('没有匹配的自动化',
                style: TextStyle(color: theme.textColorScheme.secondary))
          else
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.only(bottom: 16),
                itemCount: filtered.length,
                separatorBuilder: (_, __) => const SizedBox(height: 14),
                itemBuilder: (context, index) =>
                    _tile(context, filtered[index]),
              ),
            ),
        ],
      ),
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
    bool selected = false,
    Color? backgroundColor,
    Color? borderColor,
  }) {
    final theme = AppFlowyTheme.of(context);
    final surface = backgroundColor ?? theme.surfaceColorScheme.primary;
    final frame = Material(
      color: selected && backgroundColor == null
          ? Color.alphaBlend(_feedback(theme, .025), surface)
          : surface,
      shape: RoundedRectangleBorder(
        borderRadius: _tileRadius,
        side: dashed
            ? BorderSide.none
            : BorderSide(
                color: borderColor ??
                    _feedback(theme, selected ? .17 : .10),
              ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Semantics(
        label: label,
        selected: dashed ? null : selected,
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
        padding: const EdgeInsets.symmetric(vertical: 25, horizontal: 12),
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
              style: text.bodyMedium
                  ?.copyWith(color: theme.textColorScheme.secondary),
            ),
          ],
        ),
      ),
    );
  }

  Widget _nextRun(AgentAutomation automation, TextStyle style,
      {bool compact = false}) {
    Widget text(String label) => Text(label,
        maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    Widget formatted(DateTime time) => text(compact
        ? '下次 ${_cardTime.format(time.toLocal())}'
        : '下次运行 ${_detailTime.format(time.toLocal())}');

    final next = DateTime.tryParse(automation.nextRunAt ?? '');
    if (next != null) return formatted(next);
    if (automation.triggerType != 'cron' || automation.triggerExpr.isEmpty) {
      if (!compact) return const SizedBox.shrink();
      final once = DateTime.tryParse(automation.triggerAt);
      return once == null ? text('尚未排期') : formatted(once);
    }

    // Paused rules can lack a scheduled run. Share the editor's preview across
    // visible cards and details until the workspace list is refreshed.
    final preview = _previews.putIfAbsent(
      (automation.triggerExpr, automation.timezone),
      () => service.validateTrigger(_loadedWorkspace!, automation.trigger),
    );
    return FutureBuilder<List<String>>(
      future: preview,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return text('正在获取下次时间…');
        }
        if (snapshot.hasError) return text('暂时无法预览');
        final time = DateTime.tryParse(snapshot.data?.firstOrNull ?? '');
        if (time == null) return text('尚未排期');
        return Tooltip(
          message: automation.enabled ? '按运行规则预览' : '按运行规则预览，暂停期间不会执行',
          child: formatted(time),
        );
      },
    );
  }

  Widget _tile(BuildContext context, AgentAutomation automation) {
    final theme = AppFlowyTheme.of(context);
    final colors = theme.textColorScheme;
    final busyNow = busy.contains(automation.id);
    final status = automation.activeRunStatus ?? automation.lastRunStatus;
    final alert = automation.consecutiveFailures >= 3;
    final badge = switch (status) {
      'failed' ||
      'needs_attention' ||
      'queued' ||
      'running' ||
      'awaiting_approval' =>
        AgentAutomationRun.labelOf(status!),
      _ => null,
    };
    final badgeColor = status == 'failed' || status == 'needs_attention'
        ? (Theme.of(context).brightness == Brightness.dark
            ? const Color(0xFFFF8EB7)
            : const Color(0xFFC62867))
        : colors.secondary;
    final stateColor = automation.enabled ? colors.success : colors.tertiary;
    final once = automation.triggerType == 'once';
    final dark = Theme.of(context).brightness == Brightness.dark;
    final abnormal = (automation.pausedReason?.isNotEmpty ?? false)
        ? automation.pausedReason!
        : (alert ? '连续 ${automation.consecutiveFailures} 次运行失败' : null);
    return _card(
      context: context,
      label: '查看${automation.name}的详情',
      selected: automation.id == selectedId,
      backgroundColor:
          dark ? const Color(0xFF191919) : const Color(0xFFFFFFFF),
      borderColor: dark ? const Color(0xFF3A3A3A) : const Color(0xFFE5E5E5),
      onTap: busyNow
          ? null
          : () {
              FocusManager.instance.primaryFocus?.unfocus();
              setState(() {
                selectedId = automation.id;
                showCompactDetail = true;
              });
            },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 8, 7),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.schedule, size: 20, color: colors.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Tooltip(
                    message: automation.name,
                    child: Text(
                      automation.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: colors.primary,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          height: 1.3),
                    ),
                  ),
                ),
                if (busyNow)
                  const Padding(
                    padding: EdgeInsets.all(8),
                    child: SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else
                  _AutomationMenu(
                    key: ValueKey(automation.id),
                    onRun: () => _run(automation),
                    onEdit: () => _editFromList(automation),
                    onDelete: () => _delete(automation),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Flexible(
                  child: Tooltip(
                    message: automation.scheduleLabel,
                    child: Text(
                      once ? '仅一次' : automation.scheduleSummary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        color: colors.secondary,
                      ),
                    ),
                  ),
                ),
                if (badge != null && !(alert && status == 'failed')) ...[
                  const SizedBox(width: 8),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: .10),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      child: Text(badge,
                          style: TextStyle(
                              fontSize: 11,
                              color: badgeColor,
                              fontWeight: FontWeight.w600)),
                    ),
                  ),
                ],
              ],
            ),
            if (abnormal != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(abnormal,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: dark
                            ? const Color(0xFFFF7A59)
                            : const Color(0xFFE5533D))),
              ),
            SizedBox(height: abnormal != null ? 10 : 8),
            Row(
              children: [
                Expanded(
                  child: _nextRun(
                    automation,
                    TextStyle(fontSize: 12, color: colors.secondary),
                    compact: true,
                  ),
                ),
                const SizedBox(width: 6),
                Tooltip(
                  message: automation.enabled ? '停用自动化' : '启用自动化',
                  child: InkWell(
                    onTap: busyNow ? null : () => _toggle(automation),
                    borderRadius: BorderRadius.circular(5),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Icon(Icons.circle, size: 7, color: stateColor),
                          const SizedBox(width: 5),
                          Text(automation.enabled ? '开启' : '已暂停',
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: automation.enabled
                                      ? stateColor
                                      : colors.secondary)),
                        ],
                      ),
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

  Future<void> _editFromList(AgentAutomation automation) async {
    if (await _openEditor(automation: automation) &&
        mounted &&
        selectedId == automation.id) {
      setState(() => _detailVersion++);
    }
  }
}

class _AutomationMenu extends StatefulWidget {
  const _AutomationMenu({
    super.key,
    required this.onRun,
    required this.onEdit,
    required this.onDelete,
  });

  final VoidCallback onRun;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  State<_AutomationMenu> createState() => _AutomationMenuState();
}

class _AutomationMenuState extends State<_AutomationMenu> {
  final _popover = AFPopoverController();

  @override
  void dispose() {
    _popover.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final colors = theme.textColorScheme;
    return AFPopover(
      controller: _popover,
      anchor: const AFAnchorAuto(
        targetAnchor: Alignment.bottomRight,
        followerAnchor: Alignment.bottomLeft,
        offset: Offset(0, 4),
      ),
      padding: EdgeInsets.zero,
      decoration: const BoxDecoration(),
      popover: (_) => FocusScope(
        autofocus: true,
        child: AFMenu(
          key: const ValueKey('automation-card-menu'),
          width: 176,
          children: [
            _item('立即运行', Icons.play_circle_outline, widget.onRun),
            _item('编辑', Icons.edit_outlined, widget.onEdit),
            Divider(
                height: 12,
                thickness: 1,
                color: theme.borderColorScheme.primary),
            _item(
              '删除',
              Icons.delete_outline,
              widget.onDelete,
              iconColor: Theme.of(context).brightness == Brightness.dark
                  ? const Color(0xFFFF8EB7)
                  : const Color(0xFFE82C76),
            ),
          ],
        ),
      ),
      child: AFIconButton(
        tooltip: '更多',
        onPressed: _popover.toggle,
        style: IconButton.styleFrom(
          minimumSize: const Size.square(32),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          foregroundColor: colors.tertiary,
        ),
        icon: const Icon(Icons.more_vert, size: 17),
      ),
    );
  }

  Widget _item(
    String title,
    IconData icon,
    VoidCallback onTap, {
    Color? iconColor,
  }) {
    final colors = AppFlowyTheme.of(context).textColorScheme;
    return AFMenuItem(
      leading: Icon(icon, size: 17, color: iconColor ?? colors.primary),
      title: Text(
        title,
        style: Theme.of(context).textTheme.bodyLarge?.copyWith(
              color: colors.primary,
              fontSize: 16,
              fontWeight: FontWeight.w600,
              height: 1.35,
            ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 7),
      onTap: () {
        _popover.hide();
        onTap();
      },
    );
  }
}
