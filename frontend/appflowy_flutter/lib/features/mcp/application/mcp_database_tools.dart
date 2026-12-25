part of 'mcp_tools.dart';

extension _McpDatabaseTools on McpTools {
  Uint8List? _fieldOptionBytes(FieldType type, Map<String, dynamic> args) {
    if (args['type_options'] != null && args['type_options_base64'] != null) {
      throw const FormatException('字段选项只可指定一种格式');
    }
    if (args['type_options_base64'] is String) {
      return Uint8List.fromList(
        base64Decode(args['type_options_base64'] as String),
      );
    }
    if (args['type_options'] == null) return null;
    final GeneratedMessage option = switch (type) {
      FieldType.Number => NumberTypeOptionPB(),
      FieldType.DateTime => DateTypeOptionPB(),
      FieldType.SingleSelect => SingleSelectTypeOptionPB(),
      FieldType.MultiSelect => MultiSelectTypeOptionPB(),
      FieldType.Checkbox => CheckboxTypeOptionPB(),
      FieldType.Checklist => ChecklistTypeOptionPB(),
      FieldType.Relation => RelationTypeOptionPB(),
      FieldType.Media => MediaTypeOptionPB(),
      FieldType.CreatedTime ||
      FieldType.LastEditedTime =>
        TimestampTypeOptionPB(),
      FieldType.Summary => SummarizationTypeOptionPB(),
      FieldType.Translate => TranslateTypeOptionPB(),
      FieldType.Time => TimeTypeOptionPB(),
      FieldType.URL => URLTypeOptionPB(),
      _ => RichTextTypeOptionPB(),
    };
    option.mergeFromProto3Json(_object(args, 'type_options'));
    return option.writeToBuffer();
  }

  Future<CallToolResult> _updateDatabaseView(LayoutSettingChangesetPB p) async {
    if (!p.hasLayoutType()) throw const FormatException('缺少layoutType');
    final switching = !p.hasBoard() && !p.hasCalendar();
    if (switching) {
      // FolderEventUpdateView can acknowledge a write with an empty ViewPB.
      await DatabaseViewBackendService.updateLayout(
        viewId: p.viewId,
        layout: p.layoutType,
      ).getOrThrow();
    } else {
      if (p.hasBoard() != (p.layoutType == DatabaseLayoutPB.Board) ||
          p.hasCalendar() != (p.layoutType == DatabaseLayoutPB.Calendar)) {
        throw const FormatException('布局设置必须与layoutType一致');
      }
      await DatabaseEventSetLayoutSetting(p).send().getOrThrow();
    }
    final result = await DatabaseEventGetDatabaseSetting(
      DatabaseViewIdPB(value: p.viewId),
    ).send();
    final settings = result.toNullable();
    if (settings == null || (switching && settings.layoutType != p.layoutType)) {
      return _error('write_unconfirmed', '已提交视图更新，但无法确认布局，请重新查询数据库。');
    }
    return _ok({
      'completed': true,
      'view_id': p.viewId,
      'layout': settings.layoutType.name,
    });
  }

  CallToolResult _databaseItems(Iterable<GeneratedMessage> items) => _ok({
        'data': {
          'items': [for (final item in items) item.toProto3Json()],
        },
      });

  Future<CallToolResult> _duplicateDatabaseRow(DatabaseViewRowIdPB p) async {
    final copy = await DatabaseEventDuplicateRow(p).send().getOrThrow();
    if (copy.id.isEmpty || copy.id == p.rowId) {
      return _error('write_unconfirmed', '无法确认新行 ID，请查询数据库，不要重复复制。');
    }
    return _ok({'completed': true, 'row_id': copy.id, 'source_row_id': p.rowId});
  }

