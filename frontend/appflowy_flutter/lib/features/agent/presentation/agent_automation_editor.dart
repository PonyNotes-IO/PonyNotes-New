import 'dart:async';

import 'package:appflowy/features/ai_internal/application/ai_provider_config.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoSwitch;
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:table_calendar/table_calendar.dart';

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

enum _Frequency {
  daily('每天'),
  weekdays('工作日'),
  weekly('每周'),
  monthly('每月'),
  hourly('每小时'),
  once('仅一次'),
  custom('自定义 cron');

  const _Frequency(this.label);
  final String label;
}

const _weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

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
          : '');
  late final approvalTimeout = TextEditingController(
      text: widget.automation?.approvalTimeoutMinutes?.toString() ?? '');
  _Frequency frequency = _Frequency.daily;
  bool scheduleEdited = false;
  TimeOfDay runTime = const TimeOfDay(hour: 9, minute: 0);
  final days = <int>{1};
  late final duration = TextEditingController(
      text: widget.automation?.maxDurationMinutes?.toString() ?? '');
  final monthDay = TextEditingController(text: '1');
  final hourMinute = TextEditingController(text: '0');

  bool get once => frequency == _Frequency.once;
  String get cronExpression {
    if (editing && !scheduleEdited)
      return widget.automation!.triggerExpr.trim();
    final time = '${runTime.minute} ${runTime.hour}';
    return switch (frequency) {
      _Frequency.daily => '$time * * *',
      _Frequency.weekdays => '$time * * 1-5',
      _Frequency.weekly => '$time * * ${(days.toList()..sort()).join(',')}',
      _Frequency.monthly => '$time ${int.tryParse(monthDay.text)} * *',
      _Frequency.hourly => '${int.tryParse(hourMinute.text)} * * * *',
      _Frequency.custom => cron.text.trim(),
      _Frequency.once => '',
    };
  }

  void _readSavedSchedule() {
    if (widget.automation?.triggerType == 'once') {
      frequency = _Frequency.once;
      return;
    }
    if (!editing) return;
    final expr = cron.text.trim().split(RegExp(r'\s+'));
    frequency = _Frequency.custom;
    if (expr.length != 5 || expr[3] != '*') return;
    final minute = int.tryParse(expr[0]);
    if (minute == null || minute < 0 || minute > 59) return;
    if (expr[1] == '*' && expr[2] == '*' && expr[4] == '*') {
      frequency = _Frequency.hourly;
      hourMinute.text = '$minute';
      return;
    }
    final hour = int.tryParse(expr[1]);
    if (hour == null || hour < 0 || hour > 23) return;
    runTime = TimeOfDay(hour: hour, minute: minute);
    if (expr[2] == '*') {
      if (expr[4] == '*') {
        frequency = _Frequency.daily;
      } else if (expr[4] == '1-5') {
        frequency = _Frequency.weekdays;
      } else if (RegExp(r'^[0-6](,[0-6])*$').hasMatch(expr[4])) {
        frequency = _Frequency.weekly;
        days
          ..clear()
          ..addAll(expr[4].split(',').map(int.parse));
      }
    } else if (expr[4] == '*') {
      final day = int.tryParse(expr[2]);
      if (day != null && day >= 1 && day <= 31) {
        frequency = _Frequency.monthly;
        monthDay.text = '$day';
      }
    }
  }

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
    _readSavedSchedule();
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
      monthDay,
      hourMinute,
      duration,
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

  Map<String, dynamic> _trigger() => !once
      ? {'type': 'cron', 'expr': cronExpression, 'timezone': timezone}
      : {
          'type': 'once',
          'at': onceAt?.toUtc().toIso8601String(),
          'timezone':
              widget.automation?.triggerType == 'once' ? timezone : 'UTC'
        };

  String? _scheduleError() {
    return switch (frequency) {
      _Frequency.once when onceAt?.isAfter(DateTime.now()) != true =>
        '请选择未来的运行时间',
      _Frequency.custom when cron.text.trim().isEmpty => '请输入 Cron 表达式',
      _Frequency.weekly when days.isEmpty => '请至少选择一天',
      _Frequency.monthly when !_inRange(monthDay.text, 1, 31) => '请输入 1–31 日',
      _Frequency.hourly when !_inRange(hourMinute.text, 0, 59) => '请输入 0–59 分钟',
      _ => null,
    };
  }

  bool _inRange(String text, int min, int max) {
    final value = int.tryParse(text);
    return value != null && value >= min && value <= max;
  }

  void _changeSchedule(VoidCallback change) {
    setState(() {
      change();
      scheduleEdited = true;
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
          _Section.details, name.text.trim().isEmpty ? '请填写名称' : '请填写执行内容');
      return;
    }
    final scheduleError = _scheduleError();
    if (scheduleError != null) {
      showError(_Section.schedule, scheduleError);
      return;
    }
    final maxDuration = int.tryParse(duration.text);
    if (duration.text.isNotEmpty && !_inRange(duration.text, 1, 240)) {
      showError(_Section.execution, '单次运行时长上限需在 1–240 分钟之间');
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
        if (maxDuration != null)
          'limits': {'max_duration_minutes': maxDuration},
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
    final material = Theme.of(context);
    final colors = material.colorScheme;
    final inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: _line),
    );
    return PopScope(
      canPop: !saving,
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        backgroundColor: _dark ? const Color(0xFF191919) : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 1024,
          height: 640,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 900;
              final navigation = _navigation(wide);
              final content = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: ListView(
                      key: ValueKey(section),
                      padding: EdgeInsets.fromLTRB(
                          wide ? 32 : 20, wide ? 18 : 16, wide ? 32 : 20, 24),
                      children: [
                        Text(section.label,
                            style: _text(24, 32, FontWeight.w600)),
                        const SizedBox(height: 4),
                        ...switch (section) {
                          _Section.details => _details(wide),
                          _Section.schedule => _schedule(wide),
                          _Section.execution => _execution(wide),
                          _Section.approval => _approval(wide),
                        },
                      ],
                    ),
                  ),
                  Divider(height: 1, color: _line),
                  Padding(
                    padding: EdgeInsets.symmetric(
                        horizontal: wide ? 32 : 16, vertical: 12),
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
                          spacing: 12,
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
                              style:
                                  _text(14, 20, FontWeight.w400, color: _muted),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                OutlinedButton(
                                  onPressed: saving
                                      ? null
                                      : () => Navigator.pop(context),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: _ink,
                                    minimumSize: const Size(98, 38),
                                    side: BorderSide(
                                        color: _muted.withValues(alpha: .38)),
                                    shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(10)),
                                  ),
                                  child: const Text('取消'),
                                ),
                                const SizedBox(width: 20),
                                FilledButton(
                                  onPressed: saving ? null : _save,
                                  style: FilledButton.styleFrom(
                                    foregroundColor: Colors.white,
                                    backgroundColor: const Color(0xFFFF3800),
                                    minimumSize: const Size(98, 38),
                                    shape: RoundedRectangleBorder(
                                        borderRadius:
                                            BorderRadius.circular(10)),
                                  ),
                                  child: Text(saving
                                      ? '正在保存…'
                                      : editing
                                          ? '保存'
                                          : '创建'),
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
                  data: material.copyWith(
                    colorScheme:
                        colors.copyWith(primary: _accent, secondary: _accent),
                    hoverColor: _hover,
                    focusColor: _focus,
                    highlightColor: _hover,
                    splashColor: Colors.transparent,
                    splashFactory: NoSplash.splashFactory,
                    textSelectionTheme: TextSelectionThemeData(
                      cursorColor: _accent,
                      selectionColor: _accent.withValues(alpha: .20),
                      selectionHandleColor: _accent,
                    ),
                    iconButtonTheme: IconButtonThemeData(
                      style: ButtonStyle(
                        overlayColor: WidgetStateProperty.resolveWith(
                            (states) => states.contains(WidgetState.focused)
                                ? _focus
                                : states.contains(WidgetState.hovered) ||
                                        states.contains(WidgetState.pressed)
                                    ? _hover
                                    : Colors.transparent),
                      ),
                    ),
                    expansionTileTheme: ExpansionTileThemeData(
                      iconColor: _muted,
                      collapsedIconColor: _muted,
                      textColor: _ink,
                      collapsedTextColor: _muted,
                      shape: const Border(),
                      collapsedShape: const Border(),
                    ),
                    textTheme: material.textTheme.copyWith(
                      bodyLarge: _text(14, 20, FontWeight.w400),
                    ),
                    inputDecorationTheme: InputDecorationTheme(
                      filled: true,
                      fillColor: _fieldSurface,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      hintStyle: _text(14, 20, FontWeight.w400, color: _muted),
                      border: inputBorder,
                      enabledBorder: inputBorder,
                      focusedBorder: inputBorder.copyWith(
                          borderSide: BorderSide(
                              color: _theme.borderColorScheme.primaryHover)),
                    ),
                  ),
                  child: IgnorePointer(
                    ignoring: saving,
                    child: wide
                        ? Row(
                            children: [
                              SizedBox(width: 204, child: navigation),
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

  AppFlowyThemeData get _theme => AppFlowyTheme.of(context);
  bool get _dark => Theme.of(context).brightness == Brightness.dark;
  Color get _ink =>
      _dark ? _theme.textColorScheme.primary : const Color(0xFF333333);
  Color get _muted =>
      _dark ? _theme.textColorScheme.secondary : const Color(0xFF666666);
  Color get _fieldSurface =>
      _dark ? const Color(0xFF282828) : const Color(0xFFF7F7F7);
  Color get _line =>
      _dark ? _theme.borderColorScheme.primary : const Color(0xFFF2F2F2);
  Color get _hover => _theme.fillColorScheme.contentHover;
  Color get _focus => _ink.withValues(alpha: .14);
  Color get _accent =>
      _dark ? const Color(0xFFFF8A69) : const Color(0xFFD83308);

  TextStyle _text(double size, double line, FontWeight weight,
          {Color? color}) =>
      Theme.of(context).textTheme.bodyMedium!.copyWith(
            fontSize: size,
            height: line / size,
            fontWeight: weight,
            color: color ?? _ink,
            letterSpacing: 0,
          );

  Widget _navigation(bool wide) {
    void select(_Section target) => setState(() {
          section = target;
          error = null;
        });

    Widget item(_Section target) {
      final selected = section == target;
      final radius = BorderRadius.circular(10);
      return Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: selected
              ? (_dark
                  ? _theme.fillColorScheme.contentHover
                  : const Color(0xFFEEECEB))
              : Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            onTap: () => select(target),
            borderRadius: radius,
            hoverColor: _hover,
            focusColor: _focus,
            splashFactory: NoSplash.splashFactory,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              child: Row(
                children: [
                  Icon(target.icon, size: 20, color: selected ? _ink : _muted),
                  const SizedBox(width: 8),
                  Expanded(
                      child: Text(target.label,
                          style: _text(14, 20,
                              selected ? FontWeight.w600 : FontWeight.w400))),
                ],
              ),
            ),
          ),
        ),
      );
    }

    Widget group(String title) => Padding(
          padding: const EdgeInsets.fromLTRB(10, 12, 10, 4),
          child: _help(title),
        );

    return ColoredBox(
      color: _dark ? const Color(0xFF202020) : const Color(0xFFF5F5F5),
      child: wide
          ? ListView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 18, 10, 14),
                  child: Text(editing ? '编辑自动化' : '新建自动化',
                      style: _text(20, 28, FontWeight.w600)),
                ),
                Divider(height: 1, color: _line),
                group('自动化'),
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
                    _pill(
                        target.label, section == target, () => select(target)),
                ],
              ),
            ),
    );
  }

  Widget _pill(String label, bool selected, VoidCallback onTap) => Semantics(
        selected: selected,
        button: true,
        child: AFBaseButton(
          onTap: onTap,
          borderRadius: 24,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
          borderColor: (_, hover, __, focused) => selected
              ? _accent.withValues(alpha: .75)
              : hover || focused
                  ? _theme.borderColorScheme.primaryHover
                  : _line,
          ringColor: (_, __, ___, ____) => _focus,
          backgroundColor: (_, hovering, __) => selected
              ? Color.alphaBlend(
                  _accent.withValues(alpha: hovering ? .09 : .055),
                  _theme.surfaceColorScheme.primary)
              : hovering
                  ? Color.alphaBlend(_hover, _fieldSurface)
                  : _fieldSurface,
          builder: (_, __, ___) => Text(label,
              style: _text(16, 22, selected ? FontWeight.w600 : FontWeight.w400,
                  color: selected ? _accent : _muted)),
        ),
      );

  List<Widget> _details(bool wide) => [
        _help('小马助手会按你的配置运行。写清楚要用哪些资料、结果如何输出。'),
        const SizedBox(height: 18),
        _field(
          '名称',
          TextField(
            controller: name,
            maxLength: 100,
            decoration:
                const InputDecoration(hintText: '例如：每周笔记摘要', counterText: ''),
          ),
          requiredField: true,
          hint: '显示在自动化列表与通知里。',
          wide: wide,
        ),
        _field(
          '运行模型',
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _EditorSelect<AiProviderConfig?>(
                key: const ValueKey('automation-model-select'),
                value: model,
                options: {
                  null: editing ? '保留已保存的模型' : '使用助手当前默认模型',
                  if (modelError == null)
                    for (final config in models) config: config.label,
                },
                onChanged: loadingModels
                    ? null
                    : (value) => setState(() => model = value),
                textStyle: _text(14, 20, FontWeight.w400),
                fill: _fieldSurface,
                border: _line,
              ),
              if (loadingModels || modelError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: _help(loadingModels ? '正在加载…' : modelError!),
                ),
            ],
          ),
          hint: '默认沿用助手的模型设置，也可以单独指定。委派给其他智能体时，由对方使用自己的模型。修改仅影响后续运行。',
          wide: wide,
        ),
        _field(
          '执行内容',
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Stack(
                alignment: AlignmentDirectional.bottomEnd,
                children: [
                  TextField(
                    controller: instruction,
                    maxLines: 5,
                    style: _text(14, 20, FontWeight.w400),
                    maxLength: 20000,
                    decoration: const InputDecoration(
                        contentPadding: EdgeInsets.fromLTRB(18, 14, 18, 34),
                        hintText: '写清楚要做什么、用哪些资料、结果如何输出'),
                    buildCounter: (_,
                            {required currentLength,
                            required isFocused,
                            maxLength}) =>
                        null,
                  ),
                  PositionedDirectional(
                    end: 12,
                    bottom: 8,
                    child: IgnorePointer(
                      child: ValueListenableBuilder(
                        valueListenable: instruction,
                        builder: (_, value, __) =>
                            _help('${value.text.characters.length}/20000'),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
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
                    AFBaseButton(
                      borderRadius: 6,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 4),
                      borderColor: (_, __, ___, ____) => Colors.transparent,
                      ringColor: (_, __, ___, ____) => _focus,
                      backgroundColor: (_, hover, __) => hover
                          ? Color.alphaBlend(_hover, _fieldSurface)
                          : _fieldSurface,
                      builder: (_, __, ___) => Text(variable,
                          style: _text(14, 20, FontWeight.w400, color: _muted)),
                      onTap: () {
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
          requiredField: true,
          separator: false,
          hint: '运行时助手不能向你提问，需要审批的操作会暂停等待确认。',
        ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          initiallyExpanded: description.text.isNotEmpty,
          title: _help('描述（可选）'),
          visualDensity: VisualDensity.compact,
          shape: const Border(),
          collapsedShape: const Border(),
          children: [
            TextField(
              controller: description,
              maxLength: 500,
              maxLines: 2,
              decoration: const InputDecoration(
                  hintText: '一句话介绍这项自动化', counterText: ''),
            ),
          ],
        ),
      ];

  List<Widget> _schedule(bool wide) => [
        _help('设置什么时候运行。两次运行至少间隔 5 分钟。'),
        const SizedBox(height: 18),
        _field(
          '重复频率',
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              for (final target in _Frequency.values)
                _pill(target.label, frequency == target, () {
                  if (target != frequency) {
                    _changeSchedule(() => frequency = target);
                  }
                }),
            ],
          ),
          requiredField: true,
          verticalPadding: 18,
        ),
        if (frequency == _Frequency.weekly)
          _field(
            '星期',
            Wrap(
              alignment: wide ? WrapAlignment.end : WrapAlignment.start,
              spacing: 12,
              runSpacing: 4,
              children: [
                for (var i = 1; i <= 7; i++)
                  InkWell(
                    onTap: () => _toggleDay(i % 7),
                    borderRadius: BorderRadius.circular(6),
                    hoverColor: _hover,
                    focusColor: _focus,
                    splashFactory: NoSplash.splashFactory,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Checkbox(
                          value: days.contains(i % 7),
                          onChanged: (_) => _toggleDay(i % 7),
                          activeColor: const Color(0xFFFF3800),
                          hoverColor: _hover,
                          overlayColor: WidgetStateProperty.resolveWith(
                              (states) => states.contains(WidgetState.focused)
                                  ? _focus
                                  : _hover),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(4)),
                          side: BorderSide(color: _muted.withValues(alpha: .4)),
                          semanticLabel: _weekdays[i - 1],
                        ),
                        Text(_weekdays[i - 1],
                            style: _text(14, 20, FontWeight.w400)),
                      ],
                    ),
                  ),
              ],
            ),
            wide: wide,
            controlFlex: 10,
          ),
        if (frequency == _Frequency.monthly)
          _field('每月第几日', _number(monthDay, min: 1, max: 31),
              hint: '部分月份没有对应日期时会跳过。', wide: wide),
        if (frequency == _Frequency.hourly)
          _field(
              '每小时的第几分钟', _number(hourMinute, min: 0, max: 59, clockIcon: true),
              wide: wide),
        if (frequency == _Frequency.custom)
          _field(
            'Cron 表达式',
            TextField(
              controller: cron,
              onChanged: (_) => _changeSchedule(() {}),
              decoration: const InputDecoration(hintText: '0 9 * * 1-5'),
            ),
            hint: '按分钟、小时、日期、月份、星期填写，例如 0 9 * * 1-5 表示工作日 09:00。',
            wide: wide,
          )
        else if (once)
          _field(
            '运行时间',
            _AutomationTimePopover(
              date: onceAt,
              onDateChanged: (value) => _changeSchedule(() => onceAt = value),
              builder: (onTap, date, _) => _timeControl(
                date == null ? '选择日期和时间' : _format(date),
                onTap,
                placeholder: date == null,
              ),
            ),
            wide: wide,
          )
        else if (frequency != _Frequency.hourly)
          _field(
            '时间',
            _AutomationTimePopover(
              time: runTime,
              onChanged: (time) => _changeSchedule(() => runTime = time),
              builder: (onTap, _, time) =>
                  _timeControl(_timeLabel(time ?? runTime), onTap),
            ),
            wide: wide,
          ),
        _field(
          '时区',
          once
              ? InputDecorator(
                  decoration: const InputDecoration(),
                  child: Text(widget.automation?.triggerType == 'once'
                      ? timezone
                      : '设备时区'),
                )
              : _choose(
                  timezone,
                  {
                    for (final zone in {..._timezones, timezone}) zone: zone
                  },
                  (value) => _changeSchedule(() => timezone = value)),
          hint: once ? '仅一次的运行按所选日期与设备时间保存。' : '按这个时区的钟点运行，夏令时会自动换算。',
          wide: wide,
        ),
        _field(
          '接下来',
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            decoration: BoxDecoration(
              color: _fieldSurface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (previewing)
                  _help('正在查看下次运行时间…')
                else if (previewError != null && _scheduleError() == null) ...[
                  Text(previewError!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                  TextButton(
                    onPressed: () => setState(_schedulePreview),
                    child: const Text('重新预览'),
                  ),
                ] else if (preview.isEmpty)
                  _help('设置好时间后，这里会显示接下来几次的运行时间。')
                else
                  for (final value in preview)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      child: Row(
                        children: [
                          Icon(Icons.schedule_outlined,
                              size: 20, color: _accent),
                          const SizedBox(width: 12),
                          Expanded(
                              child: Text(_formatPreview(value),
                                  style: _text(14, 20, FontWeight.w400))),
                        ],
                      ),
                    ),
              ],
            ),
          ),
          separator: false,
        ),
      ];

  void _toggleDay(int day) => _changeSchedule(() {
        if (!days.remove(day)) days.add(day);
      });

  Widget _number(TextEditingController controller,
          {required int min, required int max, bool clockIcon = false}) =>
      TextField(
        controller: controller,
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(2),
        ],
        onChanged: (_) => _changeSchedule(() {}),
        decoration: InputDecoration(
          hintText: '$min–$max',
          suffixIcon: clockIcon
              ? Icon(Icons.schedule_outlined, size: 20, color: _muted)
              : null,
        ),
      );

  Widget _timeControl(String label, VoidCallback onTap,
          {bool placeholder = false}) =>
      Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          hoverColor: _hover,
          focusColor: _focus,
          splashFactory: NoSplash.splashFactory,
          child: InputDecorator(
            decoration: const InputDecoration(),
            child: Row(
              children: [
                Expanded(
                    child: Text(label,
                        style: _text(14, 20, FontWeight.w400,
                            color: placeholder ? _muted : _ink))),
                Icon(
                    once
                        ? Icons.calendar_today_outlined
                        : Icons.schedule_outlined,
                    size: 18,
                    color: _muted),
              ],
            ),
          ),
        ),
      );

  List<Widget> _execution(bool wide) => [
        _help('设置执行权限、对话形式，以及重叠和错过时的处理。'),
        const SizedBox(height: 18),
        _field(
          '执行权限',
          InputDecorator(
            decoration: const InputDecoration(),
            child: Text('修改前确认', style: _text(14, 20, FontWeight.w400)),
          ),
          hint: '需要审批的操作会暂停并通知你。',
          wide: wide,
        ),
        _field(
          '对话形式',
          _choose(sessionMode, {'per_run': '每次新建会话', 'persistent': '沿用同一会话'},
              (value) => setState(() => sessionMode = value)),
          hint: sessionMode == 'persistent' ? '后续运行会沿用同一对话。' : '每次新建的对话互不影响。',
          wide: wide,
        ),
        _field(
          '携带上次运行结果',
          _switch('携带上次运行结果', carryLastResult,
              (value) => setState(() => carryLastResult = value)),
          hint: '将上次的结果提供给本次运行。',
          onLabelTap: () => setState(() => carryLastResult = !carryLastResult),
          wide: wide,
        ),
        _field(
          '上次仍在运行',
          _choose(overlapPolicy, {'skip': '跳过这次', 'queue': '排队等待'},
              (value) => setState(() => overlapPolicy = value)),
          wide: wide,
        ),
        _field(
          '错过的运行',
          _choose(misfirePolicy, {'skip': '跳过这次', 'run_once': '补跑一次'},
              (value) => setState(() => misfirePolicy = value)),
          hint: '服务中断恢复后，如何处理错过的运行。',
          wide: wide,
        ),
        _field(
          '单次运行时长上限',
          _stepper(duration, '单次运行时长上限', max: 240),
          hint: '超过上限时，本次运行会终止。留空使用服务端设置。',
          wide: wide,
          separator: false,
        ),
      ];

  List<Widget> _approval(bool wide) => [
        _help('自动化提醒会出现在小马笔记的通知中心。'),
        const SizedBox(height: 18),
        _field(
          '审批等待期限',
          _stepper(approvalTimeout, '审批等待时间', max: 1440),
          hint: '超期未审批时本次运行失败，可设置 1–1440 分钟。',
          wide: wide,
        ),
        _field(
          '成功时也通知',
          _switch('成功时也通知', notifyOnSuccess,
              (value) => setState(() => notifyOnSuccess = value)),
          hint: '失败、等待审批和自动暂停都会通知你。',
          onLabelTap: () => setState(() => notifyOnSuccess = !notifyOnSuccess),
          wide: wide,
          separator: false,
        ),
      ];

  Widget _stepper(TextEditingController controller, String label,
      {required int max}) {
    return ValueListenableBuilder(
      valueListenable: controller,
      builder: (context, value, _) {
        final number = int.tryParse(value.text) ?? 0;
        void step(int delta) =>
            controller.text = '${(number + delta).clamp(1, max)}';
        return Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            _stepButton(
                '减少$label', Icons.remove, number <= 1 ? null : () => step(-1)),
            const SizedBox(width: 10),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 100),
                child: TextField(
                  controller: controller,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(4),
                  ],
                  decoration: const InputDecoration(
                    hintText: '默认',
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            _stepButton(
                '增加$label', Icons.add, number >= max ? null : () => step(1)),
            const SizedBox(width: 16),
            Text('分钟', style: _text(14, 20, FontWeight.w400)),
          ],
        );
      },
    );
  }

  Widget _stepButton(String label, IconData icon, VoidCallback? onPressed) =>
      AFIconButton(
        tooltip: label,
        onPressed: onPressed,
        icon: Icon(icon, size: 18),
        style: IconButton.styleFrom(
          foregroundColor: _accent,
          backgroundColor: _fieldSurface,
          disabledBackgroundColor: _fieldSurface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          hoverColor: _hover,
          focusColor: _focus,
          highlightColor: _hover,
        ),
      );

  Widget _switch(String label, bool value, ValueChanged<bool> onChanged) =>
      Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Semantics(
          label: label,
          child: CupertinoSwitch(
            value: value,
            onChanged: onChanged,
            thumbColor: Colors.white,
            activeTrackColor: const Color(0xFFFF3800),
            inactiveTrackColor: _ink.withValues(alpha: .18),
          ),
        ),
      );

  Widget _choose(String value, Map<String, String> options,
          ValueChanged<String> onChanged) =>
      _EditorSelect<String>(
        value: value,
        options: options,
        onChanged: onChanged,
        textStyle: _text(14, 20, FontWeight.w400),
        fill: _fieldSurface,
        border: _line,
      );

  Widget _help(String value) =>
      Text(value, style: _text(14, 20, FontWeight.w400, color: _muted));

  Widget _field(
    String label,
    Widget child, {
    String? hint,
    bool wide = false,
    bool requiredField = false,
    bool separator = true,
    int controlFlex = 4,
    double? verticalPadding,
    VoidCallback? onLabelTap,
  }) {
    final style = _text(16, 22, FontWeight.w600);
    Widget heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(text: label, children: [
            if (requiredField)
              TextSpan(text: ' *', style: TextStyle(color: _accent)),
          ]),
          style: style,
        ),
        if (hint != null) ...[const SizedBox(height: 6), _help(hint)],
      ],
    );
    if (onLabelTap != null) {
      heading = InkWell(
        onTap: onLabelTap,
        canRequestFocus: false,
        hoverColor: Colors.transparent,
        splashFactory: NoSplash.splashFactory,
        child: heading,
      );
    }
    final field = Semantics(label: label, child: child);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(
              vertical: verticalPadding ?? (wide ? 18 : 16)),
          child: wide
              ? Row(
                  children: [
                    Expanded(flex: 5, child: heading),
                    const SizedBox(width: 10),
                    Expanded(flex: controlFlex, child: field),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [heading, const SizedBox(height: 18), field],
                ),
        ),
        if (separator) Divider(height: 1, color: _line),
      ],
    );
  }

  String _format(DateTime value) =>
      DateFormat('yyyy-MM-dd HH:mm').format(value);

  String _formatPreview(String value) {
    final time = DateTime.tryParse(value);
    return time == null ? value : _format(time.toLocal());
  }
}

