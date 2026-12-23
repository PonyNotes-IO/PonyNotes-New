part of 'mcp_tools.dart';

// The standalone calendar and its todos share a self-parented orphan view.
// Never accept an arbitrary database/view ID here.
final _scheduleViewId = ScheduleModel.standaloneViewId;
const _repeatCodes = {
  'none': 0,
  'daily': 1,
  'weekly': 2,
  'yearly': 3,
  'weekdays': 4,
  'custom': 99,
};

extension _McpCalendarTools on McpTools {
  List<McpToolSpec> get _calendarSpecs => [
        _actionTool(
          'read_calendar',
          '查询独立日历和其中的待办（共用日程ID）。list 使用本地日期 from 至 to（含，最长31天），'
              'get 使用 schedule_id 读取原始日程。list_calendar_notes 按创建日期查找日历中的笔记。',
          {
            'from': const JsonString(description: 'YYYY-MM-DD'),
            'to': const JsonString(description: 'YYYY-MM-DD，单日查询与 from 相同'),
            'schedule_id': const JsonString(maxLength: 128),
            'offset': const JsonInteger(minimum: 0),
            'limit': const JsonInteger(minimum: 1, maximum: 100),
          },
          [
            'list_schedules',
            'list_todos',
            'get_schedule',
            'get_todo',
            'list_calendar_notes',
          ],
          _readCalendar,
          requiredByAction: const {
            'list_schedules': ['from', 'to'],
            'list_todos': ['from', 'to'],
            'list_calendar_notes': ['from', 'to'],
            'get_schedule': ['schedule_id'],
            'get_todo': ['schedule_id'],
          },
          readOnly: true,
        ),
        _actionTool(
          'edit_calendar',
          '创建或修改独立日历的日程/待办。创建需 title、start；修改需 schedule_id，影响整个重复系列。'
              '只改 start 保留时长。全天只传日期，定时用含时区的 ISO8601（秒精度）。'
              '定时日程默认一小时，待办默认到点。repeat 或 reminder 传 none 可取消。',
          {
            'schedule_id': const JsonString(maxLength: 128),
            'title': const JsonString(minLength: 1, maxLength: 512),
            'description': const JsonString(maxLength: 4096),
            'start': const JsonString(maxLength: 32),
            'end': const JsonString(maxLength: 32),
            'repeat': JsonString(enumValues: _repeatCodes.keys.toList()),
            'until':
                const JsonString(description: '重复截止日期 YYYY-MM-DD，需同时设置 repeat'),
            'unit': const JsonString(
              description: 'custom 的重复单位',
              enumValues: ['day', 'week', 'month', 'year'],
            ),
            'interval': const JsonInteger(minimum: 1, maximum: 30),
            'weekdays': const JsonArray(
              description: 'custom 按周重复时必填，0=周一，6=周日',
              items: JsonInteger(minimum: 0, maximum: 6),
              minItems: 1,
              maxItems: 7,
            ),
            'reminder': JsonString(enumValues: [
              for (final option in ReminderOption.values)
                if (option != ReminderOption.custom) option.name,
            ]),
          },
          ['create_schedule', 'update_schedule', 'create_todo', 'update_todo'],
          _editCalendar,
        ),
      ];

  Future<bool> _calendarExists(String workspace, Int64 user,
      {bool write = false}) async {
    final result = await ViewBackendService.getView(_scheduleViewId);
    return result.fold((view) {
      if (view.id != _scheduleViewId ||
          view.parentViewId != view.id ||
          view.layout != ViewLayoutPB.Calendar ||
          (view.workspaceId.isNotEmpty && view.workspaceId != workspace) ||
          !view.hasCreatedBy() ||
          view.createdBy != user ||
          (write && view.isLocked)) {
        throw StateError('无法访问当前账号的独立日历。');
      }
      return true;
    }, (error) {
      if (error.code == backend.ErrorCode.RecordNotFound) return false;
      throw error;
    });
  }

  Future<void> _checkCalendarScope(String workspace, Int64 user,
      {bool write = false}) async {
    final error = write
        ? await _requireWriteAccess(workspace)
        : await _validateWorkspace(workspace);
    if (error != null ||
        (await _currentProfile())?.id != user ||
        !_executionIsActive()) {
      throw StateError('当前账号或工作区已切换，或授权已失效。');
    }
  }

