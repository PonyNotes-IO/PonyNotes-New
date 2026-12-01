import 'dart:async';

import 'package:appflowy/features/ai_internal/application/ai_provider_config.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../application/agent_automation.dart';
import '../application/agent_automation_service.dart';
import '../application/agent_internal_service.dart';
import '../application/agent_permissions.dart';

const _timezones = [
  'Asia/Shanghai',
  'Asia/Hong_Kong',
  'Asia/Taipei',
  'Asia/Tokyo',
  'Asia/Singapore',
  'UTC',
  'Europe/London',
  'America/New_York',
  'America/Los_Angeles',
];

const _cronPresets = {
  '每天 09:00': '0 9 * * *',
  '每天 18:00': '0 18 * * *',
  '工作日 09:00': '0 9 * * 1-5',
  '每周一 09:00': '0 9 * * 1',
  '每小时': '0 * * * *',
};

enum _Section {
  details('基本信息', Icons.edit_outlined),
  schedule('运行时间', Icons.schedule_outlined),
  execution('执行方式', Icons.shield_outlined),
  approval('审批与通知', Icons.notifications_none_outlined);

  const _Section(this.label, this.icon);
  final String label;
  final IconData icon;
}

class AgentAutomationEditor extends StatefulWidget {
  const AgentAutomationEditor({
    super.key,
    required this.service,
    required this.workspace,
    this.automation,
    this.initialInstruction = '',
    this.models,
  });

  final AgentAutomationService service;
  final Future<String> Function() workspace;
  final AgentAutomation? automation;
  final String initialInstruction;
  final Future<List<AiProviderConfig>> Function()? models;

  @override
  State<AgentAutomationEditor> createState() => _AgentAutomationEditorState();
}

class _AgentAutomationEditorState extends State<AgentAutomationEditor> {
  late final name = TextEditingController(text: widget.automation?.name ?? '');
  late final description =
      TextEditingController(text: widget.automation?.description ?? '');
  late final instruction = TextEditingController(
      text: widget.automation?.instruction ?? widget.initialInstruction);
  late final cron = TextEditingController(
      text: widget.automation?.triggerExpr.isNotEmpty == true
          ? widget.automation!.triggerExpr
          : _cronPresets.values.first);
  late final approvalTimeout = TextEditingController(
      text: widget.automation?.approvalTimeoutMinutes?.toString() ?? '');
  late String triggerType = widget.automation?.triggerType ?? 'cron';
  late String timezone = widget.automation?.timezone ?? _timezones.first;
  late String sessionMode = widget.automation?.sessionMode ?? 'per_run';
  late String misfirePolicy = widget.automation?.misfirePolicy ?? 'skip';
  late String overlapPolicy = widget.automation?.overlapPolicy ?? 'skip';
  late bool carryLastResult = widget.automation?.carryLastResult ?? false;
  late bool notifyOnSuccess = widget.automation?.notifyOnSuccess ?? true;
  late DateTime? onceAt =
      DateTime.tryParse(widget.automation?.triggerAt ?? '')?.toLocal();

  final internal = AgentInternalService();
  List<AiProviderConfig> models = const [];
  AiProviderConfig? model;
  bool loadingModels = true;
  String? modelError;
  bool saving = false;
  String? error;
  List<String> preview = const [];
  String? previewError;
  bool previewing = false;
  Timer? _previewTimer;
  int _previewVersion = 0;
  _Section section = _Section.details;

  bool get editing => widget.automation != null;