  Future<CallToolResult> _databaseRowDocument(
    String workspace,
    DatabaseViewRowIdPB p,
  ) async {
    final meta = await DatabaseEventGetRowMeta(p).send().getOrThrow();
    if (meta.id != p.rowId || meta.documentId.isEmpty) {
      return _error('not_found', '找不到行详情文档。');
    }
    await DatabaseEventInitRow(p).send().getOrThrow();
    ViewPB document;
    try {
      document = await ViewBackendService.getView(meta.documentId).getOrThrow();
    } on FlowyError catch (error) {
      if (error.code != backend.ErrorCode.RecordNotFound) rethrow;
      if (!meta.isDocumentEmpty) {
        return _error('not_ready', '已有行详情文档尚未同步，未创建空白文档。');
      }
      document = await ViewBackendService.createOrphanView(
        viewId: meta.documentId,
        layoutType: ViewLayoutPB.Document,
        name: '行详情',
      ).getOrThrow();
    }
    if (document.id != meta.documentId ||
        document.layout != ViewLayoutPB.Document ||
        (document.workspaceId.isNotEmpty && document.workspaceId != workspace)) {
      return _error('write_unconfirmed', '无法确认行详情文档，请重新读取行信息。');
    }
    return _ok({
      'completed': true,
      'row_id': meta.id,
      'document_id': document.id,
      'document': {..._viewToJson(document), 'is_empty': meta.isDocumentEmpty},
    });
  }

  void _validateDateSeconds(Map<String, dynamic> request) {
    for (final key in ['timestamp', 'endTimestamp']) {
      if (!request.containsKey(key)) continue;
      final raw = request[key];
      final seconds = raw is String ? int.tryParse(raw, radix: 10) : null;
      if (seconds == null || seconds < -62135596800 || seconds > 253402300799) {
        throw FormatException('$key 必须是 Unix 秒字符串（年份 0001–9999），请勿传入毫秒。');
      }
    }
  }

  Future<CallToolResult> _updateDateCell(DateCellChangesetPB p) async {
    final error = await _validateDatabaseCell(p.cellId, FieldType.DateTime);
    if (error != null) return error;
    if (p.hasTimestamp() && p.hasEndTimestamp() && p.endTimestamp < p.timestamp) {
      throw const FormatException('endTimestamp 不得早于 timestamp');
    }
    await DatabaseEventUpdateDateCell(p).send().getOrThrow();
    return _ok({'completed': true});
  }

  Future<CallToolResult> _changeSelectOptions(
    RepeatedSelectOptionPayload p, {
    required bool delete,
  }) async {
    if (p.fieldId.trim().isEmpty || p.items.isEmpty ||
        p.items.any((item) => item.id.trim().isEmpty ||
            (!delete && item.name.trim().isEmpty))) {
      throw const FormatException('需要 fieldId 和非空 items，每个选项须提供 id，更新时还需 name。');
    }
    final field = await _databaseField(p.viewId, p.fieldId);
    if (field == null) return _error('not_found', '目标字段不存在。');
    if (field.fieldType != FieldType.SingleSelect &&
        field.fieldType != FieldType.MultiSelect) {
      return _error('invalid_params', 'fieldId 必须指向单选或多选字段。');
    }
    if (p.rowId.isNotEmpty) {
      final row = await DatabaseEventGetRow(
        DatabaseViewRowIdPB(viewId: p.viewId, rowId: p.rowId),
      ).send().getOrThrow();
      if (!row.hasRow()) return _error('not_found', '指定的 rowId 不存在，未修改选项。');
      if (delete) {
        await DatabaseEventDeleteSelectOption(p).send().getOrThrow();
      } else {
        await DatabaseEventInsertOrUpdateSelectOption(p).send().getOrThrow();
      }
    } else {
      // Cell events also change the selection; field-only edits must never target a row.
      final GeneratedMessage data;
      final List<SelectOptionPB> options;
      if (field.fieldType == FieldType.SingleSelect) {
        final single = SingleSelectTypeOptionPB.fromBuffer(field.typeOptionData);
        data = single;
        options = single.options;
      } else {
        final multi = MultiSelectTypeOptionPB.fromBuffer(field.typeOptionData);
        data = multi;
        options = multi.options;
      }
      for (final item in p.items) {
        final index = options.indexWhere((option) => option.id == item.id);
        if (delete) {
          if (index != -1) options.removeAt(index);
        } else {
          if (options.any((o) => o.name == item.name && o.id != item.id)) {
            throw const FormatException('同名选项已存在，请使用已有选项的 id。');
          }
          if (index == -1) {
            options.insert(0, item);
          } else {
            if (!item.hasColor()) item.color = options[index].color;
            options[index] = item;
          }
        }
      }
      await FieldBackendService.updateFieldTypeOption(
        viewId: p.viewId,
        fieldId: field.id,
        typeOptionData: data.writeToBuffer(),
      ).getOrThrow();
    }
    return _ok({'completed': true, 'field_id': field.id});
  }