/// Uses the same anchored popover and quiet button feedback as the app menus.
class _EditorSelect<T> extends StatefulWidget {
  const _EditorSelect({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    required this.textStyle,
    required this.fill,
    required this.border,
  });

  final T value;
  final Map<T, String> options;
  final ValueChanged<T>? onChanged;
  final TextStyle textStyle;
  final Color fill;
  final Color border;

  @override
  State<_EditorSelect<T>> createState() => _EditorSelectState<T>();
}

class _EditorSelectState<T> extends State<_EditorSelect<T>> {
  final controller = AFPopoverController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final colors = theme.textColorScheme;
    final hover = theme.fillColorScheme.contentHover;
    final focus = colors.primary.withValues(alpha: .16);
    return LayoutBuilder(
      builder: (context, constraints) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) => AFPopover(
          controller: controller,
          anchor: const AFAnchorAuto(offset: Offset(0, 5)),
          padding: EdgeInsets.zero,
          decoration: BoxDecoration(
            color: theme.surfaceColorScheme.primary,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: colors.primary.withValues(alpha: .10)),
            boxShadow: theme.shadow.small,
          ),
          popover: (_) => CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): controller.hide
            },
            child: FocusScope(
              autofocus: true,
              child: SizedBox(
                width: constraints.maxWidth,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 288),
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.all(6),
                    children: [
                      for (final entry in widget.options.entries)
                        Semantics(
                          selected: entry.key == widget.value,
                          button: true,
                          child: AFBaseButton(
                            autofocus: entry.key == widget.value,
                            onTap: () {
                              controller.hide();
                              widget.onChanged?.call(entry.key);
                            },
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 9),
                            borderRadius: 6,
                            borderColor: (_, __, ___, ____) =>
                                Colors.transparent,
                            ringColor: (_, __, ___, ____) =>
                                entry.key == widget.value
                                    ? Colors.transparent
                                    : focus,
                            backgroundColor: (_, hovering, __) =>
                                hovering || entry.key == widget.value
                                    ? hover
                                    : Colors.transparent,
                            builder: (_, __, ___) => Row(
                              children: [
                                Expanded(
                                    child: Text(entry.value,
                                        style: widget.textStyle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis)),
                                if (entry.key == widget.value)
                                  Icon(Icons.check,
                                      size: 16, color: colors.secondary),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          child: Semantics(
            button: true,
            expanded: controller.isOpen,
            child: AFBaseButton(
              onTap: () {
                if (controller.isOpen) {
                  controller.hide();
                } else {
                  FocusManager.instance.primaryFocus?.unfocus();
                  controller.show();
                }
              },
              disabled: widget.onChanged == null,
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
              borderRadius: 12,
              borderColor: (_, hovering, disabled, focused) =>
                  !disabled && (hovering || focused || controller.isOpen)
                      ? colors.primary.withValues(alpha: .18)
                      : widget.border,
              ringColor: (_, __, ___, ____) => focus,
              backgroundColor: (_, hovering, disabled) =>
                  !disabled && (hovering || controller.isOpen)
                      ? Color.alphaBlend(hover, widget.fill)
                      : widget.fill,
              builder: (_, __, disabled) => Row(
                children: [
                  Expanded(
                      child: Text(widget.options[widget.value] ?? '',
                          style: widget.textStyle.copyWith(
                              color: disabled
                                  ? colors.tertiary
                                  : widget.textStyle.color),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis)),
                  Icon(
                      controller.isOpen
                          ? Icons.keyboard_arrow_up
                          : Icons.keyboard_arrow_down,
                      size: 19,
                      color: colors.secondary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _timeLabel(TimeOfDay time) =>
    '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

class _AutomationTimePopover extends StatefulWidget {
  const _AutomationTimePopover({
    this.time,
    this.onChanged,
    this.date,
    this.onDateChanged,
    required this.builder,
  }) : assert((onDateChanged != null) != (time != null && onChanged != null));

  final TimeOfDay? time;
  final ValueChanged<TimeOfDay>? onChanged;
  final DateTime? date;
  final ValueChanged<DateTime>? onDateChanged;
  final Widget Function(VoidCallback, DateTime?, TimeOfDay?) builder;

  @override
  State<_AutomationTimePopover> createState() => _AutomationTimePopoverState();
}

class _AutomationTimePopoverState extends State<_AutomationTimePopover> {
  final controller = AFPopoverController();
  late double gap;
  late double centerY;
  DateTime? draftDate;
  TimeOfDay? draftTime;

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final withDate = widget.onDateChanged != null;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AFPopover(
      controller: controller,
      anchor: const AFAnchorAuto(targetAnchor: Alignment.center),
      padding: EdgeInsets.zero,
      decoration: const BoxDecoration(),
      popover: (_) {
        final initial =
            widget.date ?? DateTime.now().add(const Duration(hours: 1));
        // Reserve half the field plus the gap on either side when the menu flips.
        final viewport = MediaQuery.of(context);
        final below =
            viewport.size.height - viewport.viewInsets.bottom - centerY;
        return ConstrainedBox(
            constraints:
                BoxConstraints(maxHeight: centerY > below ? centerY : below),
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: gap),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: dark ? const Color(0xFF202020) : Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: theme.textColorScheme.primary.withValues(alpha: .12),
                  ),
                  boxShadow: theme.shadow.small,
                ),
                child: SingleChildScrollView(
                  child: _AutomationTimePanel(
                    time: widget.time ?? TimeOfDay.fromDateTime(initial),
                    date: withDate ? initial : null,
                    onCancel: controller.hide,
                    onPreview: (date, time) => setState(() {
                      draftDate = date;
                      draftTime = time;
                    }),
                    onConfirm: (date, time) {
                      controller.hide();
                      if (date == null) {
                        widget.onChanged!(time);
                      } else {
                        widget.onDateChanged!(date);
                      }
                    },
                  ),
                ),
              ),
            ));
      },
      child: ListenableBuilder(
        listenable: controller,
        builder: (_, __) => widget.builder(() {
          if (controller.isOpen) {
            controller.hide();
          } else {
            final box = context.findRenderObject()! as RenderBox;
            gap = box.size.height / 2 + 6;
            centerY = box.localToGlobal(box.size.center(Offset.zero)).dy;
            FocusManager.instance.primaryFocus?.unfocus();
            draftDate = null;
            draftTime = null;
            controller.show();
          }
        }, controller.isOpen ? draftDate ?? widget.date : widget.date,
            controller.isOpen ? draftTime : null),
      ),
    );
  }
}

class _AutomationTimePanel extends StatefulWidget {
  const _AutomationTimePanel({
    required this.time,
    required this.date,
    required this.onCancel,
    required this.onPreview,
    required this.onConfirm,
  });

  final TimeOfDay time;
  final VoidCallback onCancel;
  final DateTime? date;
  final void Function(DateTime?, TimeOfDay) onPreview;
  final void Function(DateTime?, TimeOfDay) onConfirm;

  @override
  State<_AutomationTimePanel> createState() => _AutomationTimePanelState();
}

class _AutomationTimePanelState extends State<_AutomationTimePanel> {
  static const _itemHeight = 32.0;
  static const _listHeight = 160.0;
  late final today = DateUtils.dateOnly(DateTime.now());
  late final last = DateUtils.addDaysToDate(today, 365);
  late DateTime? date =
      widget.date == null ? null : _inRange(DateUtils.dateOnly(widget.date!));

  DateTime _inRange(DateTime value) => value.isBefore(today)
      ? today
      : value.isAfter(last)
          ? last
          : value;
  late DateTime month = date!;
  late final hour = TextEditingController(text: _two(widget.time.hour));
  late final minute = TextEditingController(text: _two(widget.time.minute));
  late final hourScroll = _scroll(widget.time.hour, 24);
  late final minuteScroll = _scroll(widget.time.minute, 60);

  String _two(int value) => value.toString().padLeft(2, '0');

  ScrollController _scroll(int value, int count) => ScrollController(
        initialScrollOffset: ((value - 2) * _itemHeight)
            .clamp(0.0, count * _itemHeight - _listHeight),
      );

  int? _value(TextEditingController controller, int count) {
    final value = int.tryParse(controller.text);
    return value != null && value >= 0 && value < count ? value : null;
  }

  TimeOfDay? get _time {
    final h = _value(hour, 24);
    final m = _value(minute, 60);
    return h == null || m == null ? null : TimeOfDay(hour: h, minute: m);
  }

  void _emit(void Function(DateTime?, TimeOfDay) callback) {
    final time = _time;
    if (time == null) return;
    final day = date;
    callback(
        day == null
            ? null
            : DateTime(day.year, day.month, day.day, time.hour, time.minute),
        time);
  }

  void _confirm() => _emit(widget.onConfirm);

  void _preview() => _emit(widget.onPreview);

  @override
  void dispose() {
    hour.dispose();
    minute.dispose();
    hourScroll.dispose();
    minuteScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final colors = theme.textColorScheme;
    final primary = colors.primary;
    final hover = theme.fillColorScheme.contentHover;
    final muted = colors.secondary;
    final border = primary.withValues(alpha: .12);
    final text = Theme.of(context).textTheme.bodyMedium!;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onCancel,
        const SingleActivator(LogicalKeyboardKey.enter): _confirm,
      },
      child: FocusScope(
        autofocus: true,
        child: SizedBox(
          key: const ValueKey('automation-time-panel'),
          width: 306,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (date != null)
                  _calendar(text, primary, muted, border)
                else
                  Text('选择时间',
                      style: text.copyWith(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: primary)),
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                        child: _column('小时', hour, hourScroll, 24, text,
                            primary, muted, hover, border)),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 35, 12, 0),
                      child: Text(':',
                          style: text.copyWith(
                              color: muted,
                              fontSize: 22,
                              fontWeight: FontWeight.w600)),
                    ),
                    Expanded(
                        child: _column('分钟', minute, minuteScroll, 60, text,
                            primary, muted, hover, border)),
                  ],
                ),
                const SizedBox(height: 14),
                Divider(height: 1, color: border),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                        child: Text(_time == null ? '请输入有效时间' : '24 小时制',
                            style: text.copyWith(
                                fontSize: 12,
                                color: _time == null ? colors.error : muted))),
                    AFOutlinedTextButton.normal(
                      text: '取消',
                      onTap: widget.onCancel,
                    ),
                    const SizedBox(width: 8),
                    AFFilledTextButton(
                      text: '确定',
                      onTap: _confirm,
                      disabled: _time == null,
                      backgroundColor: (_, hovering, disabled) => disabled
                          ? hover
                          : hovering
                              ? const Color(0xFFE63100)
                              : const Color(0xFFFF3800),
                      textColor: (_, __, disabled) =>
                          disabled ? muted : Colors.white,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _calendar(TextStyle text, Color primary, Color muted, Color border) {
    final accent = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFFF8A69)
        : const Color(0xFFD83308);
    final normal = text.copyWith(fontSize: 14, color: primary);
    final quiet = text.copyWith(fontSize: 12, color: muted);
    final faded = normal.copyWith(color: primary.withValues(alpha: .3));
    final highlighted =
        normal.copyWith(color: accent, fontWeight: FontWeight.w600);
    Widget step(int delta, IconData icon, String label) {
      final target = _inRange(DateUtils.addMonthsToMonthDate(month, delta));
      return IconButton(
        tooltip: label,
        icon: Icon(icon, size: 18),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 32, height: 32),
        onPressed: DateUtils.isSameMonth(target, month)
            ? null
            : () => setState(() => month = target),
      );
    }

    return Column(
      children: [
        Row(children: [
          step(-12, Icons.keyboard_double_arrow_left, '上一年'),
          step(-1, Icons.chevron_left, '上个月'),
          Expanded(
            child: Text('${month.year}年${month.month}月',
                textAlign: TextAlign.center,
                style: normal.copyWith(fontWeight: FontWeight.w600)),
          ),
          step(1, Icons.chevron_right, '下个月'),
          step(12, Icons.keyboard_double_arrow_right, '下一年'),
        ]),
        const SizedBox(height: 6),
        TableCalendar<void>(
          firstDay: today,
          lastDay: last,
          focusedDay: month,
          headerVisible: false,
          availableGestures: AvailableGestures.horizontalSwipe,
          sixWeekMonthsEnforced: true,
          rowHeight: 31,
          daysOfWeekHeight: 28,
          daysOfWeekStyle: DaysOfWeekStyle(
            dowTextFormatter: (day, _) => '日一二三四五六'[day.weekday % 7],
            weekdayStyle: quiet,
            weekendStyle: quiet,
            decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: border))),
          ),
          calendarStyle: CalendarStyle(
            cellMargin: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
            defaultTextStyle: normal,
            weekendTextStyle: normal,
            outsideTextStyle: faded,
            disabledTextStyle: faded,
            todayTextStyle: highlighted,
            // AnimatedContainer cannot interpolate a circle into a rounded box.
            defaultDecoration: const BoxDecoration(),
            weekendDecoration: const BoxDecoration(),
            outsideDecoration: const BoxDecoration(),
            disabledDecoration: const BoxDecoration(),
            todayDecoration: const BoxDecoration(),
            selectedTextStyle: highlighted,
            selectedDecoration: BoxDecoration(
              color: accent.withValues(alpha: .14),
              borderRadius: BorderRadius.circular(7),
            ),
          ),
          selectedDayPredicate: (day) => isSameDay(day, date),
          onPageChanged: (day) =>
              setState(() => month = DateUtils.dateOnly(day)),
          onDaySelected: (day, _) => setState(() {
            date = month = DateUtils.dateOnly(day);
            _preview();
          }),
        ),
      ],
    );
  }

  Widget _column(
    String label,
    TextEditingController controller,
    ScrollController scroll,
    int count,
    TextStyle text,
    Color primary,
    Color muted,
    Color hover,
    Color border,
  ) {
    final selected = _value(controller, count);
    final outline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: BorderSide(color: border),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: text.copyWith(fontSize: 12, color: muted)),
        const SizedBox(height: 6),
        TextField(
          key: ValueKey('automation-time-$label'),
          controller: controller,
          textAlign: TextAlign.center,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(2),
          ],
          style: text.copyWith(
              fontSize: 20,
              height: 1.2,
              fontWeight: FontWeight.w600,
              color: primary),
          decoration: InputDecoration(
            filled: true,
            fillColor: Theme.of(context).brightness == Brightness.dark
                ? const Color(0xFF282828)
                : const Color(0xFFF7F7F7),
            contentPadding:
                const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
            isDense: true,
            border: outline,
            enabledBorder: outline,
            focusedBorder: outline.copyWith(
                borderSide: BorderSide(color: primary.withValues(alpha: .32))),
          ),
          onChanged: (_) {
            setState(() {});
            _preview();
            final value = _value(controller, count);
            if (value != null && scroll.hasClients) {
              scroll.jumpTo(((value - 2) * _itemHeight)
                  .clamp(0.0, scroll.position.maxScrollExtent));
            }
          },
          onSubmitted: (_) => _confirm(),
        ),
        if (date == null) const SizedBox(height: 8),
        if (date == null)
          SizedBox(
            height: _listHeight,
            child: ScrollConfiguration(
              behavior:
                  ScrollConfiguration.of(context).copyWith(scrollbars: false),
              child: RawScrollbar(
                controller: scroll,
                thumbVisibility: true,
                thumbColor: primary.withValues(alpha: .20),
                radius: const Radius.circular(3),
                thickness: 3,
                child: ListView.builder(
                  controller: scroll,
                  primary: false,
                  padding: const EdgeInsets.only(right: 7),
                  itemExtent: _itemHeight,
                  itemCount: count,
                  itemBuilder: (context, index) {
                    final active = index == selected;
                    return Semantics(
                      label: '$label ${_two(index)}',
                      selected: active,
                      button: true,
                      child: AFBaseButton(
                        key: ValueKey('automation-time-$label-$index'),
                        borderRadius: 6,
                        padding: EdgeInsets.zero,
                        borderColor: (_, __, ___, ____) => Colors.transparent,
                        ringColor: (_, __, ___, ____) =>
                            primary.withValues(alpha: .16),
                        backgroundColor: (_, hovering, __) => active
                            ? primary.withValues(alpha: .095)
                            : hovering
                                ? hover
                                : Colors.transparent,
                        onTap: () => setState(() {
                          controller.text = _two(index);
                          _preview();
                        }),
                        builder: (_, __, ___) => Row(
                          children: [
                            const SizedBox(width: 20),
                            Expanded(
                              child: Text(
                                _two(index),
                                textAlign: TextAlign.center,
                                style: text.copyWith(
                                  fontSize: 14,
                                  color: primary,
                                  fontWeight: active
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 20,
                              child: active
                                  ? Icon(Icons.check, size: 14, color: muted)
                                  : null,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
      ],
    );
  }
}