  Future<List<CalendarEventPB>> _calendarEvents() async {
    final result = await DatabaseEventGetAllCalendarEvents(
      CalendarEventRequestPB.create()..viewId = _scheduleViewId,
    ).send().getOrThrow();
    return result.items;
  }

  // ScheduleModel initialization can create views and fields; reads must not.
  Future<DateCellDataPB> _scheduleDate(CalendarEventPB event) async {
    final cell = await CellBackendService.getCell(
      viewId: _scheduleViewId,
      cellContext:
          CellContext(fieldId: event.dateFieldId, rowId: event.rowMeta.id),
    ).getOrThrow();
    return DateCellDataPB.fromBuffer(cell.data);
  }

  Future<CallToolResult> _readCalendar(Map<String, dynamic> args) async {
    final workspace = _requiredString(args, 'workspace_id');
    final action = _requiredString(args, 'action');
    final single = action.startsWith('get_');
    final id = single ? _requiredString(args, 'schedule_id') : null;
    final from = single ? null : _calendarDay(_requiredString(args, 'from'));
    final to = single ? null : _calendarDay(_requiredString(args, 'to'));
    if (from != null &&
        (to!.isBefore(from) ||
            !to.isBefore(DateTime(from.year, from.month, from.day + 31)))) {
      throw const FormatException('日期范围须为1至31天。');
    }
    final check = await _validateWorkspace(workspace);
    if (check != null) return check;
    final user = (await _currentProfile())!.id;
    final offset = single ? 0 : _intArg(args, 'offset', 0, 0, 0x7fffffff);
    final limit = _intArg(args, 'limit', 30, 1, 100);
    final items = <Map<String, dynamic>>[];
    var skipped = 0;
    if (action == 'list_calendar_notes') {
      final views = await _noteViews(workspace);
      final end = DateTime(to!.year, to.month, to.day + 1);
      final notes = views.values.where((view) {
        if (view.layout != ViewLayoutPB.Document || view.isSpace) return false;
        final created = view.createTime.toDateTime();
        return !created.isBefore(from!) && created.isBefore(end);
      }).toList()
        ..sort((a, b) => b.createTime.compareTo(a.createTime));
      for (final note in notes.skip(offset).take(limit + 1)) {
        items.add({
          'page_id': note.id,
          'title': _calendarText(note.name, 512),
          'created_at': note.createTime.toDateTime().toUtc().toIso8601String(),
        });
      }
    } else if (await _calendarExists(workspace, user)) {
      final events = await _calendarEvents();
      for (final event in events) {
        if (id != null && event.rowMeta.id != id) continue;
        if (!_executionIsActive()) throw StateError('授权已失效。');
        final date = await _scheduleDate(event);
        if (!date.hasTimestamp()) continue;
        final start =
            DateTime.fromMillisecondsSinceEpoch(date.timestamp.toInt() * 1000);
        final end = date.isRange && date.hasEndTimestamp()
            ? DateTime.fromMillisecondsSinceEpoch(
                date.endTimestamp.toInt() * 1000)
            : start;
        final dates =
            single ? null : _calendarMatches(date, start, end, from!, to!);
        if (dates != null && dates.isEmpty) continue;
        if (skipped++ < offset) continue;
        final result = <String, dynamic>{
          'schedule_id': event.rowMeta.id,
          'title': _calendarText(event.title, 512),
          'all_day': !date.includeTime,
          'start': _calendarTime(start, date.includeTime),
          'end': _calendarTime(end, date.includeTime),
          if (dates != null) 'matching_dates': dates,
          'repeat': _repeatCodes.keys
              .firstWhereOrNull((key) => _repeatCodes[key] == date.repeatType),
          if (date.repeatRuleJson.isNotEmpty)
            'repeat_rule': _calendarRuleFields(date.repeatRuleJson),
          'has_reminder': date.reminderId.isNotEmpty,
          if (event.rowMeta.hasIsDocumentEmpty() &&
              !event.rowMeta.isDocumentEmpty &&
              event.rowMeta.documentId.isNotEmpty)
            'linked_note_id': event.rowMeta.documentId,
        };
        if (single) {
          final fields =
              await FieldBackendService.getFields(viewId: _scheduleViewId)
                  .getOrThrow();
          final description =
              fields.firstWhereOrNull(_scheduleDescriptionField);
          if (description != null) {
            final cell = await CellBackendService.getCell(
              viewId: _scheduleViewId,
              cellContext: CellContext(fieldId: description.id, rowId: id!),
            ).getOrThrow();
            result['description'] = _calendarText(utf8.decode(cell.data), 4096);
          }
          if (date.reminderId.isNotEmpty) {
            final reminder = await _scheduleReminder(id!, date.reminderId);
            if (reminder != null) {
              result['reminder_at'] =
                  reminder.scheduledAt.toDateTime().toUtc().toIso8601String();
              result['reminder'] =
                  _calendarReminderOption(reminder, start)?.name ?? 'custom';
            }
          }
          await _checkCalendarScope(workspace, user);
          return _ok(result);
        }
        items.add(result);
        if (items.length > limit) break;
      }
    }
    await _checkCalendarScope(workspace, user);
    if (single) return _error('not_found', '独立日历中没有此日程。');
    final more = items.length > limit;
    if (more) items.removeLast();
    return _ok({
      'items': items,
      'has_more': more,
      if (more) 'next_offset': offset + limit
    });
  }