  CallToolResult _emptyRelationTargets() => _ok({
        'data': {'rows': <Object>[]},
      });

  Future<FieldPB?> _databaseField(String viewId, String fieldId) async {
    final fields = await DatabaseEventGetFields(
      GetFieldPayloadPB(
        viewId: viewId,
        fieldIds: RepeatedFieldIdPB(items: [FieldIdPB(fieldId: fieldId)]),
      ),
    ).send().getOrThrow();
    return fields.items.firstWhereOrNull((f) => f.id == fieldId);
  }

  Future<CallToolResult?> _validateDatabaseCell(
    CellIdPB id,
    FieldType type,
  ) async {
    if (id.fieldId.trim().isEmpty || id.rowId.trim().isEmpty) {
      throw const FormatException('缺少fieldId或rowId');
    }
    final field = await _databaseField(id.viewId, id.fieldId);
    if (field == null) return _error('not_found', '目标字段不存在。');
    if (field.fieldType != type) {
      return _error(
        'invalid_params',
        'fieldId 必须指向 ${type.name} 字段，当前为 ${field.fieldType.name}。',
      );
    }
    final row = await DatabaseEventGetRow(
      DatabaseViewRowIdPB(viewId: id.viewId, rowId: id.rowId),
    ).send().getOrThrow();
    return row.hasRow() ? null : _error('not_found', '目标行不存在。');
  }

  Future<CallToolResult> _updateChecklistCell(
    ChecklistCellDataChangesetPB p,
  ) async {
    final error = await _validateDatabaseCell(p.cellId, FieldType.Checklist);
    if (error != null) return error;
    await DatabaseEventUpdateChecklistCell(p).send().getOrThrow();
    return _ok({'completed': true});
  }

  Future<CallToolResult> _runDatabaseAi(
    CellIdPB id,
    FieldType type,
    Future<void> Function() run,
  ) async {
    // The native AI event writes its response directly into the supplied field.
    final error = await _validateDatabaseCell(id, type);
    if (error != null) return error;
    try {
      await run();
    } on FlowyError catch (error) {
      switch (error.code) {
        case backend.ErrorCode.NotSupportYet:
          return _error('ai_not_configured', '当前工作区未配置数据库 AI 服务。');
        case backend.ErrorCode.InvalidParams:
        case backend.ErrorCode.InvalidRequest:
          return _error('no_content', error.msg);
        case backend.ErrorCode.RequestTimeout:
        case backend.ErrorCode.NetworkError:
          return _error('ai_request_failed', '数据库 AI 请求超时或连接失败，请检查网络与服务状态。');
        case backend.ErrorCode.AIServiceUnavailable:
          return _error('ai_unavailable', '数据库 AI 请求失败，原单元格已保留。${error.msg}');
        case backend.ErrorCode.AIResponseLimitExceeded:
        case backend.ErrorCode.PlanLimitExceeded:
          return _error('quota_exceeded', '工作区的 AI 调用额度已用完。');
        default:
          rethrow;
      }
    }
    final cell = await DatabaseEventGetCell(id).send().toNullable();
    final text = cell == null ? '' : McpTools.formatCellValue(type, cell.data).trim();
    if (text.isEmpty || text == 'No content') {
      return _error('write_unconfirmed', '数据库 AI 已执行，但无法确认有效结果，请重新读取目标单元格。');
    }
    return _ok({
      'completed': true,
      'row_id': id.rowId,
      'field_id': id.fieldId,
      if (type == FieldType.Summary) 'summary': text else 'translation': text,
    });
  }