  @override
  void initState() {
    super.initState();
    _loadModels();
    _schedulePreview();
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    for (final controller in [
      name,
      description,
      instruction,
      cron,
      approvalTimeout
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _loadModels() async {
    try {
      final injected = widget.models;
      final loaded = injected != null
          ? await injected()
          : [
              ...await internal.models(),
              ...(await internal.customModels(await widget.workspace(),
                      personal: true))
                  .map(AgentInternalService.customConfig),
            ];
      if (mounted) setState(() => models = loaded);
    } catch (e) {
      if (mounted) setState(() => modelError = agentDisplayText('$e'));
    } finally {
      if (mounted) setState(() => loadingModels = false);
    }
  }

  Map<String, dynamic> _trigger() => triggerType == 'cron'
      ? {'type': 'cron', 'expr': cron.text.trim(), 'timezone': timezone}
      : {
          'type': 'once',
          'at': onceAt?.toUtc().toIso8601String(),
          'timezone':
              widget.automation?.triggerType == 'once' ? timezone : 'UTC'
        };

  String? _scheduleError() {
    if (triggerType == 'cron') {
      return cron.text.trim().isEmpty ? '请输入 Cron 表达式' : null;
    }
    if (onceAt == null || !onceAt!.isAfter(DateTime.now())) {
      return '请选择未来的运行时间';
    }
    return null;
  }

  void _changeSchedule(VoidCallback change) {
    setState(() {
      change();
      _schedulePreview();
    });
  }

  void _schedulePreview() {
    _previewTimer?.cancel();
    final version = ++_previewVersion;
    preview = const [];
    previewError = _scheduleError();
    previewing = previewError == null;
    if (!previewing) return;
    final trigger = _trigger();
    _previewTimer = Timer(
      const Duration(milliseconds: 300),
      () async {
        try {
          final next = await widget.service
              .validateTrigger(await widget.workspace(), trigger);
          if (!mounted || version != _previewVersion) return;
          setState(() {
            preview = next;
            previewError = next.isEmpty ? '这个计划没有下次运行时间' : null;
            previewing = false;
          });
        } catch (e) {
          if (!mounted || version != _previewVersion) return;
          setState(() {
            previewError = agentDisplayText('$e');
            previewing = false;
          });
        }
      },
    );
  }

  Future<void> _save() async {
    void showError(_Section target, String message) {
      setState(() {
        section = target;
        error = message;
      });
    }

    if (name.text.trim().isEmpty || instruction.text.trim().isEmpty) {
      showError(
          _Section.details, name.text.trim().isEmpty ? '请填写任务名称' : '请填写任务内容');
      return;
    }
    final scheduleError = _scheduleError();
    if (scheduleError != null) {
      showError(_Section.schedule, scheduleError);
      return;
    }
    final minutes = int.tryParse(approvalTimeout.text);
    if (approvalTimeout.text.isNotEmpty &&
        (minutes == null || minutes < 1 || minutes > 1440)) {
      showError(_Section.approval, '审批等待时间需在 1–1440 分钟之间');
      return;
    }
    setState(() {
      FocusScope.of(context).unfocus();
      saving = true;
      error = null;
    });
    try {
      final workspace = await widget.workspace();
      final trigger = _trigger();
      if (preview.isEmpty) {
        final next = await widget.service.validateTrigger(workspace, trigger);
        if (next.isEmpty) throw StateError('这个计划没有下次运行时间');
      }
      final selected = model ??
          (editing
              ? null
              : await internal.preferred(
                  workspaceId: workspace,
                ));
      final body = <String, dynamic>{
        ...?widget.automation?.toSaveBody(),
        'name': name.text.trim(),
        'description': description.text.trim(),
        'instruction': instruction.text.trim(),
        'trigger': trigger,
        'session_mode': sessionMode,
        'carry_last_result': carryLastResult,
        'misfire_policy': misfirePolicy,
        'overlap_policy': overlapPolicy,
        if (minutes != null) 'approval_timeout_minutes': minutes,
        'notify_on_success': notifyOnSuccess,
        'enabled': widget.automation?.enabled ?? true,
        if (selected != null)
          'model': AgentAutomationService.modelBody(selected),
      };
      if (editing) {
        await widget.service.update(workspace, widget.automation!.id, body);
      } else {
        await widget.service.create(workspace, body);
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = agentDisplayText('$e');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !saving,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
        backgroundColor: theme.surfaceColorScheme.primary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 1080,
          height: 780,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 680;
              final navigation = _navigation(wide);
              final content = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                        wide ? 40 : 20, wide ? 16 : 4, 12, 0),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(section.label,
                              style: Theme.of(context)
                                  .textTheme
                                  .headlineSmall
                                  ?.copyWith(fontWeight: FontWeight.w700)),
                        ),
                        IconButton(
                          tooltip: '关闭',
                          onPressed:
                              saving ? null : () => Navigator.pop(context),
                          icon: const Icon(Icons.close, size: 20),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      key: ValueKey(section),
                      padding: EdgeInsets.fromLTRB(
                          wide ? 40 : 20, 0, wide ? 40 : 20, 20),
                      children: [
                        ...switch (section) {
                          _Section.details => _details(wide),
                          _Section.schedule => _schedule(),
                          _Section.execution => _execution(),
                          _Section.approval => _approval(),
                        },
                      ],
                    ),
                  ),
                  Divider(height: 1, color: theme.borderColorScheme.primary),
                  Padding(
                    padding: EdgeInsets.symmetric(
                        horizontal: wide ? 40 : 16, vertical: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (error != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Semantics(
                                liveRegion: true,
                                child: Text(error!,
                                    style: TextStyle(color: colors.error))),
                          ),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              previewing
                                  ? '正在查看下次运行时间…'
                                  : preview.isEmpty
                                      ? '下次运行 · 未确定'
                                      : '下次运行 · ${_formatPreview(preview.first)}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                AFOutlinedTextButton.normal(
                                  text: '取消',
                                  disabled: saving,
                                  onTap: () => Navigator.pop(context),
                                ),
                                const SizedBox(width: 8),
                                AFFilledTextButton.primary(
                                  text: saving
                                      ? '正在保存…'
                                      : editing
                                          ? '保存'
                                          : '创建',
                                  disabled: saving,
                                  onTap: _save,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              );
              return FocusTraversalGroup(
                child: Theme(
                  data: Theme.of(context).copyWith(
                    inputDecorationTheme: InputDecorationTheme(
                      isDense: true,
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6)),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(6),
                        borderSide:
                            BorderSide(color: theme.borderColorScheme.primary),
                      ),
                    ),
                  ),
                  child: IgnorePointer(
                    ignoring: saving,
                    child: wide
                        ? Row(
                            children: [
                              SizedBox(width: 200, child: navigation),
                              VerticalDivider(
                                  width: 1,
                                  color: theme.borderColorScheme.primary),
                              Expanded(child: content),
                            ],
                          )
                        : Column(
                            children: [navigation, Expanded(child: content)]),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _navigation(bool wide) {
    final theme = AppFlowyTheme.of(context);
    Widget item(_Section target) => ListTile(
          dense: true,
          selected: section == target,
          selectedTileColor: theme.fillColorScheme.contentHover,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          leading: Icon(target.icon, size: 18),
          minLeadingWidth: 20,
          title: Text(target.label),
          onTap: () => setState(() {
            section = target;
            error = null;
          }),
        );
    Widget group(String title) => Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Text(title,
              style: Theme.of(context)
                  .textTheme
                  .labelMedium
                  ?.copyWith(color: theme.textColorScheme.secondary)),
        );
    return ColoredBox(
      color: Color.alphaBlend(
          theme.fillColorScheme.contentHover, theme.surfaceColorScheme.primary),
      child: wide
          ? ListView(
              padding: const EdgeInsets.all(8),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 12),
                  child: Text(editing ? '编辑自动化' : '新建自动化',
                      style: Theme.of(context)
                          .textTheme
                          .titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700)),
                ),
                Divider(height: 1, color: theme.borderColorScheme.primary),
                group('任务'),
                item(_Section.details),
                item(_Section.schedule),
                group('运行'),
                item(_Section.execution),
                item(_Section.approval),
              ],
            )
          : Padding(
              padding: const EdgeInsets.all(8),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final target in _Section.values)
                    ChoiceChip(
                      label: Text(target.label),
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      selected: section == target,
                      onSelected: (_) => setState(() {
                        section = target;
                        error = null;
                      }),
                    ),
                ],
              ),
            ),
    );
  }

  List<Widget> _details(bool wide) => [
        _help('任务由小马助手执行。写清楚要用哪些资料、结果如何输出。'),
        const SizedBox(height: 20),
        _field(
          '名称 *',
          TextField(
            controller: name,
            maxLength: 100,
            decoration:
                const InputDecoration(hintText: '例如：每周笔记摘要', counterText: ''),
          ),
          hint: '显示在任务列表与通知里。',
          wide: wide,
        ),
        const Divider(height: 16),
        _field(
          '运行模型',
          DropdownButtonFormField<AiProviderConfig>(
            initialValue: model,
            hint: Text(editing ? '保留已保存的模型' : '使用助手当前默认模型'),
            isExpanded: true,
            items: [
              DropdownMenuItem(
                  child: Text(editing ? '保留已保存的模型' : '使用助手当前默认模型')),
              for (final config
                  in (modelError == null ? models : const <AiProviderConfig>[]))
                DropdownMenuItem(
                    value: config,
                    child: Text(config.label, overflow: TextOverflow.ellipsis)),
            ],
            decoration: InputDecoration(
                helperText: loadingModels ? '正在加载…' : modelError,
                helperMaxLines: 3),
            onChanged:
                loadingModels ? null : (value) => setState(() => model = value),
          ),
          hint: editing ? '更换模型只影响后续运行。' : '创建时保存选定的运行模型。',
          wide: wide,
        ),
        const Divider(height: 16),
        _field(
          '任务 *',
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: instruction,
                maxLines: 6,
                maxLength: 20000,
                decoration:
                    const InputDecoration(hintText: '写清楚要做什么、用哪些资料、结果如何输出'),
              ),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _help('插入变量'),
                  for (final variable in [
                    '{{now}}',
                    '{{last_run_at}}',
                    '{{last_success_at}}',
                    '{{run_id}}',
                    '{{automation_name}}'
                  ])
                    ActionChip(
                      label:
                          Text(variable, style: const TextStyle(fontSize: 11)),
                      side: BorderSide.none,
                      padding: EdgeInsets.zero,
                      backgroundColor: AppFlowyTheme.of(context)
                          .fillColorScheme
                          .contentHover,
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        final selection = instruction.selection;
                        final start = selection.isValid
                            ? selection.start
                            : instruction.text.length;
                        final end = selection.isValid ? selection.end : start;
                        final updated =
                            instruction.text.replaceRange(start, end, variable);
                        if (updated.runes.length > 20000) return;
                        instruction.value = TextEditingValue(
                          text: updated,
                          selection: TextSelection.collapsed(
                              offset: start + variable.length),
                        );
                      },
                    ),
                ],
              ),
            ],
          ),
          hint: '运行时助手不能向你提问；需要审批的操作会暂停等待确认。',
        ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          initiallyExpanded: description.text.isNotEmpty,
          title: _help('描述（可选）'),
          children: [
            TextField(
              controller: description,
              maxLength: 500,
              maxLines: 2,
              decoration:
                  const InputDecoration(hintText: '一句话介绍这个任务', counterText: ''),
            ),
          ],
        ),
      ];

  List<Widget> _schedule() => [
        _help('设定什么时候运行。预览会按当前设备的时间显示。'),
        const SizedBox(height: 20),
        _field(
            '触发方式',
            _choose(triggerType, {'cron': '按计划重复', 'once': '只运行一次'},
                (value) => _changeSchedule(() => triggerType = value))),
        if (triggerType == 'cron') ...[
          _field(
            '运行计划',
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final entry in _cronPresets.entries)
                      ActionChip(
                          label: Text(entry.key),
                          onPressed: () =>
                              _changeSchedule(() => cron.text = entry.value)),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: cron,
                  onChanged: (_) => _changeSchedule(() {}),
                  decoration: const InputDecoration(
                      labelText: 'Cron 表达式',
                      helperText: '例如 0 17 * * 5 表示每周五 17:00'),
                ),
              ],
            ),
          ),
          _field(
            '时区',
            _choose(
                timezone,
                {
                  for (final zone in {..._timezones, timezone}) zone: zone
                },
                (value) => _changeSchedule(() => timezone = value)),
          ),
        ] else
          _field(
            '运行时间（设备时区）',
            OutlinedButton.icon(
              onPressed: _pickOnce,
              icon: const Icon(Icons.event_outlined, size: 18),
              label: Text(onceAt == null ? '选择日期和时间' : _format(onceAt!)),
            ),
          ),
        if (previewError != null) ...[
          Text(previewError!,
              style: TextStyle(color: Theme.of(context).colorScheme.error)),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => _changeSchedule(() {}),
              child: const Text('重新预览'),
            ),
          ),
        ] else if (preview.isNotEmpty)
          _help('接下来：${preview.map(_formatPreview).join('、')}'),
      ];

  List<Widget> _execution() => [
        _help('决定每次运行是否沿用上下文，以及错过或撞上前一次运行时怎么处理。'),
        const SizedBox(height: 20),
        _field(
            '会话',
            _choose(sessionMode, {'per_run': '每次新建会话', 'persistent': '沿用同一会话'},
                (value) => setState(() => sessionMode = value))),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('携带上次运行结果'),
          value: carryLastResult,
          onChanged: (value) => setState(() => carryLastResult = value),
        ),
        _field(
            '错过运行时间',
            _choose(misfirePolicy, {'skip': '跳过这次', 'run_once': '补跑一次'},
                (value) => setState(() => misfirePolicy = value))),
        _field(
            '上次还没运行完',
            _choose(overlapPolicy, {'skip': '跳过这次', 'queue': '排队等待'},
                (value) => setState(() => overlapPolicy = value))),
      ];

  List<Widget> _approval() => [
        _help('需要你批准的操作会暂停等待。'),
        const SizedBox(height: 20),
        _field(
          '审批等待时间',
          TextField(
            controller: approvalTimeout,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(4)
            ],
            decoration: InputDecoration(
                hintText:
                    editing && widget.automation?.approvalTimeoutMinutes != null
                        ? '留空保留原值'
                        : '留空使用默认值',
                suffixText: '分钟'),
          ),
          hint: '可设置 1–1440 分钟。',
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('运行成功后通知我'),
          value: notifyOnSuccess,
          onChanged: (value) => setState(() => notifyOnSuccess = value),
        ),
      ];

  Widget _choose(String value, Map<String, String> options,
          ValueChanged<String> onChanged) =>
      DropdownButtonFormField<String>(
        initialValue: value,
        isExpanded: true,
        items: [
          for (final entry in options.entries)
            DropdownMenuItem(value: entry.key, child: Text(entry.value))
        ],
        onChanged: (value) {
          if (value != null) onChanged(value);
        },
      );

  Widget _help(String value) => Text(
        value,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: AppFlowyTheme.of(context).textColorScheme.secondary),
      );

  Widget _field(String label, Widget child, {String? hint, bool wide = false}) {
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.titleSmall),
        if (hint != null) ...[const SizedBox(height: 4), _help(hint)],
      ],
    );
    final field = Semantics(label: label, child: child);
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: heading),
                const SizedBox(width: 20),
                Expanded(child: field)
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [heading, const SizedBox(height: 8), field],
            ),
    );
  }

  Future<void> _pickOnce() async {
    final now = DateTime.now();
    final last = now.add(const Duration(days: 365));
    final date = await showDatePicker(
      context: context,
      initialDate:
          onceAt != null && onceAt!.isAfter(now) && onceAt!.isBefore(last)
              ? onceAt!
              : now,
      firstDate: now,
      lastDate: last,
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
        context: context, initialTime: TimeOfDay.fromDateTime(onceAt ?? now));
    if (time == null || !mounted) return;
    _changeSchedule(() => onceAt =
        DateTime(date.year, date.month, date.day, time.hour, time.minute));
  }

  String _format(DateTime value) =>
      DateFormat('yyyy-MM-dd HH:mm').format(value);

  String _formatPreview(String value) {
    final time = DateTime.tryParse(value);
    return time == null ? value : _format(time.toLocal());
  }
}