  Future<ReminderPB?> _scheduleReminder(String row, String id) async {
    final reminders = await const ReminderService().fetchRemindersWhenReady();
    if (reminders == null) {
      throw _McpRejection(_error('not_ready', '提醒服务尚未就绪，请稍后重试。'));
    }
    final reminder = reminders.firstWhereOrNull((item) => item.id == id);
    if (reminder != null &&
        (reminder.objectId != _scheduleViewId || reminder.rowId != row)) {
      throw StateError('提醒不属于此日程。');
    }
    return reminder;
  }

  Future<CallToolResult> _editCalendar(Map<String, dynamic> args) async {
    final workspace = _requiredString(args, 'workspace_id');
    final action = _requiredString(args, 'action');
    final creating = action.startsWith('create_');
    final id = creating ? null : _requiredString(args, 'schedule_id');
    if (creating && args.containsKey('schedule_id')) {
      throw const FormatException('新建时不能指定 schedule_id。');
    }
    if (!creating &&
        !['title', 'description', 'start', 'end', 'repeat', 'reminder']
            .any(args.containsKey)) {
      throw const FormatException('请提供要修改的字段。');
    }
    final title = creating || args.containsKey('title')
        ? _requiredString(args, 'title')
        : null;
    final rawStart = creating || args.containsKey('start')
        ? _requiredString(args, 'start')
        : null;
    final start = rawStart == null ? null : _scheduleTime(rawStart);
    final end =
        args['end'] == null ? null : _scheduleTime(args['end'] as String);
    if (end != null &&
        ((args['end'] as String).length == 10 ||
            rawStart?.length == 10 ||
            (start != null && end.isBefore(start)))) {
      throw const FormatException('全天日程只传 start；定时日程的 end 须含时区且不早于 start。');
    }
    final repeat = args['repeat'] as String?;
    final rule = _calendarRule(args, repeat);
    final check = await _requireWriteAccess(workspace);
    if (check != null) return check;
    final user = (await _currentProfile())!.id;
    if (!await _confirm('edit_calendar', args)) {
      return _error('permission_denied', '未确认日历修改。');
    }
    await _checkCalendarScope(workspace, user, write: true);
    final exists = await _calendarExists(workspace, user, write: true);
    if (!creating && !exists) return _error('not_found', '独立日历中没有此日程。');
    final model = ScheduleModel();
    try {
      ScheduleItem? old;
      if (creating) {
        if (!await model.initializeCalendarView())
          return _error('write_failed', '无法打开独立日历。');
      } else {
        await model.setViewIdAsync(_scheduleViewId);
        old = model.schedules.firstWhereOrNull((item) => item.id == id);
        if (old == null) return _error('not_found', '独立日历中没有此日程。');
      }
      if (!model.isDatabaseReady ||
          !await _calendarExists(workspace, user, write: true)) {
        return _error('write_failed', '独立日历尚未就绪。');
      }
      final fields =
          await FieldBackendService.getFields(viewId: _scheduleViewId)
              .getOrThrow();
      if (args.containsKey('description') &&
          !fields.any(_scheduleDescriptionField)) {
        return _error('invalid_params', '当前日历没有描述字段，请使用 title。');
      }
      final allDay = rawStart == null ? old!.isAllDay : rawStart.length == 10;
      final begins = start ?? old!.startTime;
      final duration = old == null || old.isAllDay
          ? Duration(hours: action.endsWith('_todo') ? 0 : 1)
          : old.endTime.difference(old.startTime);
      final ends = end ?? (allDay ? begins : begins.add(duration));
      if (ends.isBefore(begins) || (allDay && end != null)) {
        throw const FormatException('全天日程不能指定 end，结束时间不能早于开始时间。');
      }
      if (!allDay &&
          begins.hour == 0 &&
          begins.minute == 0 &&
          ends.hour == 0 &&
          ends.minute == 0 &&
          DateUtils.isSameDay(begins, ends)) {
        throw const FormatException('客户端会将零点到零点识别为全天，请指定结束时间或只传日期。');
      }
      if (args['until'] != null &&
          _calendarDay(args['until'] as String)
              .isBefore(DateTime(begins.year, begins.month, begins.day))) {
        throw const FormatException('重复截止日期早于开始日。');
      }
      var option = old?.reminderOption ?? ReminderOption.none;
      if (old?.reminderId?.isNotEmpty == true) {
        final reminder = await _scheduleReminder(old!.id, old.reminderId!);
        if (args['reminder'] == null) {
          final original = reminder == null
              ? null
              : _calendarReminderOption(reminder, old.startTime);
          if (original == null) {
            return _error('invalid_params', '无法保留原提醒，请明确指定 reminder。');
          }
          option = original;
        }
      }
      if (args['reminder'] != null)
        option = ReminderOption.values.byName(args['reminder'] as String);
      if (!option.timeExempt &&
          (allDay ? !option.withoutTime : option.requiresNoTime)) {
        throw const FormatException('提醒选项与全天或定时日程不匹配。');
      }
      final item = ScheduleItem(
        id: id ?? '',
        title: title ?? old!.title,
        description: args['description'] as String? ?? old?.description ?? '',
        startTime: begins,
        endTime: ends,
        isAllDay: allDay,
        isImportant: old?.isImportant ?? false,
        category: old?.category ?? '默认',
        reminderId: old?.reminderId,
        reminderOption: option,
        repeatType: _repeatCodes[repeat] ?? old?.repeatType ?? 0,
        repeatRuleJson: repeat == null ? old?.repeatRuleJson : rule,
      );
      await _checkCalendarScope(workspace, user, write: true);
      final savedId = creating
          ? await model.createSchedule(
              title: item.title,
              description: item.description,
              startTime: begins,
              endTime: ends,
              isAllDay: allDay,
              reminderOption: option,
              repeatType: item.repeatType,
              repeatRuleJson: item.repeatRuleJson,
            )
          : await model.updateSchedule(item)
              ? id
              : null;
      if (savedId == null) return _error('write_failed', '日程保存失败，请查询确认。');
      await _checkCalendarScope(workspace, user);
      // The UI model can report success after a partial cell or reminder write.
      final saved = (await _calendarEvents())
          .firstWhereOrNull((event) => event.rowMeta.id == savedId);
      final date = saved == null ? null : await _scheduleDate(saved);
      if (saved?.title != item.title ||
          date == null ||
          date.timestamp.toInt() != begins.millisecondsSinceEpoch ~/ 1000 ||
          date.includeTime == allDay ||
          (!allDay &&
              date.endTimestamp.toInt() !=
                  ends.millisecondsSinceEpoch ~/ 1000) ||
          date.repeatType != item.repeatType ||
          date.repeatRuleJson != (item.repeatRuleJson ?? '') ||
          date.reminderId.isEmpty != (option == ReminderOption.none)) {
        return _error('write_failed', '日程可能仅部分保存，请查询确认，不要重复创建。',
            details: {'schedule_id': savedId});
      }
      await _checkCalendarScope(workspace, user);
      return _ok({'schedule_id': savedId, 'created': creating, 'updated': !creating});
    } finally {
      model.dispose();
    }
  }
}