  Future<CallToolResult> _databaseViewActions(Map<String, dynamic> args) async {
    final workspace = _requiredString(args, 'workspace_id');
    final error = await _validateWorkspace(workspace);
    if (error != null) return error;
    if (args['action'] == 'list_database_views') {
      final catalog = await DatabaseEventGetDatabases().send().getOrThrow();
      final scope = await _noteViews(workspace);
      final views = <Map<String, dynamic>>[];
      for (final entry in catalog.items) {
        final view = scope[entry.viewId];
        if (view != null &&
            (view.workspaceId.isEmpty || view.workspaceId == workspace)) {
          views.add(
            {'database_id': entry.databaseId, 'view': _viewToJson(view)},
          );
        }
      }
      return _ok({'databases': views});
    }
    final parent = _requiredString(args, 'parent_id');
    await _scopedView(workspace, parent, write: true);
    String? database = args['database_id'] as String?;
    if (database != null) {
      final catalog = await DatabaseEventGetDatabases().send().getOrThrow();
      final entry = catalog.items
          .where((entry) => entry.databaseId == database)
          .firstOrNull;
      if (entry == null) return _error('not_found', '关联数据库不存在。');
      await _scopedView(workspace, entry.viewId);
    }
    final layout = switch (args['layout']) {
      'board' => ViewLayoutPB.Board,
      'calendar' => ViewLayoutPB.Calendar,
      _ => ViewLayoutPB.Grid
    };
    final view = await ViewBackendService.createView(
      parentViewId: parent,
      name: _requiredString(args, 'name'),
      layoutType: layout,
      openAfterCreate: false,
      ext: {if (database != null) 'database_id': database},
    ).getOrThrow();
    return _ok({'view': _viewToJson(view)});
  }

  Future<CallToolResult> _unscheduledCalendar(
    CalendarEventRequestPB request,
  ) async {
    final workspace = await _currentWorkspace();
    if (workspace == null) return _error('not_logged_in', '当前没有工作区。');
    final layout = await DatabaseEventGetLayoutSetting(
      DatabaseLayoutMetaPB(
        viewId: request.viewId,
        layout: DatabaseLayoutPB.Calendar,
      ),
    ).send().getOrThrow();
    return _queryDatabase({
      'workspace_id': workspace.id,
      'view_id': request.viewId,
      'limit': 100,
      'filters': [
        {'field_id': layout.calendar.fieldId, 'operator': 'is_empty'},
      ],
    });
  }

  Future<CallToolResult?> _requireDatabaseView(
    String workspace,
    String id, {
    bool write = false,
  }) async {
    final check = write
        ? await _requireWriteAccess(workspace)
        : await _validateWorkspace(workspace);
    if (check != null) return check;
    final view = await _view(workspace, id);
    if (view == null) return _error('not_found', '数据库视图不存在或无权访问。');
    if (view.workspaceId.isNotEmpty && view.workspaceId != workspace) {
      return _error('workspace_mismatch', '数据库不属于当前工作区。');
    }
    if (!const [ViewLayoutPB.Grid, ViewLayoutPB.Board, ViewLayoutPB.Calendar]
        .contains(view.layout)) {
      return _error('invalid_params', '目标不是数据库视图。');
    }
    if (write && view.isLocked) return _error('page_locked', '数据库页面已锁定。');
    return null;
  }