ReminderOption? _calendarReminderOption(ReminderPB reminder, DateTime start) {
  final scheduled = reminder.scheduledAt.toDateTime();
  final base = reminder.date ?? start;
  return ReminderOption.values.firstWhereOrNull((option) =>
      !option.timeExempt &&
      option.getNotificationDateTime(base).isAtSameMomentAs(scheduled));
}

Map<String, dynamic> _calendarRuleFields(String raw) {
  if (raw.length > 4096) return {};
  try {
    final rule = jsonDecode(raw);
    if (rule is! Map) return {};
    return {
      for (final key in ['unit', 'interval'])
        if (rule[key] is int) key: rule[key],
      if (rule['weekdays'] is List)
        'weekdays':
            (rule['weekdays'] as List).whereType<int>().take(7).toList(),
      for (final key in [
        'until',
        'endDate',
        'untilDate',
        'end_at',
        'endTimestamp'
      ])
        if (rule[key] is int ||
            (rule[key] is String &&
                DateTime.tryParse(rule[key] as String) != null))
          key: rule[key],
    };
  } on FormatException {
    return {};
  }
}

bool _scheduleDescriptionField(FieldPB field) =>
    field.fieldType == FieldType.RichText &&
    (field.name.toLowerCase().contains('description') ||
        field.name.contains('描述'));