  Future<String?> _writeCellOperation(
    String view,
    String row,
    FieldPB field,
    Map<String, dynamic> args,
  ) async {
    final operation = args['operation'];
    if (!const ['set', 'clear', 'add', 'remove'].contains(operation)) {
      return '未知的单元格操作。';
    }
    final id = CellIdPB(viewId: view, rowId: row, fieldId: field.id);
    if (field.fieldType == FieldType.SingleSelect ||
        field.fieldType == FieldType.MultiSelect) {
      final current = await DatabaseEventGetCell(id).send().getOrThrow();
      final selected = SelectOptionCellDataPB.fromBuffer(current.data)
          .selectOptions
          .map((o) => o.id)
          .toSet();
      final requested =
          (args['option_ids'] as List? ?? []).cast<String>().toSet();
      final options = McpTools._selectOptions(field);
      if (requested.any((id) => !options.any((o) => o.id == id))) {
        return '选项ID不存在。';
      }
      if (operation != 'clear' && args['option_ids'] == null) {
        return '选择操作需要option_ids。';
      }
      if (field.fieldType == FieldType.SingleSelect && requested.length > 1) {
        return '单选字段只能有一个选项。';
      }
      final desired = switch (operation) {
        'clear' => <String>{},
        'set' => requested,
        'add' => field.fieldType == FieldType.SingleSelect
            ? requested
            : {...selected, ...requested},
        _ => selected.difference(requested),
      };
      await DatabaseEventUpdateSelectOptionCell(
        SelectOptionCellChangesetPB(
          cellIdentifier: id,
          insertOptionIds: desired.difference(selected),
          deleteOptionIds: selected.difference(desired),
        ),
      ).send().getOrThrow();
      return null;
    }
    if (operation == 'clear') {
      if (field.fieldType == FieldType.DateTime) {
        await DateCellBackendService(
          viewId: view,
          fieldId: field.id,
          rowId: row,
        ).clear().getOrThrow();
      } else if (field.fieldType == FieldType.Checklist) {
        final cell = await DatabaseEventGetCell(id).send().getOrThrow();
        final tasks = ChecklistCellDataPB.fromBuffer(cell.data);
        await ChecklistCellBackendService(
          viewId: view,
          fieldId: field.id,
          rowId: row,
        )
            .delete(optionIds: tasks.options.map((o) => o.id).toList())
            .getOrThrow();
      } else if (const [
        FieldType.RichText,
        FieldType.Number,
        FieldType.URL,
        FieldType.Time,
        FieldType.Checkbox,
      ].contains(field.fieldType)) {
        await CellBackendService.updateCell(
          viewId: view,
          cellContext: CellContext(fieldId: field.id, rowId: row),
          data: '',
        ).getOrThrow();
      } else {
        return '此字段需要使用对应的类型化单元格工具清空。';
      }
      return null;
    }
    if (operation != 'set') return '此字段仅支持set/clear；add/remove用于选项字段。';
    if (args['value'] is! String) return 'set需要value字符串。';
    return _writeCell(
      viewId: view,
      rowId: row,
      field: field,
      value: args['value'] as String,
      includeTime: args['include_time'] == true,
    );
  }
}

/// Pure query projection shared by the database tool and its regression tests.
@visibleForTesting
List<Map<String, dynamic>> filterDatabaseRows(
  List<Map<String, dynamic>> rows,
  List<Map> filters,
  List<Map> sorts,
) {
  String text(Map row, Object? field) =>
      ((row['cells_by_id'] as Map)[field] as Map?)?['text'] as String? ?? '';
  int compare(String left, String right) {
    final a = num.tryParse(left), b = num.tryParse(right);
    return a != null && b != null ? a.compareTo(b) : left.compareTo(right);
  }

  final selected = rows
      .where(
        (row) => filters.every((filter) {
          final value = text(row, filter['field_id']);
          final expected = filter['value'] as String? ?? '';
          return switch (filter['operator']) {
            'eq' => value == expected,
            'neq' => value != expected,
            'contains' => value.contains(expected),
            'gt' => compare(value, expected) > 0,
            'gte' => compare(value, expected) >= 0,
            'lt' => compare(value, expected) < 0,
            'lte' => compare(value, expected) <= 0,
            'is_empty' => value.isEmpty,
            _ => throw const FormatException('未知筛选操作'),
          };
        }),
      )
      .toList();
  if (sorts.isNotEmpty) {
    final order = {for (var i = 0; i < rows.length; i++) rows[i]['row_id']: i};
    selected.sort((a, b) {
      for (final sort in sorts) {
        final result =
            compare(text(a, sort['field_id']), text(b, sort['field_id']));
        if (result != 0) return sort['direction'] == 'desc' ? -result : result;
      }
      return order[a['row_id']]!.compareTo(order[b['row_id']]!);
    });
  }
  return selected;
}