String _calendarText(String text, int limit) =>
    text.length <= limit ? text : text.substring(0, limit);

String _calendarTime(DateTime value, bool timed) => timed
    ? value.toUtc().toIso8601String().split('.').first + 'Z'
    : value.toIso8601String().substring(0, 10);

DateTime _calendarDay(String input) {
  final date = DateTime.tryParse(input);
  if (input.length != 10 ||
      date == null ||
      _calendarTime(date, false) != input) {
    throw const FormatException('日期须为有效的 YYYY-MM-DD。');
  }
  return date;
}

DateTime _scheduleTime(String input) {
  if (input.length == 10) return _calendarDay(input);
  if (!RegExp(
          r'^\d{4}-\d{2}-\d{2}T(?:[01]\d|2[0-3]):[0-5]\d(?::[0-5]\d)?(?:Z|[+-](?:0\d|1[0-4]):[0-5]\d)$')
      .hasMatch(input)) {
    throw const FormatException('定时日程需含时区的 ISO8601 时间。');
  }
  _calendarDay(input.substring(0, 10));
  return DateTime.parse(input).toLocal();
}

String? _calendarRule(Map<String, dynamic> args, String? repeat) {
  final custom = repeat == 'custom';
  if (!custom && ['unit', 'interval', 'weekdays'].any(args.containsKey)) {
    throw const FormatException('只有 custom 支持 unit、interval 和 weekdays。');
  }
  final until = args['until'] as String?;
  if (until != null) {
    if (repeat == null || repeat == 'none')
      throw const FormatException('until 需要设置重复规则。');
    _calendarDay(until);
  }
  if (!custom && until == null) return null;
  final unit = const ['day', 'week', 'month', 'year']
      .indexOf(args['unit'] as String? ?? '');
  if (custom && (unit < 0 || (unit == 1) != args.containsKey('weekdays'))) {
    throw const FormatException('custom 需指定 unit，且仅按周重复时需提供 weekdays。');
  }
  return jsonEncode({
    if (custom) 'unit': unit,
    if (custom) 'interval': args['interval'] ?? 1,
    if (unit == 1) 'weekdays': args['weekdays'],
    if (until != null) 'until': until,
  });
}

List<String> _calendarMatches(DateCellDataPB date, DateTime start, DateTime end,
    DateTime from, DateTime to) {
  final first = DateTime(start.year, start.month, start.day);
  final last = DateTime(end.year, end.month, end.day);
  if (first.isAfter(to) || (date.repeatType == 0 && last.isBefore(from)))
    return const [];
  final rule = RecurrenceRule(
      repeatType: date.repeatType,
      repeatRuleJson: date.repeatRuleJson,
      startDate: start);
  final span = date.repeatType == 2
      ? DateTime.utc(last.year, last.month, last.day)
          .difference(DateTime.utc(first.year, first.month, first.day))
          .inDays
      : 0;
  final matches = <String>[];
  for (var day = from;
      !day.isAfter(to);
      day = DateTime(day.year, day.month, day.day + 1)) {
    if (day.isBefore(first)) continue;
    // A weekly span can start before the requested range and still cover it.
    final back = date.repeatType == 2 ? (day.weekday - first.weekday) % 7 : 0;
    if (back > span) continue;
    final anchor =
        back == 0 ? day : DateTime(day.year, day.month, day.day - back);
    if (!day.isAfter(last) || rule.matchesDate(anchor)) {
      matches.add(_calendarTime(day, false));
    }
  }
  return matches;
}
