import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:io';

import 'package:appflowy/plugins/database/application/cell/cell_controller.dart';
import 'package:appflowy/plugins/database/application/row/row_service.dart';
import 'package:appflowy/plugins/database/domain/cell_service.dart';
import 'package:appflowy/plugins/database/domain/checklist_cell_service.dart';
import 'package:appflowy/plugins/database/domain/date_cell_service.dart';
import 'package:appflowy/plugins/database/domain/database_view_service.dart';
import 'package:appflowy/plugins/database/domain/field_service.dart';
import 'package:appflowy/plugins/database/domain/select_option_cell_service.dart';
import 'package:appflowy/plugins/document/application/document_bloc.dart';
import 'package:appflowy/plugins/document/application/document_data_pb_extension.dart';
import 'package:appflowy/plugins/document/application/document_service.dart';
import 'package:appflowy/plugins/document/application/note_link_service.dart';
import 'package:appflowy/plugins/document/application/note_link_data.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/base/format_mark_character.dart' show defaultMarkHighlightColor;
import 'package:appflowy/plugins/note_graph/application/note_graph_data.dart';
import 'package:appflowy/plugins/document/presentation/note_block_navigation.dart';
import 'package:appflowy/plugins/knowledge_graph/knowledge_graph_plugin.dart';
import 'package:appflowy/mobile/presentation/home/space/space_change_notifier.dart';
import 'package:appflowy/workspace/application/sidebar/space/space_bloc.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/plugins/document/application/editor_transaction_adapter.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/image/common.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/plugins.dart'
    hide quoteNode;
import 'package:appflowy/plugins/trash/application/trash_service.dart';
import 'package:appflowy/shared/icon_emoji_picker/flowy_icon_emoji_picker.dart';
import 'package:appflowy/shared/markdown_to_document.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/user/application/reminder/reminder_bloc.dart';
import 'package:appflowy/user/application/reminder/reminder_extension.dart';
import 'package:appflowy/user/application/user_service.dart';
import 'package:appflowy/util/int64_extension.dart';
import 'package:appflowy/util/time.dart';
import 'package:appflowy/workspace/application/permission/workspace_permission_service.dart';
import 'package:appflowy/workspace/application/view/view_ext.dart';
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:appflowy/workspace/presentation/widgets/date_picker/widgets/reminder_selector.dart';
import 'package:appflowy_backend/dispatch/dispatch.dart';
import 'package:appflowy_backend/log.dart';
import 'package:collection/collection.dart';
import 'package:appflowy_backend/protobuf/flowy-database2/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-document/entities.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-error/code.pbenum.dart' as backend;
import 'package:appflowy_backend/protobuf/flowy-error/errors.pb.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/protobuf.dart'
    hide AFRolePB;
import 'package:appflowy_backend/document_sessions.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:appflowy_editor_plugins/appflowy_editor_plugins.dart';
import 'package:appflowy_result/appflowy_result.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:mcp_dart/mcp_dart.dart';
import 'package:appflowy/features/mcp/application/mcp_audit_log.dart';
import 'package:appflowy/features/mcp/application/mcp_permissions.dart';
import 'package:nanoid/nanoid.dart';
import 'package:uuid/uuid.dart';
import 'package:appflowy/startup/tasks/app_widget.dart' show AppGlobals;
import 'package:appflowy/plugins/util.dart';
import 'package:protobuf/protobuf.dart'
    show GeneratedMessage, FieldInfo, MapFieldInfo, PbFieldType;
import 'package:appflowy/features/agent/application/agent_internal_service.dart';
import 'package:appflowy/features/agent/application/agent_automation_service.dart';
import 'package:http/http.dart' as http;
import 'package:appflowy/features/version_history/version_history_service.dart';
import 'package:appflowy/features/version_history/version_history_diff.dart';
import 'package:appflowy/user/application/user_settings_service.dart';
import 'package:appflowy/user/application/reminder/reminder_service.dart';
import 'package:appflowy/plugins/inbox/application/inbox_service.dart';
import 'package:appflowy_backend/protobuf/flowy-ai/protobuf.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as paths;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:share_plus/share_plus.dart';
import 'package:appflowy/core/helpers/url_launcher.dart';
import 'package:appflowy/plugins/file_library/application/file_library_service.dart';
import 'package:appflowy/plugins/file_library/application/file_library_models.dart';
import 'package:appflowy/workspace/application/settings/application_data_storage.dart';
import 'package:appflowy/features/ai_internal/application/ai_provider_config.dart';
import 'package:appflowy/features/agent/application/agent_service.dart';
import 'package:appflowy/features/agent/application/agent_attachments.dart';
import 'package:appflowy/plugins/template/services/template_service.dart';
import 'package:appflowy/plugins/template/services/appflowy_template_integration.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_folder_archive.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/plugins/knowledge_graph/application/knowledge_graph_cubit.dart';
import 'package:appflowy/plugins/knowledge_graph/application/knowledge_graph_extraction.dart';
import 'package:appflowy/plugins/knowledge_graph/application/knowledge_graph_tool_bridge.dart';
import 'package:appflowy/features/agent/application/agent_controller.dart';
import 'package:appflowy/workspace/application/sidebar/space/space_update_executor.dart';
import 'package:appflowy/shared/version_checker/version_checker.dart';
import 'package:appflowy/startup/tasks/device_info_task.dart';
import 'package:appflowy/shared/appflowy_cache_manager.dart';
import 'package:appflowy/shared/settings/show_settings.dart';
import 'package:appflowy/workspace/application/settings/settings_dialog_bloc.dart';
import 'package:permission_handler/permission_handler.dart' as permissions;
import 'package:appflowy/plugins/document/application/doc_sync_state_listener.dart';
import 'package:appflowy/plugins/shared/share/constants.dart' show ShareConstants;
import 'package:appflowy/plugins/whiteboard/application/whiteboard_tool_bridge.dart';
import 'package:appflowy/plugins/handwriting_saber/application/handwriting_saber_data_service.dart';
import 'package:appflowy/plugins/handwriting_saber/presentation/handwriting_export_action.dart' show isHandwritingNote;
import 'package:appflowy/plugins/handwriting_saber/third_party/saber_core/data/editor/editor_core_info.dart';
import 'package:appflowy/plugins/handwriting_saber/services/editor_exporter.dart';
import 'package:appflowy/plugins/handwriting_saber/services/pdf_text_extraction_service.dart';
import 'package:appflowy/plugins/handwriting_saber/application/handwriting_pdf_cache_service.dart';
import 'package:appflowy/plugins/handwriting_saber/third_party/saber_core/data/editor/page.dart'
    as handwriting;
import 'package:appflowy/plugins/handwriting_saber/third_party/saber_core/components/canvas/image/editor_image.dart';
import 'package:appflowy/plugins/handwriting_saber/third_party/saber_core/components/canvas/image/pdf_editor_image.dart';
import 'package:appflowy/plugins/handwriting_saber/third_party/saber_core/components/canvas/webview/webview_editor_element.dart';
import 'package:appflowy/plugins/import_page/file_upload_service.dart';
import 'package:appflowy/plugins/import_page/enhanced_pdf_import_dialog.dart';
import 'package:appflowy/plugins/import_page/enhanced_word_import_dialog.dart';
import 'package:appflowy/plugins/import_page/processor/aliyun_doc_parse_processor.dart'
    show AliyunDocParseProcessor;
import 'package:appflowy/plugins/import_page/professional_html_parser.dart';
import 'package:appflowy/workspace/application/export/document_exporter.dart';
import 'package:appflowy/workspace/application/export/document_pdf_exporter.dart';
import 'package:appflowy/workspace/application/payment/payment_api.dart';
import 'package:appflowy/user/application/auth/auth_service.dart';
import 'package:appflowy/user/application/contact_binding_service.dart';
import 'package:appflowy/user/application/password/password_http_service.dart';
import 'package:appflowy/env/cloud_env.dart';
import 'package:appflowy/features/ai_internal/application/internal_ai_service.dart';
import 'package:appflowy/workspace/application/settings/shortcuts/settings_shortcuts_service.dart';
import 'package:appflowy/workspace/application/settings/shortcuts/shortcut_registry.dart';
import 'package:appflowy/workspace/application/settings/shortcuts/shortcuts_model.dart';
import 'package:appflowy/workspace/application/settings/appearance/appearance_cubit.dart';
import 'package:flowy_infra/plugins/service/plugin_service.dart';
import 'package:flowy_infra/plugins/service/models/flowy_dynamic_plugin.dart';
import 'package:appflowy/workspace/presentation/home/full_window_controller.dart';
import 'package:appflowy/workspace/application/home/home_setting_bloc.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:appflowy/plugins/ai_chat/application/chat_stream_manager.dart';

import 'package:appflowy/startup/plugin/plugin.dart' show makePlugin, PluginType;
import 'package:appflowy/features/agent/application/agent_definition.dart' show AgentDefinition;
import 'package:appflowy/features/agent/application/workspace_agent_catalog.dart';
import 'package:appflowy/features/agent/presentation/workspace_agents_plugin.dart';
import 'package:appflowy/features/agent/presentation/agent_automation_plugin.dart';
import 'package:appflowy/plugins/database/calendar/application/calendar_unsaved_guard.dart';
import 'package:appflowy/plugins/database/calendar/models/schedule_model.dart' show ScheduleModel, ScheduleItem, RecurrenceRule;
import 'package:appflowy/plugins/file_library/file_library_plugin.dart' show FileLibrarySource;
import 'package:appflowy/plugins/file_library/application/cloud_library_service.dart';
import 'package:appflowy/plugins/file_library/presentation/library_file.dart' show LibraryFileKind, libraryFileKind;
import 'package:mime/mime.dart' show lookupMimeType;
import 'package:appflowy/features/agent/application/agent_artifacts.dart';
import 'package:appflowy/features/agent/application/agent_artifact_preview.dart';
import 'package:appflowy/features/agent/application/agent_error.dart' show AgentRequestError, isTransientAgentError;
import 'package:appflowy/features/agent/presentation/agent_artifact_panel.dart' show AgentArtifactPreview;
import 'package:appflowy/features/agent/presentation/ai_mode_button.dart' show openIndependentAiConversation, openCreatedAiDocument;
import 'package:flowy_infra/platform_extension.dart' show PlatformInfo;

part 'mcp_exposure.dart';
part 'mcp_knowledge_extra.dart';
part 'mcp_knowledge_sync_tools.dart';
part 'mcp_calendar_tools.dart';
part 'mcp_library_tools.dart';
part 'mcp_artifact_tools.dart';
part 'mcp_workspace_agent_tools.dart';
part 'mcp_note_links.dart';
part 'mcp_database_tools.dart';
part 'mcp_workspace_tools.dart';
part 'mcp_extended_tools.dart';
part 'mcp_cloud_tools.dart';
part 'mcp_knowledge_tools.dart';
part 'mcp_document_tools.dart';
part 'mcp_document_edits.dart';
part 'mcp_native_tools.dart';
part 'mcp_personal_tools.dart';
part 'mcp_native_product_tools.dart';
part 'mcp_file_tools.dart';
part 'mcp_cloud_product_tools.dart';
part 'mcp_graph_template_tools.dart';
part 'mcp_agent_tools.dart';
part 'mcp_app_tools.dart';
part 'mcp_canvas_tools.dart';
part 'mcp_storage_tools.dart';
part 'mcp_account_tools.dart';
part 'mcp_writing_tools.dart';
part 'mcp_preference_tools.dart';
part 'mcp_sharing_tools.dart';
part 'mcp_chat_tools.dart';

final _mcpExecutionScope = Object();

/// 单个工具的定义：名称、描述、参数 schema 与处理函数。
///
/// MCP 传输层用它注册到 Server，内部 AI 用它构造 OpenAI `tools` 声明并执行。
class McpToolSpec {
  const McpToolSpec({
    required this.name,
    required this.description,
    required this.inputSchema,
    required this.handler,
    this.readOnly = false,
    this.destructive = false,
  });

  final String name;
  final String description;
  final JsonObject inputSchema;
  final bool readOnly;

  /// 破坏性写操作（移入回收站、删除块）。与其余可逆写操作区分开，
  /// 避免 MCP 侧对这类工具下发 `destructiveHint: false` 的错误暗示。
  final bool destructive;

  /// 处理函数。参数是原始 JSON 对象，返回值直接作为工具结果。
  final Future<CallToolResult> Function(Map<String, dynamic> args) handler;

  /// MCP 侧的提示语义。三种状态各自对应一种注解，与逐个注册时期的形态一致。
  ToolAnnotations get annotations => readOnly
      ? const ToolAnnotations(readOnlyHint: true)
      : destructive
          ? const ToolAnnotations()
          : const ToolAnnotations(destructiveHint: false);
}

/// MCP 工具注册与处理。所有工具复用客户端现有业务服务，只读工具不修改内容。
class McpTools {
  McpTools({
    required this.endpoint,
    required this.version,
    this.isAgentChannel = false,
    this.forAskAi = false,
    this.agentName,
    this.isToolAllowed,
    DocumentService? documentService,
    this.noteLinks,
    this.confirmOperation,
    this.isAuthorizationCurrent,
    this.cloudAccount = AgentCloudAccount.current,
  }) : _documentService = documentService ?? DocumentService();
  static const createAutomationTool = 'create_agent_automation';

  static Future<void> revokeSessionState() async {
    _mcpGrants.clear();
    for (final task in _mcpWritingTasks.values) {
      task.service.cancel();
    }
    _mcpWritingTasks.clear();
    final runs = _mcpChatRuns.values.toList();
    _mcpChatRuns.clear();
    for (final run in runs) {
      await run.manager.stopStream();
      await run.finish('cancelled');
    }
    final graphs = _mcpGraphs.values.toList();
    _mcpGraphs.clear();
    for (final graph in graphs) {
      graph.cancelExtraction();
      await graph.close();
    }
  }

  final DocumentService _documentService;
  final McpNoteLinkDependencies? noteLinks;
  final Future<bool> Function(String tool, Map<String, dynamic> args)?
      confirmOperation;
  final bool Function()? isAuthorizationCurrent;
  final Future<AgentCloudAccount> Function() cloudAccount;

  final String endpoint;
  final String version;

  /// 外部 MCP 和问 AI 均按各自的工具授权过滤并记录审计。
  final bool isAgentChannel;
  final bool forAskAi;
  final bool Function(String tool)? isToolAllowed;
  bool _allowed(String tool) =>
      isToolAllowed?.call(tool) ?? McpPermissions.instance.isAllowed(tool);

  /// 当前连接的 Agent 名称，来自 MCP initialize 上报的 clientInfo。
  final String Function()? agentName;

  static const int _defaultPageLimit = 100;
  static const int _defaultBlockLimit = 200;
  static const int _maxLimit = 500;
  static const int _maxTextChars = 20000;
  static const int _maxBlockChars = 2000;
  static const Duration _searchTimeout = Duration(seconds: 8);
  static const Duration _writeTimeout = Duration(seconds: 10);
  static const Duration _toolTimeout = Duration(seconds: 60);

  /// create_database_field 接受的类型名到后端字段类型的映射。
  static const Map<String, FieldType> _fieldTypes = {
    'text': FieldType.RichText,
    'number': FieldType.Number,
    'date': FieldType.DateTime,
    'single_select': FieldType.SingleSelect,
    'multi_select': FieldType.MultiSelect,
    'checkbox': FieldType.Checkbox,
    'url': FieldType.URL,
    'checklist': FieldType.Checklist,
    'time': FieldType.Time,
    'relation': FieldType.Relation,
    'media': FieldType.Media,
    'created_time': FieldType.CreatedTime,
    'last_edited_time': FieldType.LastEditedTime,
    'summary': FieldType.Summary,
    'translate': FieldType.Translate,
  };

  static const JsonObject _noArgsSchema =
      JsonObject(additionalProperties: false);

  static const JsonObject _listPagesSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '工作区 ID，必须是客户端当前工作区'),
      'parent_id': JsonString(description: '父空间或父页面 ID；省略时列出工作区根级视图'),
      'limit': JsonInteger(
        description: '返回数量上限，默认 100，最大 500',
        minimum: 1,
        maximum: _maxLimit,
      ),
      'offset': JsonInteger(description: '跳过前 N 项，默认 0', minimum: 0),
    },
    required: ['workspace_id'],
    additionalProperties: false,
  );

  static const JsonObject _pageIdSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '工作区 ID，必须是客户端当前工作区'),
      'page_id': JsonString(description: '页面 ID'),
    },
    required: ['workspace_id', 'page_id'],
    additionalProperties: false,
  );

  static const JsonObject _linksGraphSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '工作区 ID，必须是客户端当前工作区'),
    },
    required: ['workspace_id'],
    additionalProperties: false,
  );

  static const JsonObject _listBlocksSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '工作区 ID，必须是客户端当前工作区'),
      'page_id': JsonString(description: '页面 ID'),
      'parent_block_id': JsonString(description: '父块 ID；省略时从页面根块开始'),
      'limit': JsonInteger(
        description: '返回数量上限，默认 200，最大 500',
        minimum: 1,
        maximum: _maxLimit,
      ),
      'offset': JsonInteger(description: '跳过前 N 项，默认 0', minimum: 0),
    },
    required: ['workspace_id', 'page_id'],
    additionalProperties: false,
  );

  static const JsonObject _queryDatabaseSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '工作区 ID，必须是客户端当前工作区'),
      'view_id': JsonString(
        description: '数据库视图 ID，来自 grid/board/calendar 块 attributes.view_id',
      ),
      'limit': JsonInteger(
        description: '返回行数上限，默认 20，最大 100',
        minimum: 1,
        maximum: 100,
      ),
      'field_ids': JsonArray(
        items: JsonString(),
        description: '只返回这些字段 ID；省略时返回全部字段',
      ),
      'offset': JsonInteger(minimum: 0, description: '跳过的匹配行数，默认0'),
      'row_ids': JsonArray(items: JsonString(), description: '只读取指定行ID'),
      'filters': JsonArray(
        items: JsonObject(
          properties: {
            'field_id': JsonString(),
            'operator': JsonString(
              enumValues: [
                'eq',
                'neq',
                'contains',
                'gt',
                'gte',
                'lt',
                'lte',
                'is_empty',
              ],
            ),
            'value': JsonString(),
          },
          required: ['field_id', 'operator'],
          additionalProperties: false,
        ),
      ),
      'sorts': JsonArray(
        items: JsonObject(
          properties: {
            'field_id': JsonString(),
            'direction': JsonString(enumValues: ['asc', 'desc']),
          },
          required: ['field_id', 'direction'],
          additionalProperties: false,
        ),
      ),
    },
    required: ['workspace_id', 'view_id'],
    additionalProperties: false,
  );

  static const JsonObject _createDatabaseRowSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '工作区 ID，必须是客户端当前工作区'),
      'view_id': JsonString(description: '数据库视图 ID'),
      'cells': JsonArray(
        description: '要写入的单元格；字段名或字段 ID 均可',
        items: JsonObject(
          properties: {
            'field': JsonString(description: '字段名或字段 ID'),
            'value': JsonString(description: '文本值'),
          },
          required: ['field', 'value'],
          additionalProperties: false,
        ),
      ),
      'include_time': JsonBoolean(description: '日期字段是否包含时间，默认 false'),
    },
    required: ['workspace_id', 'view_id'],
    additionalProperties: false,
  );

  static const JsonObject _updateDatabaseCellSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '工作区 ID，必须是客户端当前工作区'),
      'view_id': JsonString(description: '数据库视图 ID'),
      'row_id': JsonString(description: '行 ID'),
      'field': JsonString(description: '字段名或字段 ID'),
      'value': JsonString(
        description: '文本值；日期用 ISO 8601，勾选字段用 true/false，'
            '多选和检查清单用逗号分隔，关联和附件字段不支持写入',
      ),
      'operation': JsonString(
        enumValues: ['set', 'clear', 'add', 'remove'],
        description: '省略时保留旧版写入行为',
      ),
      'option_ids':
          JsonArray(items: JsonString(), description: '选项ID；set替换选项全集，clear清空'),
      'include_time': JsonBoolean(description: '日期字段是否包含时间，默认 false'),
    },
    required: ['workspace_id', 'view_id', 'row_id', 'field'],
    additionalProperties: false,
  );

  static const JsonObject _deleteDatabaseRowSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '工作区 ID，必须是客户端当前工作区'),
      'view_id': JsonString(description: '数据库视图 ID'),
      'row_id': JsonString(description: '要删除的行 ID'),
    },
    required: ['workspace_id', 'view_id', 'row_id'],
    additionalProperties: false,
  );

  static const JsonObject _createDatabaseFieldSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '工作区 ID，必须是客户端当前工作区'),
      'view_id': JsonString(description: '数据库视图 ID'),
      'name': JsonString(description: '字段名'),
      'type': JsonString(
        description: '字段类型',
        enumValues: [
          'text',
          'number',
          'date',
          'single_select',
          'multi_select',
          'checkbox',
          'url',
          'checklist',
          'time',
          'relation',
          'media',
          'created_time',
          'last_edited_time',
          'summary',
          'translate',
        ],
      ),
      'before_field': JsonString(description: '插入到该字段之前；省略时追加到末尾'),
      'type_options': JsonObject(
        description: '该字段类型的结构化TypeOption参数；与type_options_base64二选一',
      ),
      'type_options_base64': JsonString(
        description: '该字段类型原生TypeOptionPB的Base64；结构见database_fields读取结果',
      ),
    },
    required: ['workspace_id', 'view_id', 'name', 'type'],
    additionalProperties: false,
  );

  static const JsonObject _updateDatabaseFieldSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '工作区 ID，必须是客户端当前工作区'),
      'view_id': JsonString(description: '数据库视图 ID'),
      'field': JsonString(description: '字段名或字段 ID'),
      'name': JsonString(description: '新的字段名'),
      'type': JsonString(description: '新的字段类型，同create_database_field'),
      'type_options': JsonObject(description: '按当前字段类型解析的选项；与name/type分开提交'),
    },
    required: ['workspace_id', 'view_id', 'field'],
    additionalProperties: false,
  );

  static const JsonObject _deleteDatabaseFieldSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '工作区 ID，必须是客户端当前工作区'),
      'view_id': JsonString(description: '数据库视图 ID'),
      'field': JsonString(description: '字段名或字段 ID'),
    },
    required: ['workspace_id', 'view_id', 'field'],
    additionalProperties: false,
  );

  static const JsonObject _searchSchema = JsonObject(
    properties: {
      'query': JsonString(description: '检索关键词'),
      'workspace_id': JsonString(description: '可选，限定到指定工作区'),
      'limit': JsonInteger(
        description: '返回数量上限，默认 20，最大 50',
        minimum: 1,
        maximum: 50,
      ),
    },
    required: ['query'],
    additionalProperties: false,
  );

  static const JsonObject _createWorkspaceSchema = JsonObject(
    properties: {
      'name': JsonString(description: '工作区名称'),
      'workspace_type': JsonString(
        enumValues: ['local', 'cloud'],
        description: '省略时与当前工作区同类型',
      ),
    },
    required: ['name'],
    additionalProperties: false,
  );

  static const JsonObject _createSpaceSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '客户端当前工作区 ID'),
      'name': JsonString(description: '空间名称'),
      'visibility': JsonString(
        description: 'private：侧栏私有空间；shared：侧栏协作空间',
        enumValues: ['private', 'shared'],
      ),
    },
    required: ['workspace_id', 'name', 'visibility'],
    additionalProperties: false,
  );

  static const JsonObject _openWorkspaceSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '要切换到的目标工作区 ID'),
    },
    required: ['workspace_id'],
    additionalProperties: false,
  );

  static const JsonObject _createPageSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '工作区 ID，必须是客户端当前工作区'),
      'parent_id': JsonString(description: '父空间或父页面 ID'),
      'title': JsonString(description: '页面标题'),
      'markdown': JsonString(description: '可选，页面初始正文（Markdown）'),
    },
    required: ['workspace_id', 'parent_id', 'title'],
    additionalProperties: false,
  );

  static const JsonObject _renamePageSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '工作区 ID，必须是客户端当前工作区'),
      'page_id': JsonString(description: '页面 ID'),
      'title': JsonString(description: '新的页面标题'),
    },
    required: ['workspace_id', 'page_id', 'title'],
    additionalProperties: false,
  );

  static const JsonObject _movePageSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '工作区 ID，必须是客户端当前工作区'),
      'page_id': JsonString(description: '要移动的页面 ID'),
      'new_parent_id': JsonString(description: '新的父空间或父页面 ID'),
      'after_page_id': JsonString(description: '放到该同级页面之后；省略或空字符串放到最前面'),
    },
    required: ['workspace_id', 'page_id', 'new_parent_id'],
    additionalProperties: false,
  );

  static const JsonObject _appendContentSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '工作区 ID，必须是客户端当前工作区'),
      'page_id': JsonString(description: '页面 ID'),
      'markdown': JsonString(description: '要追加到页面末尾的 Markdown 内容'),
    },
    required: ['workspace_id', 'page_id', 'markdown'],
    additionalProperties: false,
  );

  static const JsonObject _insertBlockSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '工作区 ID，必须是客户端当前工作区'),
      'page_id': JsonString(description: '页面 ID'),
      'parent_block_id': JsonString(description: '父块 ID；省略时插入到页面根块'),
      'after_block_id': JsonString(description: '插入到该块之后；省略时追加到父块末尾'),
      'block_type': JsonString(
        description: '块类型，见枚举；不同块类型使用对应可选字段',
        enumValues: [
          'paragraph',
          'heading1',
          'heading2',
          'heading3',
          'bulleted_list',
          'numbered_list',
          'todo_list',
          'quote',
          'divider',
          'toggle_list',
          'toggle_heading1',
          'toggle_heading2',
          'toggle_heading3',
          'code',
          'callout',
          'math_equation',
          'image',
          'video',
          'file',
          'gallery',
          'link_preview',
          'sub_page',
          'columns',
          'table',
          'outline',
          'grid',
          'board',
          'calendar',
          'date',
        ],
      ),
      'text': JsonString(description: '块文本；divider、image、video、file 忽略该字段'),
      'checked': JsonBoolean(description: 'todo_list 是否勾选，默认 false'),
      'collapsed': JsonBoolean(description: 'toggle 类块是否折叠，默认 false'),
      'language': JsonString(description: 'code 块语言，如 dart、python'),
      'icon': JsonString(description: 'callout 块图标 emoji，默认 📌'),
      'formula': JsonString(description: 'math_equation 的 LaTeX 公式；为空时使用 text'),
      'url': JsonString(description: 'image、video、file、link_preview 的资源地址（必填）'),
      'file_name': JsonString(description: 'file 块显示名称，可选'),
      'image_urls': JsonArray(
        items: JsonString(),
        description: 'gallery 的图片地址列表（必填）',
      ),
      'page_id_ref': JsonString(description: 'sub_page 指向的页面 ID（必填，会自动创建子页面）'),
      'column_count': JsonInteger(
        description: 'columns 的列数，默认 2，范围 2~4',
        minimum: 2,
        maximum: 4,
      ),
      'rows': JsonArray(
        items: JsonArray(items: JsonString()),
        description: 'table 的单元格文本，按行给出；每行列数需一致，首行作为表头',
      ),
      'header_row': JsonBoolean(description: 'table 是否启用表头行，默认 true'),
      'header_column': JsonBoolean(description: 'table 是否启用表头列，默认 false'),
      'database_id': JsonString(
        description: 'database_id 可以是数据库 ID 或数据库视图 ID；传入视图 ID 会自动解析',
      ),
      'date': JsonString(
        description: 'date 在独立段落中插入日期（ISO 8601），省略时使用当前时间；提醒绑定新段落。',
      ),
      'include_time': JsonBoolean(description: 'date 是否带时间，默认 false'),
      'reminder': JsonString(
        description: 'date 的提醒时间；省略表示不创建提醒',
        enumValues: [
          'at_time_of_event',
          'five_mins_before',
          'ten_mins_before',
          'fifteen_mins_before',
          'thirty_mins_before',
          'one_hour_before',
          'two_hours_before',
          'on_day_of_event',
          'one_day_before',
          'two_days_before',
          'one_week_before',
          'custom',
        ],
      ),
      'reminder_minutes': JsonInteger(
        description: 'reminder=custom 时提前的分钟数，默认 30',
        minimum: 1,
        maximum: 60 * 24 * 30,
      ),
    },
    required: ['workspace_id', 'page_id', 'block_type'],
    additionalProperties: false,
  );

  static const JsonObject _updateBlockSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '工作区 ID，必须是客户端当前工作区'),
      'page_id': JsonString(description: '页面 ID'),
      'block_id': JsonString(description: '要更新的块 ID'),
      'text': JsonString(description: '新的块文本，空字符串表示清空；省略时保留原文本'),
      'checked': JsonBoolean(description: 'todo_list 新的勾选状态，可选'),
      'collapsed': JsonBoolean(description: 'toggle 类块新的折叠状态，可选'),
      'language': JsonString(description: 'code 块新的语言，如 dart、python'),
      'icon': JsonString(description: 'callout 块新的图标 emoji'),
      'header_row': JsonBoolean(description: 'table 是否启用表头行'),
      'header_column': JsonBoolean(description: 'table 是否启用表头列'),
    },
    required: ['workspace_id', 'page_id', 'block_id'],
    additionalProperties: false,
  );

  static const JsonObject _deleteBlockSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '工作区 ID，必须是客户端当前工作区'),
      'page_id': JsonString(description: '页面 ID'),
      'block_id': JsonString(description: '要删除的块 ID，会同时删除其所有子块'),
    },
    required: ['workspace_id', 'page_id', 'block_id'],
    additionalProperties: false,
  );

  static const JsonObject _listTrashSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '工作区 ID，必须是客户端当前工作区'),
    },
    required: ['workspace_id'],
    additionalProperties: false,
  );

  static const JsonObject _duplicatePageSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '工作区 ID，必须是客户端当前工作区'),
      'page_id': JsonString(description: '要复制的页面 ID'),
      'parent_page_id': JsonString(
        description: '副本放在哪个页面下；省略时与源页面同级',
      ),
      'include_children': JsonBoolean(
        description: '是否连同子页面一起复制，默认 true',
      ),
    },
    required: ['workspace_id', 'page_id'],
    additionalProperties: false,
  );

  static const JsonObject _moveBlockSchema = JsonObject(
    properties: {
      'workspace_id': JsonString(description: '工作区 ID，必须是客户端当前工作区'),
      'page_id': JsonString(description: '页面 ID'),
      'block_id': JsonString(description: '要移动的块 ID，会连同子块一起移动'),
      'parent_block_id': JsonString(
        description: '目标父块；省略时沿用当前父块',
      ),
      'after_block_id': JsonString(
        description: '移动到该块之后；省略时追加到目标父块末尾。给出时以它的父块为目标父块',
      ),
    },
    required: ['workspace_id', 'page_id', 'block_id'],
    additionalProperties: false,
  );

  /// 工具注册表：MCP 传输层与内部 AI 共用同一份定义与处理函数。
  ///
  /// 内部 AI 通过 [executeTool] 调用，不经过 MCP 协议，但走完全相同的业务逻辑，
  /// 避免两套入口各自实现笔记操作。
  List<McpToolSpec> get toolSpecs => _toolSpecs;

  /// MCP 与内部 AI 共用同一工具目录。
  late final List<McpToolSpec> _toolSpecs = _withQueries([
    McpToolSpec(
      name: 'get_context',
      description: '返回当前登录账号标识、当前工作区和客户端状态，不返回登录凭据。',
      inputSchema: _noArgsSchema,
      readOnly: true,
      handler: (_) => _getContext(),
    ),
    McpToolSpec(
      name: 'list_workspaces',
      description: '列出当前账号可访问的工作区，包含 ID、名称、类型和当前工作区标记。',
      inputSchema: _noArgsSchema,
      readOnly: true,
      handler: (_) => _listWorkspaces(),
    ),
    McpToolSpec(
      name: 'list_pages',
      description: '列出当前工作区中指定父级下的直接子视图（空间、页面或数据库）。'
          '省略 parent_id 时返回工作区根级视图；用返回的 page_id 继续向下展开。',
      inputSchema: _listPagesSchema,
      readOnly: true,
      handler: _listPages,
    ),
    McpToolSpec(
      name: 'get_page',
      description: '读取文档页面的元信息、正文文本和可定位的内容块 ID。'
          '非文档页面只返回元信息并标记 content_supported=false。',
      inputSchema: _pageIdSchema,
      readOnly: true,
      handler: _getPage,
    ),
    McpToolSpec(
      name: 'list_blocks',
      description: '按深度优先读取结构化内容块。用 next_offset 续读，直到 has_more=false。'
          '长文本块用 document_text.get_block 读取完整原文及格式。',
      inputSchema: _listBlocksSchema,
      readOnly: true,
      handler: _listBlocks,
    ),
    McpToolSpec(
      name: 'query_database',
      description: '读取表格/看板/日历的行，支持分页、筛选、排序与指定行ID；cells_by_id保留同名字段。',
      inputSchema: _queryDatabaseSchema,
      readOnly: true,
      handler: _queryDatabase,
    ),
    McpToolSpec(
      name: 'create_database_row',
      description: '在表格/看板/日历视图中新增一行，可同时写入若干单元格。',
      inputSchema: _createDatabaseRowSchema,
      handler: _createDatabaseRow,
    ),
    McpToolSpec(
      name: 'update_database_cell',
      description: '按字段名或字段ID更新或清空单元格；选项字段支持按ID替换、追加或移除。',
      inputSchema: _updateDatabaseCellSchema,
      handler: _updateDatabaseCell,
    ),
    McpToolSpec(
      name: 'delete_database_row',
      description: '删除表格/看板/日历视图中的一行。',
      inputSchema: _deleteDatabaseRowSchema,
      destructive: true,
      handler: _deleteDatabaseRow,
    ),
    McpToolSpec(
      name: 'create_database_field',
      description: '在数据库视图中新增一个字段（列）。',
      inputSchema: _createDatabaseFieldSchema,
      handler: _createDatabaseField,
    ),
    McpToolSpec(
      name: 'update_database_field',
      description: '重命名、转换类型或修改现有字段选项。',
      inputSchema: _updateDatabaseFieldSchema,
      handler: _updateDatabaseField,
    ),
    McpToolSpec(
      name: 'delete_database_field',
      description: '删除数据库字段及其数据。',
      inputSchema: _deleteDatabaseFieldSchema,
      destructive: true,
      handler: _deleteDatabaseField,
    ),
    McpToolSpec(
      name: 'search_notes',
      description: '按关键词检索当前工作区标题和已索引正文，忽略大小写。'
          '返回页面 ID、标题、命中摘要和工作区；complete=false 时查看 warning。',
      inputSchema: _searchSchema,
      readOnly: true,
      handler: _searchNotes,
    ),
    McpToolSpec(
      name: 'get_backlinks',
      description: '查询一个页面的双向链接：哪些页面链接到它（反向链接）、'
          '它链接到哪些页面（正向链接）、以及尚未解析到真实页面的悬空链接；支持段落过滤、分页、引用次数和片段读取。'
          '反向链接是本地派生索引，只覆盖本机已同步过的页面。',
      inputSchema: _noteRelationsSchema,
      readOnly: true,
      handler: _getBacklinks,
    ),
    McpToolSpec(
      name: 'get_workspace_links_graph',
      description: '返回当前工作区的全部页面链接边（双向链接的结构图数据），'
          '包含可访问笔记节点（含孤立笔记）和按权限过滤的原始引用边。'
          '局部、方向、段落引用筛选请使用 get_note_graph。',
      inputSchema: _linksGraphSchema,
      readOnly: true,
      handler: _getWorkspaceLinksGraph,
    ),
    McpToolSpec(
      name: 'reindex_page_links',
      description: '对一个页面重建双向链接索引（从正文重新提取链接边）。'
          '用于反链结果与正文不一致时的修复；不会改动页面内容本身。',
      inputSchema: _pageIdSchema,
      handler: _reindexPageLinks,
    ),
    ..._noteLinkSpecs,
    McpToolSpec(
      name: 'create_workspace',
      description: '按名称创建本地或云工作区（缺省使用当前类型），返回新工作区 ID，不会自动切换。'
          '创建侧栏私有/协作空间请使用 create_space。',
      inputSchema: _createWorkspaceSchema,
      handler: _createWorkspace,
    ),
    McpToolSpec(
      name: 'open_workspace',
      description: '切换客户端当前工作区。该操作会改变用户界面上下文，成功后在返回结果中给出实际上下文。',
      inputSchema: _openWorkspaceSchema,
      handler: _openWorkspace,
    ),
    McpToolSpec(
      name: 'create_space',
      description: '在当前工作区侧栏的「私有」或「协作」分组下创建空间，'
          '按 visibility 设置权限，返回 space_id；可作为 create_page 的 parent_id。',
      inputSchema: _createSpaceSchema,
      handler: _createSpace,
    ),
    McpToolSpec(
      name: 'create_page',
      description: '在指定空间或页面下创建普通文档页面，可选携带初始 Markdown 内容；不会自动打开页面。'
          '创建私有/协作空间请使用 create_space。',
      inputSchema: _createPageSchema,
      handler: _createPage,
    ),
    McpToolSpec(
      name: 'rename_page',
      description: '修改页面标题。',
      inputSchema: _renamePageSchema,
      handler: _renamePage,
    ),
    McpToolSpec(
      name: 'move_page',
      description: '在当前工作区移动页面或调整同级顺序，拒绝形成循环。',
      inputSchema: _movePageSchema,
      handler: _movePage,
    ),
    McpToolSpec(
      name: 'delete_page',
      description: '将页面移入回收站（不永久删除）。',
      inputSchema: _pageIdSchema,
      destructive: true,
      handler: _deletePage,
    ),
    McpToolSpec(
      name: 'list_trash',
      description: '列出回收站里的页面，可用于找到要恢复的页面 ID。',
      inputSchema: _listTrashSchema,
      readOnly: true,
      handler: _listTrash,
    ),
    McpToolSpec(
      name: 'duplicate_page',
      description: '复制页面（含子页面），副本标题追加「副本」后缀。',
      inputSchema: _duplicatePageSchema,
      handler: _duplicatePage,
    ),
    McpToolSpec(
      name: 'restore_page',
      description: '从回收站恢复页面。',
      inputSchema: _pageIdSchema,
      handler: _restorePage,
    ),
    McpToolSpec(
      name: 'append_content',
      description: '将 Markdown 内容追加到文档页面末尾，返回新增块的 ID。',
      inputSchema: _appendContentSchema,
      handler: _appendContent,
    ),
    McpToolSpec(
      name: 'insert_block',
      description: '在指定父块下插入一个内容块，可指定插入到某个块之后。',
      inputSchema: _insertBlockSchema,
      handler: _insertBlock,
    ),
    McpToolSpec(
      name: 'update_block',
      description: '按块 ID 更新属性，text 会替换整块纯文本。局部改写或保留样式用 document_text，'
          '转换标题等块类型用 document_blocks。',
      inputSchema: _updateBlockSchema,
      handler: _updateBlock,
    ),
    McpToolSpec(
      name: 'delete_block',
      description: '删除指定块及其所有子块。',
      inputSchema: _deleteBlockSchema,
      destructive: true,
      handler: _deleteBlock,
    ),
    McpToolSpec(
      name: 'move_block',
      description: '把块（连同子块）移动到另一个父块下或调整同级顺序。',
      inputSchema: _moveBlockSchema,
      handler: _moveBlock,
    ),
    ..._workspaceSpecs,
    ..._cloudSpecs,
    ..._knowledgeSpecs,
    ..._knowledgeExtraSpecs,
    ..._knowledgeSyncSpecs,
    ..._librarySpecs,
    ..._artifactSpecs,
    ..._workspaceAgentSpecs,
    ..._calendarSpecs,
    ..._documentSpecs,
    ..._nativeSpecs,
    ..._personalSpecs,
    ..._nativeProductSpecs,
    ..._fileSpecs,
    ..._cloudProductSpecs,
    ..._graphTemplateSpecs,
    ..._agentSpecs,
    ..._appSpecs,
    ..._canvasSpecs,
    ..._storageSpecs,
    ..._accountSpecs,
    ..._writingSpecs,
  ]);

  /// 按名称执行工具，内部 AI 使用。未知工具名返回带 isError 的结果，不抛异常。
  Future<CallToolResult> executeTool(
    String name,
    Map<String, dynamic> args, {
    DocumentEditPreview? approvedBatch,
  }) async {
    try {
      (name, args) = resolveCall(name, args);
    } on FormatException catch (error) {
      return _error('invalid_params', error.message);
    }
    final spec = toolSpecs.where((s) => s.name == name).firstOrNull;
    if (spec == null) {
      return _error('unknown_tool', '未知工具：$name');
    }
    if (approvedBatch != null) {
      if (name != 'document_blocks' || args['action'] != 'batch_edit') {
        return _error('invalid_params', '预览与本次操作不匹配。');
      }
      return _instrument(name, args, (input) => _editBatch(input, approvedBatch));
    }
    return _instrument(name, args, spec.handler);
  }

  Future<CallToolResult> executeAgentAutomation(
    Map<String, dynamic> args, {
    required Future<bool> Function(Map<String, dynamic>) approve,
    required Future<bool> Function() isCurrent,
  }) =>
      _instrument(
        createAutomationTool,
        args,
        (input) => _createScheduledAutomation(
          input,
          approve: approve,
          isCurrent: isCurrent,
        ),
        // Cloud waits 140s: 10s for the initial grant check, 125s here, 5s to reply.
        timeout: const Duration(seconds: 125),
      );

  /// 把 [toolSpecs] 注册到 MCP Server。新增工具只改 [toolSpecs]，
  /// 这里不需要再逐条登记，避免两处定义漂移。
  ///
  /// Agent 通道会跳过被用户关掉的工具：不对外声明，Agent 也就看不到。
  void registerAll(McpServer server) {
    for (final spec in exposedTools) {
      server.registerTool(
        spec.name,
        description: spec.description,
        inputSchema: spec.inputSchema,
        annotations: spec.annotations,
        callback: (args, extra) => executeTool(spec.name, args),
      );
    }
  }

  /// 记录工具名、目标 ID、耗时和结果；不记录正文、Markdown 或 Token。
  Future<CallToolResult> _instrument(
    String name,
    Map<String, dynamic> args,
    Future<CallToolResult> Function(Map<String, dynamic> args) handler, {
    Duration timeout = _toolTimeout,
  }) async {
    final stopwatch = Stopwatch()..start();
    final target = _targetIds(args);
    try {
      if (isAuthorizationCurrent?.call() == false) {
        return _error('permission_denied', '当前工具会话已失效，请重新授权。');
      }
      final spec = toolSpecs.firstWhere((spec) => spec.name == name);
      if (!isAgentChannel || _allowed(name)) spec.inputSchema.validate(args);
      if (const [
            'create_database_row',
            'delete_database_row',
            'create_database_field',
            'update_database_field',
            'delete_database_field',
          ].contains(name) &&
          (!isAgentChannel || _allowed(name))) {
        final check = await _requireDatabaseView(
          _requiredString(args, 'workspace_id'),
          _requiredString(args, 'view_id'),
          write: true,
        );
        if (check != null) return check;
      }
      if (name == 'knowledge_upload') timeout = const Duration(minutes: 16);
      var expired = false;
      final result = isAgentChannel && !_allowed(name)
          ? _error('permission_denied', '该工具的权限已关闭：$name。')
          : await runZoned(
              () => handler(args),
              zoneValues: {
                _mcpExecutionScope: (
                  name: name,
                  active: () => !expired && stopwatch.elapsed < timeout,
                ),
              },
            ).timeout(timeout, onTimeout: () {
              expired = true;
              throw TimeoutException(name);
            });
      Log.info(
        '[MCP] tool=$name target=[$target] ok=${!result.isError} '
        'ms=${stopwatch.elapsedMilliseconds}',
      );
      _recordAudit(name, target, result.isError, stopwatch);
      return result;
    } on _McpRejection catch (e) {
      _recordAudit(name, target, true, stopwatch);
      return e.result;
    } on JsonSchemaValidationException catch (e) {
      _recordAudit(name, target, true, stopwatch);
      return _error('invalid_params', e.message);
    } on FormatException catch (e) {
      _recordAudit(name, target, true, stopwatch);
      return _error('invalid_params', e.message);
    } on TimeoutException {
      Log.error('[MCP] tool=$name target=[$target] timeout');
      _recordAudit(name, target, true, stopwatch);
      return _error('tool_timeout', '工具执行超时，请稍后查询确认结果，不要直接重试写入。');
    } on FlowyError catch (e) {
      _recordAudit(name, target, true, stopwatch);
      return _error('write_failed', '操作失败：${e.msg}');
    } catch (e, st) {
      Log.error(
        '[MCP] tool=$name target=[$target] error=$e ms=${stopwatch.elapsedMilliseconds}\n$st',
      );
      _recordAudit(name, target, true, stopwatch);
      return _error('internal', '工具执行异常，请检查客户端日志。');
    }
  }

  /// 外部 MCP 和问 AI 都记录操作，不记录正文。
  void _recordAudit(
    String tool,
    String target,
    bool isError,
    Stopwatch stopwatch,
  ) {
    if (!isAgentChannel) return;
    McpAuditLog.instance.record(
      McpAuditEntry(
        at: DateTime.now(),
        tool: tool,
        agent: _resolveAgentName(),
        target: target,
        isError: isError,
        durationMs: stopwatch.elapsedMilliseconds,
      ),
    );
  }

  String _resolveAgentName() {
    final name = agentName?.call().trim() ?? '';
    return name.isEmpty ? '未识别客户端' : name;
  }

  String _targetIds(Map<String, dynamic> args) {
    const keys = [
      'workspace_id',
      'page_id',
      'parent_id',
      'new_parent_id',
      'parent_block_id',
      'block_id',
      'target_page_id',
      'target_block_id',
      'focus_page_id',
      'view_id',
      'row_id',
      'field',
      'field_id',
      'conversation_id',
      'automation_id',
      'run_id',
      'base_id',
      'document_id',
      'request_id',
      'source_id',
      'file_id',
    ];
    final parts = <String>[];
    for (final key in keys) {
      final value = args[key];
      if (value is String && value.isNotEmpty) {
        parts.add('$key=$value');
      }
    }
    return parts.join(',');
  }

  Future<CallToolResult> _getContext() async {
    final profile = await _currentProfile();
    if (profile == null) {
      return _error('not_logged_in', '客户端未登录，请先在小马笔记中登录账号。');
    }
    final workspace = await _currentWorkspace();
    // WorkspacePB.name 是账号级工作区名（常为默认值 "Workspace"），实际展示名
    // 在 UserWorkspacePB 上，这里以工作区列表里的名字为准。
    final listedWorkspace =
        workspace == null ? null : await _workspaceById(profile, workspace.id);
    return _ok({
      'user': {
        'id': profile.id.toString(),
        'name': profile.name,
        'email': profile.email,
      },
      'current_workspace': workspace == null
          ? null
          : {
              'workspace_id': workspace.id,
              'name': listedWorkspace?.name ?? workspace.name,
            },
      'server': {'endpoint': endpoint, 'version': version},
    });
  }

  Future<CallToolResult> _listWorkspaces() async {
    final profile = await _currentProfile();
    if (profile == null) {
      return _error('not_logged_in', '客户端未登录，请先在小马笔记中登录账号。');
    }
    final result = await UserBackendService(userId: profile.id).getWorkspaces();
    final workspaces = result.fold((items) => items, (error) {
      Log.error('[MCP] list_workspaces failed: $error');
      return null;
    });
    if (workspaces == null) {
      return _error('internal', '读取工作区列表失败。');
    }
    final current = await _currentWorkspace();
    return _ok({
      'workspaces': workspaces.take(100).map((workspace) {
        return {
          'workspace_id': workspace.workspaceId,
          'name': workspace.name,
          'type': workspace.workspaceType.name,
          'is_current': workspace.workspaceId == current?.id,
        };
      }).toList(),
    });
  }

  Future<CallToolResult> _listPages(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id');
    if (workspaceId == null || workspaceId.isEmpty) {
      return _error('invalid_params', '缺少 workspace_id。');
    }
    final contextError = await _validateWorkspace(workspaceId);
    if (contextError != null) return contextError;

    final parentId = _stringArg(args, 'parent_id')?.trim() ?? '';
    final limit = _intArg(args, 'limit', _defaultPageLimit, 1, _maxLimit);
    final offset = _intArg(args, 'offset', 0, 0, 1 << 30);
    final effectiveParent = parentId.isEmpty ? workspaceId : parentId;

    final scope = await _noteViews(workspaceId);
    if (effectiveParent != workspaceId && !scope.containsKey(effectiveParent)) {
      return _error('not_found', '父页面不存在或无权访问。');
    }

    final result =
        await ViewBackendService.getChildViews(viewId: effectiveParent);
    final views = result.fold(
      (views) => views
          .where(
            (v) =>
                scope[v.id]?.parentViewId == effectiveParent &&
                v.parentViewId == effectiveParent,
          )
          .toList(),
      (error) {
        Log.error('[MCP] list_pages failed: $error');
        return null;
      },
    );
    if (views == null) {
      return _error('not_found', '无法读取该父级下的页面。');
    }

    final page = views.skip(offset).take(limit).map(_viewToJson).toList();
    return _ok({
      'workspace_id': workspaceId,
      'parent_id': effectiveParent,
      'pages': page,
      'total': views.length,
      'has_more': offset + page.length < views.length,
    });
  }

  Future<CallToolResult> _getPage(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id');
    final pageId = _stringArg(args, 'page_id');
    if (workspaceId == null ||
        workspaceId.isEmpty ||
        pageId == null ||
        pageId.isEmpty) {
      return _error('invalid_params', '缺少 workspace_id 或 page_id。');
    }
    final contextError = await _validateWorkspace(workspaceId);
    if (contextError != null) return contextError;

    final view = await _view(workspaceId, pageId);
    if (view == null) {
      return _error('not_found', '页面不存在或无权访问。');
    }
    if (view.workspaceId.isNotEmpty && view.workspaceId != workspaceId) {
      return _error('workspace_mismatch', '页面不属于指定工作区。');
    }
    if (view.isSpace || view.layout != ViewLayoutPB.Document || isHandwritingNote(view)) {
      return _ok({
        'page': _viewToJson(view),
        'content_supported': false,
        'reason': view.isSpace ? '空间是页面容器，不提供正文' : '仅文档页面支持读取正文',
        'text': '',
        'blocks': <Map<String, dynamic>>[],
      });
    }

    final data = await _readDocument(pageId, workspaceId);
    if (data == null) {
      return _error('document_unavailable', '无法读取页面正文，文档可能尚未同步到本机。');
    }
    final document = data.toDocument();
    if (document == null) {
      return _error('document_unavailable', '无法解析页面正文。');
    }
    final blocks = _flattenDocument(document.root);
    final text = blocks
        .map((block) => block.text)
        .where((text) => text.isNotEmpty)
        .join('\n');
    var end = _textBoundary(
      text,
      min(text.length, forAskAi ? 5000 : _maxTextChars),
    );
    while (forAskAi && jsonEncode(text.substring(0, end)).length > 6000) {
      end = _textBoundary(text, end ~/ 2);
    }
    return _blockPage(blocks, 0, _defaultPageLimit, {
      'page': _viewToJson(view),
      'content_supported': true,
      'text': text.substring(0, end),
      'text_truncated': end < text.length,
      'block_count': blocks.length,
    });
  }

  Future<CallToolResult> _listBlocks(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id');
    final pageId = _stringArg(args, 'page_id');
    if (workspaceId == null ||
        workspaceId.isEmpty ||
        pageId == null ||
        pageId.isEmpty) {
      return _error('invalid_params', '缺少 workspace_id 或 page_id。');
    }
    final contextError = await _validateWorkspace(workspaceId);
    if (contextError != null) return contextError;

    final view = await _view(workspaceId, pageId);
    if (view == null) {
      return _error('not_found', '页面不存在或无权访问。');
    }
    if (view.workspaceId.isNotEmpty && view.workspaceId != workspaceId) {
      return _error('workspace_mismatch', '页面不属于指定工作区。');
    }
    if (view.isSpace || view.layout != ViewLayoutPB.Document) {
      return _error('unsupported_layout', '仅文档页面支持读取内容块。');
    }

    final data = await _readDocument(pageId, workspaceId);
    if (data == null) {
      return _error('document_unavailable', '无法读取页面正文，文档可能尚未同步到本机。');
    }
    final document = data.toDocument();
    if (document == null) {
      return _error('document_unavailable', '无法解析页面正文。');
    }
    final parentBlockId = _stringArg(args, 'parent_block_id')?.trim() ?? '';
    final start = parentBlockId.isEmpty || parentBlockId == pageId
        ? document.root
        : _findNode(document, parentBlockId);
    if (start == null) {
      return _error('not_found', '父块不存在。');
    }

    final limit = _intArg(args, 'limit', _defaultBlockLimit, 1, _maxLimit);
    final offset = _intArg(args, 'offset', 0, 0, 1 << 30);
    final blocks = _flattenDocument(start);
    return _blockPage(blocks, offset, limit, {
      'page_id': pageId,
      'parent_block_id': parentBlockId.isEmpty ? null : parentBlockId,
      'total': blocks.length,
    });
  }

  CallToolResult _blockPage(
    List<_McpBlock> blocks,
    int offset,
    int limit,
    Map<String, dynamic> body,
  ) {
    final page = <Map<String, dynamic>>[];
    var remaining =
        forAskAi ? _notePageBudget - jsonEncode(body).length - 100 : 0;
    for (final block in blocks.skip(offset).take(limit)) {
      final item = _blockToJson(block);
      if (forAskAi) {
        var size = jsonEncode(item).length + 1;
        if (size > remaining) {
          if (page.isNotEmpty) break;
          // Keep an addressable row even when one embedded media field is huge.
          item
            ..remove('attributes')
            ..remove('url')
            ..remove('image_urls')
            ..['attributes_truncated'] = true;
          size = jsonEncode(item).length + 1;
          if (size > remaining) {
            item['text'] = '';
            item['text_truncated'] = true;
            size = jsonEncode(item).length + 1;
          }
          if (size > remaining) {
            return _error('oversized_block', '页面元数据过长，请用 list_blocks 分页读取。');
          }
        }
        remaining -= size;
      }
      page.add(item);
    }
    final next = offset + page.length;
    final more = next < blocks.length;
    return _ok({
      ...body,
      'blocks': page,
      if (body.containsKey('page')) 'blocks_truncated': more,
      'has_more': more,
      'next_offset': more ? next : null,
    });
  }

  Future<CallToolResult> _queryDatabase(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    final viewId = _stringArg(args, 'view_id')?.trim() ?? '';
    if (workspaceId.isEmpty || viewId.isEmpty) {
      return _error('invalid_params', '缺少 workspace_id 或 view_id。');
    }
    final contextError = await _validateWorkspace(workspaceId);
    if (contextError != null) return contextError;
    final resourceError = await _requireDatabaseView(workspaceId, viewId);
    if (resourceError != null) return resourceError;

    final opened =
        await DatabaseViewBackendService(viewId: viewId).openDatabase();
    final database = opened.fold((db) => db, (err) => null);
    if (database == null) {
      return _error('not_found', '数据库视图不存在或无权访问。');
    }

    final requested = (args['field_ids'] as List?)
            ?.whereType<String>()
            .where((id) => id.isNotEmpty)
            .toSet() ??
        const <String>{};
    final fields = await _databaseFields(viewId);
    if (fields == null) {
      return _error('internal', '读取数据库字段失败。');
    }
    final visibleFields = fields
        .where((field) => requested.isEmpty || requested.contains(field.id))
        .toList();
    if (visibleFields.isEmpty) {
      return _error('not_found', '没有匹配的字段。');
    }

    final limit = _intArg(args, 'limit', 20, 1, 100);
    final offset = _intArg(args, 'offset', 0, 0, 0x7fffffff);
    final requestedRows = (args['row_ids'] as List?)?.cast<String>().toSet();
    final filters = (args['filters'] as List? ?? []).cast<Map>();
    final sorts = (args['sorts'] as List? ?? []).cast<Map>();
    final fieldIds = fields.map((f) => f.id).toSet();
    if ([...filters, ...sorts]
        .any((rule) => !fieldIds.contains(rule['field_id']))) {
      return _error('invalid_params', '筛选或排序字段不存在。');
    }
    final rows = database.rows
        .where((row) => requestedRows == null || requestedRows.contains(row.id))
        .toList();
    final needsAll = filters.isNotEmpty || sorts.isNotEmpty;
    final visible = needsAll ? rows : rows.skip(offset).take(limit);
    final rowJson = <Map<String, dynamic>>[];
    for (final row in visible) {
      final cells = <String, String>{};
      final cellsById = <String, dynamic>{};
      for (final field in needsAll ? fields : visibleFields) {
        final cellResult = await DatabaseEventGetCell(
          CellIdPB()
            ..viewId = viewId
            ..rowId = row.id
            ..fieldId = field.id,
        ).send();
        final cell = cellResult.fold((value) => value, (err) => null);
        if (cell == null) {
          return _error('read_failed', '读取单元格失败：${row.id}/${field.id}');
        }
        final text = formatCellValue(field.fieldType, cell.data);
        cells[field.name] = text;
        cellsById[field.id] = {
          'type': field.fieldType.name,
          'text': text,
          'raw_base64': base64Encode(cell.data),
        };
      }
      rowJson.add({'row_id': row.id, 'cells': cells, 'cells_by_id': cellsById});
    }
    final selected =
        needsAll ? filterDatabaseRows(rowJson, filters, sorts) : rowJson;
    final total = needsAll ? selected.length : rows.length;
    final page =
        needsAll ? selected.skip(offset).take(limit).toList() : selected;

    return _ok({
      'view_id': viewId,
      'layout': database.layoutType.name,
      'fields': visibleFields
          .map(
            (field) => {
              'id': field.id,
              'name': field.name,
              'type': field.fieldType.name,
              'type_options_base64': base64Encode(field.typeOptionData),
            },
          )
          .toList(),
      'rows': page,
      'row_count': rows.length,
      'matched_count': total,
      'offset': offset,
      'next_offset': offset + page.length < total ? offset + page.length : null,
      'returned': page.length,
      'truncated': offset + page.length < total,
    });
  }

  Future<CallToolResult> _createDatabaseRow(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    final viewId = _stringArg(args, 'view_id')?.trim() ?? '';
    if (workspaceId.isEmpty || viewId.isEmpty) {
      return _error('invalid_params', '缺少 workspace_id 或 view_id。');
    }
    final contextError = await _requireWriteAccess(workspaceId);
    if (contextError != null) return contextError;

    final fields = await _databaseFields(viewId);
    if (fields == null) {
      return _error('not_found', '数据库视图不存在或无权访问。');
    }

    // 先解析全部字段再建行，避免字段名写错时留下空行
    final pending = <(FieldPB, String)>[];
    final rawCells = args['cells'];
    if (rawCells is List) {
      for (final entry in rawCells) {
        if (entry is! Map) continue;
        final key = '${entry['field'] ?? ''}';
        final value = '${entry['value'] ?? ''}';
        final field = _findField(fields, key);
        if (field == null) {
          return _error('invalid_params', '字段不存在：$key');
        }
        pending.add((field, value));
      }
    }

    final created = await RowBackendService.createRow(viewId: viewId);
    final row = created.fold((value) => value, (err) => null);
    if (row == null) {
      return _error('internal', '创建行失败。');
    }

    final includeTime = args['include_time'] == true;
    final errors = <String>[];
    for (final (field, value) in pending) {
      final error = await _writeCell(
        viewId: viewId,
        rowId: row.id,
        field: field,
        value: value,
        includeTime: includeTime,
      );
      if (error != null) errors.add('${field.name}: $error');
    }

    return _ok({
      'row_id': row.id,
      'written': pending.length - errors.length,
      if (errors.isNotEmpty) 'errors': errors,
    });
  }

  Future<CallToolResult> _updateDatabaseCell(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    final viewId = _stringArg(args, 'view_id')?.trim() ?? '';
    final rowId = _stringArg(args, 'row_id')?.trim() ?? '';
    final fieldKey = _stringArg(args, 'field')?.trim() ?? '';
    final value = _stringArg(args, 'value') ?? '';
    if (workspaceId.isEmpty ||
        viewId.isEmpty ||
        rowId.isEmpty ||
        fieldKey.isEmpty) {
      return _error(
        'invalid_params',
        '缺少 workspace_id、view_id、row_id 或 field。',
      );
    }
    final contextError = await _requireWriteAccess(workspaceId);
    if (contextError != null) return contextError;
    final resourceError =
        await _requireDatabaseView(workspaceId, viewId, write: true);
    if (resourceError != null) return resourceError;

    final fields = await _databaseFields(viewId);
    if (fields == null) {
      return _error('not_found', '数据库视图不存在或无权访问。');
    }
    final field = _findField(fields, fieldKey);
    if (field == null) {
      return _error('invalid_params', '字段不存在：$fieldKey');
    }

    final operation = args['operation'] as String?;
    if (operation == null && !args.containsKey('value')) {
      return _error('invalid_params', '旧版写入需要value；清空请使用operation=clear。');
    }
    final error = operation == null
        ? await _writeCell(
            viewId: viewId,
            rowId: rowId,
            field: field,
            value: value,
            includeTime: args['include_time'] == true,
          )
        : await _writeCellOperation(viewId, rowId, field, args);
    if (error != null) {
      return _error('write_failed', error);
    }

    // 回读一次，把实际落盘的值返回给调用方
    final cellResult = await DatabaseEventGetCell(
      CellIdPB()
        ..viewId = viewId
        ..rowId = rowId
        ..fieldId = field.id,
    ).send();
    final saved = cellResult.fold(
      (cell) => formatCellValue(cell.fieldType, cell.data),
      (err) => null,
    );

    return _ok({
      'row_id': rowId,
      'field_id': field.id,
      'field_name': field.name,
      'value': value,
      if (saved != null) 'saved_value': saved,
    });
  }

  Future<CallToolResult> _deleteDatabaseRow(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    final viewId = _stringArg(args, 'view_id')?.trim() ?? '';
    final rowId = _stringArg(args, 'row_id')?.trim() ?? '';
    if (workspaceId.isEmpty || viewId.isEmpty || rowId.isEmpty) {
      return _error('invalid_params', '缺少 workspace_id、view_id 或 row_id。');
    }
    final contextError = await _requireWriteAccess(workspaceId);
    if (contextError != null) return contextError;

    final result = await RowBackendService.deleteRows(viewId, [rowId]);
    final error = result.fold((_) => null, (err) => err.msg);
    if (error != null) {
      return _error('delete_failed', error);
    }

    final opened =
        await DatabaseViewBackendService(viewId: viewId).openDatabase();
    final database = opened.fold((db) => db, (err) => null);
    final stillExists = database?.rows.any((row) => row.id == rowId) ?? false;
    return _ok({'row_id': rowId, 'deleted': !stillExists});
  }

  Future<CallToolResult> _createDatabaseField(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    final viewId = _stringArg(args, 'view_id')?.trim() ?? '';
    final name = _stringArg(args, 'name')?.trim() ?? '';
    final typeKey = _stringArg(args, 'type')?.trim().toLowerCase() ?? '';
    if (workspaceId.isEmpty ||
        viewId.isEmpty ||
        name.isEmpty ||
        typeKey.isEmpty) {
      return _error('invalid_params', '缺少 workspace_id、view_id、name 或 type。');
    }
    final fieldType = _fieldTypes[typeKey];
    if (fieldType == null) {
      return _error(
        'invalid_params',
        '不支持的字段类型：$typeKey。可用：${_fieldTypes.keys.join('、')}',
      );
    }
    final contextError = await _requireWriteAccess(workspaceId);
    if (contextError != null) return contextError;

    final created = await FieldBackendService.createField(
      viewId: viewId,
      fieldType: fieldType,
      fieldName: name,
      typeOptionData: _fieldOptionBytes(fieldType, args),
    );
    final field = created.fold((value) => value, (err) => null);
    if (field == null) {
      return _error('internal', '创建字段失败。');
    }

    final beforeKey = _stringArg(args, 'before_field')?.trim() ?? '';
    String? warning;
    if (beforeKey.isNotEmpty) {
      final fields = await _databaseFields(viewId);
      final before = fields == null ? null : _findField(fields, beforeKey);
      if (before == null) {
        warning = '字段已创建，但 before_field=$beforeKey 不存在，已追加到末尾。';
      } else {
        await FieldBackendService.moveField(
          viewId: viewId,
          fromFieldId: field.id,
          toFieldId: before.id,
        );
      }
    }

    return _ok({
      'field_id': field.id,
      'name': field.name,
      'type': field.fieldType.name,
      if (warning != null) 'warning': warning,
    });
  }

  Future<CallToolResult> _updateDatabaseField(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    final viewId = _stringArg(args, 'view_id')?.trim() ?? '';
    final fieldKey = _stringArg(args, 'field')?.trim() ?? '';
    final newName = _stringArg(args, 'name')?.trim() ?? '';
    if (workspaceId.isEmpty ||
        viewId.isEmpty ||
        fieldKey.isEmpty ||
        (newName.isEmpty &&
            args['type'] == null &&
            args['type_options'] == null)) {
      return _error(
        'invalid_params',
        '需要workspace_id、view_id、field及name、type或type_options。',
      );
    }
    final contextError = await _requireWriteAccess(workspaceId);
    if (contextError != null) return contextError;

    final fields = await _databaseFields(viewId);
    if (fields == null) {
      return _error('not_found', '数据库视图不存在或无权访问。');
    }
    final field = _findField(fields, fieldKey);
    if (field == null) {
      return _error('invalid_params', '字段不存在：$fieldKey');
    }

    if (args['type_options'] != null &&
        (args['type'] != null || newName.isNotEmpty)) {
      return _error('invalid_params', '请将字段选项与改名或类型转换分开提交。');
    }
    final newType = args['type'] == null ? null : _fieldTypes[args['type']];
    if (args['type'] != null && newType == null) {
      return _error('invalid_params', '未知字段类型。');
    }
    if (newType != null &&
        newType != field.fieldType &&
        !await _confirm('update_database_field', args)) {
      return _error('permission_denied', '用户未批准字段类型转换。');
    }
    final result = newType != null
        ? await FieldBackendService.updateFieldType(
            viewId: viewId,
            fieldId: field.id,
            fieldType: newType,
            fieldName: newName.isEmpty ? null : newName,
          )
        : args['type_options'] != null
            ? await FieldBackendService.updateFieldTypeOption(
                viewId: viewId,
                fieldId: field.id,
                typeOptionData: _fieldOptionBytes(field.fieldType, args)!,
              )
            : await FieldBackendService(
                viewId: viewId,
                fieldId: field.id,
              ).updateField(name: newName);
    final error = result.fold((_) => null, (err) => err.msg);
    if (error != null) {
      return _error('write_failed', error);
    }
    return _ok({
      'field_id': field.id,
      'old_name': field.name,
      'name': newName.isEmpty ? field.name : newName,
      if (newType != null) 'type': newType.name,
    });
  }

  Future<CallToolResult> _deleteDatabaseField(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    final viewId = _stringArg(args, 'view_id')?.trim() ?? '';
    final fieldKey = _stringArg(args, 'field')?.trim() ?? '';
    if (workspaceId.isEmpty || viewId.isEmpty || fieldKey.isEmpty) {
      return _error('invalid_params', '缺少 workspace_id、view_id 或 field。');
    }
    final contextError = await _requireWriteAccess(workspaceId);
    if (contextError != null) return contextError;

    final fields = await _databaseFields(viewId);
    if (fields == null) {
      return _error('not_found', '数据库视图不存在或无权访问。');
    }
    final field = _findField(fields, fieldKey);
    if (field == null) {
      return _error('invalid_params', '字段不存在：$fieldKey');
    }
    if (field.isPrimary) {
      return _error('invalid_params', '主字段不能删除。');
    }

    final result = await FieldBackendService.deleteField(
      viewId: viewId,
      fieldId: field.id,
    );
    final error = result.fold((_) => null, (err) => err.msg);
    if (error != null) {
      return _error('delete_failed', error);
    }

    final remaining = await _databaseFields(viewId);
    final stillExists = remaining?.any((item) => item.id == field.id) ?? false;
    return _ok({
      'field_id': field.id,
      'name': field.name,
      'deleted': !stillExists,
    });
  }

  /// 读取视图的全部字段定义；视图不存在时返回 null。
  Future<List<FieldPB>?> _databaseFields(String viewId) async {
    final opened =
        await DatabaseViewBackendService(viewId: viewId).openDatabase();
    final database = opened.fold((db) => db, (err) => null);
    if (database == null) return null;
    final fieldIds = database.fields
        .map((field) => field.fieldId)
        .where((id) => id.isNotEmpty)
        .toList();
    if (fieldIds.isEmpty) return const [];
    final result = await DatabaseEventGetFields(
      GetFieldPayloadPB()
        ..viewId = viewId
        ..fieldIds = (RepeatedFieldIdPB()
          ..items.addAll(fieldIds.map((id) => FieldIdPB(fieldId: id)))),
    ).send();
    return result.fold((value) => value.items.toList(), (err) => null);
  }

  /// 按字段 ID 或字段名匹配；两者都不命中时返回 null。
  static FieldPB? _findField(List<FieldPB> fields, String key) {
    final trimmed = key.trim();
    if (trimmed.isEmpty) return null;
    return fields.firstWhereOrNull((field) => field.id == trimmed) ??
        fields.firstWhereOrNull((field) => field.name == trimmed);
  }

  /// 按字段类型写入一个单元格；失败时返回可读原因。
  Future<String?> _writeCell({
    required String viewId,
    required String rowId,
    required FieldPB field,
    required String value,
    bool includeTime = false,
  }) async {
    final cellContext = CellContext(fieldId: field.id, rowId: rowId);
    switch (field.fieldType) {
      case FieldType.RichText:
      case FieldType.Number:
      case FieldType.URL:
      case FieldType.Time:
      case FieldType.Translate:
      case FieldType.Summary:
        final result = await CellBackendService.updateCell(
          viewId: viewId,
          cellContext: cellContext,
          data: value,
        );
        return result.fold((_) => null, (err) => err.msg);
      case FieldType.Checkbox:
        final result = await CellBackendService.updateCell(
          viewId: viewId,
          cellContext: cellContext,
          data: asBool(value) ? 'Yes' : 'No',
        );
        return result.fold((_) => null, (err) => err.msg);
      case FieldType.DateTime:
        final date = DateTime.tryParse(value.trim());
        if (date == null) {
          return '日期格式无法解析：$value（用 ISO 8601，如 2026-10-23T09:00:00）';
        }
        final result = await DateCellBackendService(
          viewId: viewId,
          fieldId: field.id,
          rowId: rowId,
        ).update(date: date, includeTime: includeTime);
        return result.fold((_) => null, (err) => err.msg);
      case FieldType.SingleSelect:
      case FieldType.MultiSelect:
        final names = splitValues(value);
        if (names.isEmpty) return '选项值为空。';
        final service = SelectOptionCellBackendService(
          viewId: viewId,
          fieldId: field.id,
          rowId: rowId,
        );
        final options = _selectOptions(field);
        for (final name in names) {
          final existing = options.firstWhereOrNull(
            (option) => option.name == name,
          );
          final result = existing != null
              ? await service.select(optionIds: [existing.id])
              : await service.create(name: name);
          final error = result.fold((_) => null, (err) => err.msg);
          if (error != null) return error;
        }
        return null;
      case FieldType.Checklist:
        final names = splitValues(value);
        if (names.isEmpty) return '检查清单值为空。';
        final service = ChecklistCellBackendService(
          viewId: viewId,
          fieldId: field.id,
          rowId: rowId,
        );
        for (final name in names) {
          final result = await service.create(name: name);
          final error = result.fold((_) => null, (err) => err.msg);
          if (error != null) return error;
        }
        return null;
      default:
        return '字段类型 ${field.fieldType.name} 暂不支持通过 MCP 写入。';
    }
  }

  @visibleForTesting
  static bool asBool(String value) {
    final normalized = value.trim().toLowerCase();
    return normalized == 'true' || normalized == '1' || normalized == 'yes';
  }

  @visibleForTesting
  static List<String> splitValues(String value) => value
      .split(',')
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toList();

  static List<SelectOptionPB> _selectOptions(FieldPB field) {
    if (field.typeOptionData.isEmpty) return const [];
    try {
      if (field.fieldType == FieldType.SingleSelect) {
        return SingleSelectTypeOptionPB.fromBuffer(field.typeOptionData)
            .options;
      }
      return MultiSelectTypeOptionPB.fromBuffer(field.typeOptionData).options;
    } catch (_) {
      return const [];
    }
  }

  /// 把数据库单元格的原始字节转成可读文本；未知类型退回 UTF-8 解码。
  @visibleForTesting
  static String formatCellValue(FieldType type, List<int> data) {
    if (data.isEmpty) return '';
    try {
      switch (type) {
        case FieldType.RichText:
        case FieldType.Number:
        case FieldType.Translate:
          return utf8.decode(data);
        case FieldType.Checkbox:
          return CheckboxCellDataPB.fromBuffer(data).isChecked
              ? 'true'
              : 'false';
        case FieldType.DateTime:
          final date = DateCellDataPB.fromBuffer(data);
          if (!date.hasTimestamp()) return '';
          final start = _formatTimestamp(
            date.timestamp,
            includeTime: date.includeTime,
          );
          if (!date.isRange || !date.hasEndTimestamp()) return start;
          final end = _formatTimestamp(
            date.endTimestamp,
            includeTime: date.includeTime,
          );
          return end.isEmpty ? start : '$start ~ $end';
        case FieldType.CreatedTime:
        case FieldType.LastEditedTime:
          final stamp = TimestampCellDataPB.fromBuffer(data);
          if (stamp.dateTime.isNotEmpty) return stamp.dateTime;
          if (!stamp.hasTimestamp()) return '';
          return _formatTimestamp(stamp.timestamp, includeTime: true);
        case FieldType.SingleSelect:
        case FieldType.MultiSelect:
          return SelectOptionCellDataPB.fromBuffer(data)
              .selectOptions
              .map((option) => option.name)
              .where((name) => name.isNotEmpty)
              .join(', ');
        case FieldType.Checklist:
          return ChecklistCellDataPB.fromBuffer(data)
              .selectedOptions
              .map((option) => option.name)
              .where((name) => name.isNotEmpty)
              .join(', ');
        case FieldType.URL:
          return URLCellDataPB.fromBuffer(data).content;
        case FieldType.Time:
          return formatTime(TimeCellDataPB.fromBuffer(data).time.toInt());
        case FieldType.Relation:
          return RelationCellDataPB.fromBuffer(data).rowIds.join(', ');
        case FieldType.Media:
          return MediaCellDataPB.fromBuffer(data)
              .files
              .map((file) => file.name)
              .where((name) => name.isNotEmpty)
              .join(', ');
        default:
          return utf8.decode(data, allowMalformed: true);
      }
    } catch (_) {
      return '';
    }
  }

  static String _formatTimestamp(Int64 seconds, {required bool includeTime}) {
    final date = DateTime.fromMillisecondsSinceEpoch(seconds.toInt() * 1000);
    final year = date.year.toString().padLeft(4, '0');
    final day = '$year-${_two(date.month)}-${_two(date.day)}';
    if (!includeTime) return day;
    return '$day ${_two(date.hour)}:${_two(date.minute)}';
  }

  static String _two(int value) => value.toString().padLeft(2, '0');

  Future<CallToolResult> _searchNotes(Map<String, dynamic> args) async {
    final query = _stringArg(args, 'query')?.trim();
    if (query == null || query.isEmpty) {
      return _error('invalid_params', '缺少 query。');
    }
    final profile = await _currentProfile();
    if (profile == null) {
      return _error('not_logged_in', '客户端未登录，请先在小马笔记中登录账号。');
    }
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    if (workspaceId.isNotEmpty) {
      final contextError = await _validateWorkspace(workspaceId);
      if (contextError != null) return contextError;
    }
    final limit = _intArg(args, 'limit', 20, 1, 50);

    final current =
        workspaceId.isEmpty ? (await _currentWorkspace())?.id : workspaceId;
    if (current == null || current.isEmpty) {
      return _error('not_logged_in', '客户端尚未打开任何工作区。');
    }
    final scope = await _noteViews(current);
    final pattern = RegExp(RegExp.escape(query), caseSensitive: false);
    final hits = <String, Map<String, dynamic>>{};
    void match(ViewPB view, String text) {
      if (hits.length >= limit || hits.containsKey(view.id)) return;
      final found = pattern.firstMatch(text);
      if (found == null) return;
      final start = _textBoundary(text, max(0, found.start - 60));
      final end = _textBoundary(text, min(text.length, found.end + 100));
      hits[view.id] = {
        'page_id': view.id,
        'title': view.name,
        'snippet': text.substring(start, end),
        'workspace_id': current,
      };
    }

    for (final view in scope.values) {
      if (!view.isSpace) match(view, view.name);
      if (hits.length == limit) break;
    }
    // The command palette cancels previous searches and emits a finish event
    // per provider. Query the indexes independently, without generating AI summaries.
    final clock = Stopwatch()..start();
    final warnings = <String>[];
    try {
      if (hits.length < limit) {
        final candidates = await NoteLinkService.findLocalCandidates(query)
            .timeout(_searchTimeout);
        for (final id in candidates) {
          if (hits.length == limit) break;
          final view = scope[id];
          if (view == null || view.isSpace || hits.containsKey(id) ||
              view.layout != ViewLayoutPB.Document || isHandwritingNote(view)) {
            continue;
          }
          final remaining = _searchTimeout - clock.elapsed;
          if (remaining <= Duration.zero) throw TimeoutException('local');
          final result = await DocumentEventGetDocumentText(
            OpenDocumentPayloadPB(documentId: id),
          ).send().timeout(remaining);
          if (result.isSuccess) {
            match(view, result.getOrThrow().text);
          } else if (warnings.isEmpty) {
            warnings.add('部分本地正文无法读取');
          }
        }
      }
    } on TimeoutException {
      warnings.add('本地检索超时');
    } on StateError {
      warnings.add('本地索引不可用');
    }
    if (hits.length < limit && profile.workspaceType == WorkspaceTypePB.ServerW) {
      final check = await _validateWorkspace(current);
      if (check != null) return check;
      try {
        final remaining = _searchTimeout - clock.elapsed;
        if (remaining <= Duration.zero) throw TimeoutException('cloud');
        final path = Uri(path: '/api/search/$current', queryParameters: {
          'query': query, 'limit': '$limit', 'preview_size': '200',
        });
        final account = await cloudAccount().timeout(remaining);
        if (account.userId != profile.id.toString()) {
          return _error('context_changed', '账号已切换，请重新检索。');
        }
        final response = await _cloudRequest(
          'GET', path.toString(), expectedAccount: account,
        ).timeout(_searchTimeout - clock.elapsed);
        final rows = response['data'];
        if (rows is! List) throw const FormatException('无效的搜索结果');
        for (final row in rows.whereType<Map>()) {
          if (hits.length == limit) break;
          final view = scope[row['object_id']];
          if (view == null || view.isSpace || row['workspace_id'] != current) continue;
          if (row['content'] case final String text) match(view, text);
          if (row['preview'] case final String preview) match(view, preview);
        }
      } on TimeoutException {
        warnings.add('云端检索超时');
      } on Exception {
        warnings.add('云端检索不可用');
      } on StateError {
        warnings.add('云端检索不可用');
      }
    }
    final check = await _validateWorkspace(current);
    if (check != null) return check;
    if ((await _currentProfile())?.id != profile.id) {
      return _error('context_changed', '账号已切换，请重新检索。');
    }
    return _ok({
      'query': query,
      'complete': warnings.isEmpty,
      if (warnings.isNotEmpty) 'warning': warnings.join('；'),
      'results': hits.values.toList(),
    });
  }

  Future<CallToolResult> _createWorkspace(Map<String, dynamic> args) async {
    final name = _stringArg(args, 'name')?.trim() ?? '';
    if (name.isEmpty) {
      return _error('invalid_params', '缺少 name。');
    }
    final profile = await _currentProfile();
    if (profile == null) {
      return _error('not_logged_in', '客户端未登录，请先在小马笔记中登录账号。');
    }
    final type = switch (args['workspace_type']) {
      'local' => WorkspaceTypePB.LocalW,
      'cloud' => WorkspaceTypePB.ServerW,
      null => profile.workspaceType,
      _ => null,
    };
    if (type == null) {
      return _error('invalid_params', 'workspace_type必须为local或cloud。');
    }
    final result = await UserBackendService(userId: profile.id)
        .createUserWorkspace(name, type);
    FlowyError? failure;
    final workspace = result.fold((workspace) => workspace, (error) {
      failure = error;
      return null;
    });
    if (workspace == null) {
      return _error('internal', '创建工作区失败：${failure?.msg ?? '未知错误'}');
    }
    return _ok({
      'workspace_id': workspace.workspaceId,
      'name': workspace.name,
      'type': workspace.workspaceType.name,
      'is_current': false,
    });
  }

  Future<CallToolResult> _openWorkspace(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    if (workspaceId.isEmpty) {
      return _error('invalid_params', '缺少 workspace_id。');
    }
    final profile = await _currentProfile();
    if (profile == null) {
      return _error('not_logged_in', '客户端未登录，请先在小马笔记中登录账号。');
    }
    final target = await _workspaceById(profile, workspaceId);
    if (target == null) {
      return _error('not_found', '工作区不存在或无权访问。');
    }
    final current = await _currentWorkspace();
    if (current?.id == workspaceId) {
      return _ok({
        'workspace_id': current!.id,
        'name': target.name,
        'type': target.workspaceType.name,
        'switched': false,
      });
    }

    final result = await UserBackendService(userId: profile.id)
        .openWorkspace(workspaceId, target.workspaceType);
    FlowyError? failure;
    final opened = result.fold((_) => true, (error) {
      failure = error;
      return false;
    });
    if (!opened) {
      return _error('internal', '切换工作区失败：${failure?.msg ?? '未知错误'}');
    }
    final after = await _currentWorkspace();
    if (after?.id != workspaceId) {
      return _error('write_unconfirmed', '切换未生效，请用 get_context 确认当前工作区。');
    }
    return _ok({
      'workspace_id': after!.id,
      'name': target.name,
      'type': target.workspaceType.name,
      'switched': true,
    });
  }

  Future<CallToolResult> _createSpace(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    final name = _stringArg(args, 'name')?.trim() ?? '';
    final visibility = _stringArg(args, 'visibility');
    if (workspaceId.isEmpty ||
        name.isEmpty ||
        !['private', 'shared'].contains(visibility)) {
      return _error(
        'invalid_params',
        '需要 workspace_id、name 和 visibility（private 或 shared）。',
      );
    }
    final accessError = await _requireWriteAccess(workspaceId);
    if (accessError != null) return accessError;
    final permission = visibility == 'private'
        ? SpacePermission.private
        : SpacePermission.publicToAll;
    // Use the sidebar's native space metadata and section, so privacy and
    // sidebar placement are persisted together by the Rust folder service.
    final result = await ViewBackendService.createView(
      layoutType: ViewLayoutPB.Document,
      parentViewId: workspaceId,
      name: name,
      openAfterCreate: false,
      section: visibility == 'private'
          ? ViewSectionPB.Private
          : ViewSectionPB.Public,
      extra: jsonEncode({
        ViewExtKeys.isSpaceKey: true,
        ViewExtKeys.spaceIconKey: '',
        ViewExtKeys.spaceIconColorKey: '',
        ViewExtKeys.spacePermissionKey: permission.index,
        ViewExtKeys.spaceCreatedAtKey: DateTime.now().millisecondsSinceEpoch,
      }),
    );
    FlowyError? failure;
    final space = result.fold((value) => value, (error) {
      failure = error;
      return null;
    });
    if (space == null) {
      return _error('write_failed', '创建空间失败：${failure?.msg ?? '未知错误'}');
    }
    final confirmed = await _view(workspaceId, space.id);
    if (confirmed == null ||
        !confirmed.isSpace ||
        confirmed.parentViewId != workspaceId ||
        confirmed.name != name ||
        confirmed.spacePermission != permission) {
      return _error(
        'write_unconfirmed',
        '空间创建尚未确认（space_id=${space.id}），请用 list_pages 查询实际结果，不要重复创建。',
      );
    }
    SpaceChangeNotifier.instance.notifySpaceCreated(confirmed);
    return _ok({
      ..._viewToJson(confirmed),
      'workspace_id': workspaceId,
      'space_id': confirmed.id,
      'name': confirmed.name,
    });
  }

  Future<CallToolResult> _createPage(
    Map<String, dynamic> args, {
    Document? initialDocument,
  }) async {
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    final parentId = _stringArg(args, 'parent_id')?.trim() ?? '';
    final title = _stringArg(args, 'title')?.trim() ?? '';
    if (workspaceId.isEmpty || parentId.isEmpty || title.isEmpty) {
      return _error('invalid_params', '缺少 workspace_id、parent_id 或 title。');
    }
    final accessError = await _requireWriteAccess(workspaceId);
    if (accessError != null) return accessError;

    final parent = await _view(workspaceId, parentId);
    if (parent == null) {
      return _error('not_found', '父页面不存在或无权访问。');
    }
    if (parent.workspaceId.isNotEmpty && parent.workspaceId != workspaceId) {
      return _error('workspace_mismatch', '父页面不属于指定工作区。');
    }
    if (!parent.isSpace && parent.layout != ViewLayoutPB.Document) {
      return _error('invalid_parent', '父级必须是空间或文档页面。');
    }

    List<int>? initialBytes;
    String? viewId;
    final markdown = _stringArg(args, 'markdown');
    if (initialDocument != null ||
        (markdown != null && markdown.trim().isNotEmpty)) {
      viewId = const Uuid().v4();
      final document = initialDocument ??
          customMarkdownToDocument(markdown!, tableWidth: 250.0);
      final data = DocumentDataPBFromTo.fromDocument(document);
      if (data == null) {
        return _error('internal', 'Markdown 转换失败。');
      }
      // 让初始文档的根块 ID 与新页面 ID 一致，避免根块 ID 是随机 nanoid
      _rebindDocumentRoot(data, viewId);
      initialBytes = data.writeToBuffer();
    }

    final result = await ViewBackendService.createView(
      layoutType: ViewLayoutPB.Document,
      parentViewId: parentId,
      name: title,
      openAfterCreate: false,
      initialDataBytes: initialBytes,
      viewId: viewId,
    );
    FlowyError? failure;
    final view = result.fold((view) => view, (error) {
      failure = error;
      return null;
    });
    if (view == null) {
      return _error('internal', '创建页面失败：${failure?.msg ?? '未知错误'}');
    }
    final confirmed = await _view(workspaceId, view.id);
    if (confirmed == null) {
      return _error('write_unconfirmed', '页面已提交创建但未能确认；请用 list_pages 查询。');
    }
    return _ok({
      'page': _viewToJson(confirmed),
      'content_included': initialBytes != null,
    });
  }

  Future<CallToolResult> _renamePage(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    final pageId = _stringArg(args, 'page_id')?.trim() ?? '';
    final title = _stringArg(args, 'title')?.trim() ?? '';
    if (workspaceId.isEmpty || pageId.isEmpty || title.isEmpty) {
      return _error('invalid_params', '缺少 workspace_id、page_id 或 title。');
    }
    final accessError = await _requireWriteAccess(workspaceId);
    if (accessError != null) return accessError;
    final view = await _view(workspaceId, pageId);
    if (view == null) {
      return _error('not_found', '页面不存在或无权访问。');
    }
    if (view.workspaceId.isNotEmpty && view.workspaceId != workspaceId) {
      return _error('workspace_mismatch', '页面不属于指定工作区。');
    }
    if (view.isLocked) {
      return _error('page_locked', '页面已锁定，无法修改。');
    }

    final result = await ViewBackendService.updateView(
      viewId: pageId,
      name: title,
    );
    FlowyError? failure;
    final renamed = result.fold((_) => true, (error) {
      failure = error;
      return false;
    });
    if (!renamed) {
      return _error('internal', '重命名失败：${failure?.msg ?? '未知错误'}');
    }
    // 该事件不返回更新后的视图，重新读取确认
    final confirmed = await _view(workspaceId, pageId);
    if (confirmed == null || confirmed.name != title) {
      return _error('write_unconfirmed', '重命名已提交但未能确认；请用 list_pages 查询。');
    }
    return _ok({'page': _viewToJson(confirmed)});
  }

  @visibleForTesting
  static bool movePagePositionMatches(
    ViewPB parent,
    String pageId,
    String? afterId,
  ) {
    String? previous;
    var found = false;
    for (final child in parent.childViews) {
      if (child.parentViewId != parent.id) continue;
      if (child.id == pageId) {
        if (found || previous != afterId) return false;
        found = true;
      }
      previous = child.id;
    }
    return found;
  }

  Future<CallToolResult> _movePage(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    final pageId = _stringArg(args, 'page_id')?.trim() ?? '';
    final newParentId = _stringArg(args, 'new_parent_id')?.trim() ?? '';
    if (workspaceId.isEmpty || pageId.isEmpty || newParentId.isEmpty) {
      return _error(
        'invalid_params',
        '缺少 workspace_id、page_id 或 new_parent_id。',
      );
    }
    final accessError = await _requireWriteAccess(workspaceId);
    if (accessError != null) return accessError;

    final page = await _view(workspaceId, pageId);
    final target = await _view(workspaceId, newParentId);
    if (page == null || target == null) {
      return _error('not_found', '页面或目标父级不存在、无权访问。');
    }
    for (final view in [page, target]) {
      if (view.workspaceId.isNotEmpty && view.workspaceId != workspaceId) {
        return _error('workspace_mismatch', '页面或目标父级不属于指定工作区。');
      }
    }
    if (page.isSpace) {
      return _error('unsupported', '空间不支持通过 MCP 移动。');
    }
    if (page.isLocked) {
      return _error('page_locked', '页面已锁定，无法移动。');
    }
    if (!target.isSpace && target.layout != ViewLayoutPB.Document) {
      return _error('invalid_parent', '目标父级必须是空间或文档页面。');
    }
    if (target.id == page.id) {
      return _error('invalid_params', '不能把页面移动到自身下面。');
    }
    final ancestors = await ViewBackendService.getViewAncestors(target.id);
    final ancestorsList = ancestors.fold((items) => items, (_) => null);
    if (ancestorsList == null || ancestorsList.items.isEmpty) {
      return _error('not_found', '无法确认目标父级的层级。');
    }
    if (ancestorsList.items.any((view) => view.id == pageId)) {
      return _error('invalid_params', '不能把页面移动到它自己的子页面下。');
    }

    final rawAfter = _stringArg(args, 'after_page_id');
    if (args.containsKey('after_page_id') && rawAfter == null) {
      return _error('invalid_params', 'after_page_id 必须为字符串。');
    }
    final afterId = rawAfter == '' ? null : rawAfter;
    if (afterId != null) {
      final sibling = await _view(workspaceId, afterId);
      if (sibling == null ||
          sibling.parentViewId != newParentId ||
          sibling.id == pageId) {
        return _error('invalid_params', 'after_page_id 必须是目标父级下的其他页面。');
      }
    }
    if (page.parentViewId == newParentId &&
        movePagePositionMatches(target, pageId, afterId)) {
      return _ok({'page': _viewToJson(page), 'new_parent_id': newParentId});
    }
    final result = await ViewBackendService.moveViewV2(
      viewId: pageId,
      newParentId: newParentId,
      prevViewId: afterId,
    );
    FlowyError? failure;
    final moved = result.fold((_) => true, (error) {
      failure = error;
      return false;
    });
    if (!moved) {
      return _error('internal', '移动失败：${failure?.msg ?? '未知错误'}');
    }
    final after = await _view(workspaceId, pageId);
    final parent = await _view(workspaceId, newParentId);
    if (after == null ||
        after.parentViewId != newParentId ||
        parent == null ||
        !movePagePositionMatches(parent, pageId, afterId)) {
      return _error('write_unconfirmed', '移动已提交但未能确认位置；请用 list_pages 查询。');
    }
    return _ok({'page': _viewToJson(after), 'new_parent_id': newParentId});
  }

  Future<CallToolResult> _deletePage(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    final pageId = _stringArg(args, 'page_id')?.trim() ?? '';
    if (workspaceId.isEmpty || pageId.isEmpty) {
      return _error('invalid_params', '缺少 workspace_id 或 page_id。');
    }
    final accessError = await _requireWriteAccess(workspaceId);
    if (accessError != null) return accessError;
    final view = await _view(workspaceId, pageId);
    if (view == null) {
      return _error('not_found', '页面不存在或无权访问。');
    }
    if (view.workspaceId.isNotEmpty && view.workspaceId != workspaceId) {
      return _error('workspace_mismatch', '页面不属于指定工作区。');
    }
    if (view.isSpace) {
      return _error('unsupported', '空间不支持通过 MCP 删除。');
    }
    if (view.isLocked) {
      return _error('page_locked', '页面已锁定，无法删除。');
    }

    await ViewBackendService.deleteView(viewId: pageId);
    final trashed = await _findTrashItem(pageId);
    if (trashed == null) {
      return _error('write_unconfirmed', '删除已提交但未能确认；请用 list_pages 查询。');
    }
    return _ok({
      'page_id': pageId,
      'title': view.name,
      'trashed': true,
    });
  }

  Future<CallToolResult> _listTrash(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    if (workspaceId.isEmpty) {
      return _error('invalid_params', '缺少 workspace_id。');
    }
    final contextError = await _validateWorkspace(workspaceId);
    if (contextError != null) return contextError;

    final result = await TrashService().readTrash();
    final items = result.fold((trash) => trash.items, (error) {
      Log.error('[MCP] list_trash failed: $error');
      return null;
    });
    if (items == null) {
      return _error('internal', '读取回收站失败。');
    }

    final list = items
        .map(
          (item) => {
            'page_id': item.id,
            'name': item.name,
            'deleted_at': item.modifiedTime.toDateTime().toIso8601String(),
          },
        )
        .toList();
    return _ok({'items': list, 'total': list.length});
  }

  Future<CallToolResult> _duplicatePage(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    final pageId = _stringArg(args, 'page_id')?.trim() ?? '';
    if (workspaceId.isEmpty || pageId.isEmpty) {
      return _error('invalid_params', '缺少 workspace_id 或 page_id。');
    }
    final accessError = await _requireWriteAccess(workspaceId);
    if (accessError != null) return accessError;

    final view = await _view(workspaceId, pageId);
    if (view == null) {
      return _error('not_found', '页面不存在或无权访问。');
    }
    if (view.workspaceId.isNotEmpty && view.workspaceId != workspaceId) {
      return _error('workspace_mismatch', '页面不属于指定工作区。');
    }

    final parentId = _stringArg(args, 'parent_page_id')?.trim() ?? '';
    if (parentId.isNotEmpty &&
        parentId != workspaceId &&
        await _view(workspaceId, parentId) == null) {
      return _error('not_found', '目标父页面不存在或无权访问。');
    }
    final includeChildren = args['include_children'] != false;
    final result = await ViewBackendService.duplicate(
      view: view,
      openAfterDuplicate: false,
      includeChildren: includeChildren,
      parentViewId: parentId.isEmpty ? null : parentId,
      suffix: ' (副本)',
      syncAfterDuplicate: true,
    );
    final copy = result.fold((value) => value, (error) {
      Log.error('[MCP] duplicate_page failed: $error');
      return null;
    });
    if (copy == null) {
      return _error('internal', '复制页面失败。');
    }
    return _ok({
      'source_page_id': pageId,
      'page_id': copy.id,
      'title': copy.name,
      'parent_id': copy.parentViewId,
      'include_children': includeChildren,
    });
  }

  Future<CallToolResult> _restorePage(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    final pageId = _stringArg(args, 'page_id')?.trim() ?? '';
    if (workspaceId.isEmpty || pageId.isEmpty) {
      return _error('invalid_params', '缺少 workspace_id 或 page_id。');
    }
    final accessError = await _requireWriteAccess(workspaceId);
    if (accessError != null) return accessError;

    final trashed = await _findTrashItem(pageId);
    if (trashed == null) {
      return _error('not_found', '该页面不在回收站中。');
    }
    final result = await TrashService.putback(pageId);
    FlowyError? failure;
    final restored = result.fold((_) => true, (error) {
      failure = error;
      return false;
    });
    if (!restored) {
      return _error('internal', '恢复失败：${failure?.msg ?? '未知错误'}');
    }
    final stillTrashed = await _findTrashItem(pageId);
    if (stillTrashed != null) {
      return _error('write_unconfirmed', '恢复已提交但未能确认；请再次查询回收站。');
    }
    return _ok({'page_id': pageId, 'title': trashed.name, 'restored': true});
  }

  Future<CallToolResult> _appendContent(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    final pageId = _stringArg(args, 'page_id')?.trim() ?? '';
    final markdown = _stringArg(args, 'markdown') ?? '';
    if (workspaceId.isEmpty || pageId.isEmpty || markdown.trim().isEmpty) {
      return _error('invalid_params', '缺少 workspace_id、page_id 或 markdown。');
    }
    final pageError = await _requireWritableDocument(workspaceId, pageId);
    if (pageError != null) return pageError;

    final state = await _loadEditorState(pageId, workspaceId);
    if (state == null) {
      return _error('document_unavailable', '无法读取页面正文，文档可能尚未同步到本机。');
    }
    final content = customMarkdownToDocument(markdown, tableWidth: 250.0);
    final contentNodes = content.root.children.toList();
    if (contentNodes.isEmpty) {
      await _closeEditorState(pageId, state);
      return _error('invalid_params', 'Markdown 未解析出任何内容。');
    }

    final root = state.document.root;
    final last = root.children.isEmpty ? null : root.children.last;
    final lastIsEmpty =
        last != null && last.children.isEmpty && (last.delta?.isEmpty ?? true);
    final nodes = <Node>[
      if (last != null && !lastIsEmpty) paragraphNode(),
      ...contentNodes,
      paragraphNode(),
    ];
    final leadingSeparator = last != null && !lastIsEmpty ? 1 : 0;
    final path = last == null ? const [0] : last.path.next;
    final transaction = state.transaction..insertNodes(path, nodes);
    // insertNodes 会深拷贝节点并生成新 ID，必须从操作中取实际写入的块 ID
    final insertedNodes = transaction.operations
        .whereType<InsertOperation>()
        .expand((operation) => operation.nodes)
        .skip(leadingSeparator)
        .take(contentNodes.length)
        .map((node) => node.id)
        .toList();

    try {
      final error = await persistDocument(
        pageId: pageId,
        workspaceId: workspaceId,
        state: state,
        transaction: transaction,
        verify: (document) =>
            insertedNodes.every((id) => document.blocks.containsKey(id)),
      );
      if (error != null) return error;
    } finally {
      await _closeEditorState(pageId, state);
    }
    return _ok({
      'page_id': pageId,
      'appended_block_ids': insertedNodes,
      'appended_count': insertedNodes.length,
    });
  }

  Future<CallToolResult> _insertBlock(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    final pageId = _stringArg(args, 'page_id')?.trim() ?? '';
    final blockType = _stringArg(args, 'block_type')?.trim() ?? '';
    if (workspaceId.isEmpty || pageId.isEmpty || blockType.isEmpty) {
      return _error('invalid_params', '缺少 workspace_id、page_id 或 block_type。');
    }
    final pageError = await _requireWritableDocument(workspaceId, pageId);
    if (pageError != null) return pageError;
    final state = await _loadEditorState(pageId, workspaceId);
    if (state == null) {
      return _error('document_unavailable', '无法读取页面正文，文档可能尚未同步到本机。');
    }

    String? createdViewId;
    String? nodeId;
    var writeStarted = false;
    try {
      // 先验证所有定位参数，再创建子页面或数据库，失败时不留下新资源。
      final parentBlockId = _stringArg(args, 'parent_block_id')?.trim() ?? '';
      final afterBlockId = _stringArg(args, 'after_block_id')?.trim() ?? '';
      final parent = parentBlockId.isEmpty || parentBlockId == pageId
          ? state.document.root
          : _findNode(state.document, parentBlockId);
      if (parent == null) return _error('not_found', '父块不存在。');
      Node? after;
      if (afterBlockId.isNotEmpty) {
        after = _findNode(state.document, afterBlockId);
        if (after == null) {
          return _error('not_found', 'after_block_id 指向的块不存在。');
        }
        if (after.parent?.id != parent.id) {
          return _error('invalid_params', 'after_block_id 不是父块的直接子块。');
        }
      }
      if (blockType == 'date') {
        return await _appendDateMention(
          pageId: pageId,
          workspaceId: workspaceId,
          state: state,
          parent: parent,
          after: after,
          args: args,
        );
      }

      final isSubPage = blockType == 'sub_page';
      final isDatabase =
          const {'grid', 'board', 'calendar'}.contains(blockType);
      final text = _stringArg(args, 'text') ?? '';
      String? databaseId;
      if (isSubPage || isDatabase) {
        if (isSubPage && text.trim().isEmpty) {
          return _error('invalid_params', 'sub_page 需要通过 text 提供子页面标题。');
        }
        final layout = switch (blockType) {
          'grid' => ViewLayoutPB.Grid,
          'board' => ViewLayoutPB.Board,
          'calendar' => ViewLayoutPB.Calendar,
          _ => ViewLayoutPB.Document,
        };
        final databaseRef = _stringArg(args, 'database_id')?.trim() ?? '';
        if (isDatabase && databaseRef.isNotEmpty) {
          databaseId = await _resolveDatabaseId(workspaceId, databaseRef);
          if (databaseId == null) {
            return _error('not_found', '关联数据库不存在或无权访问。');
          }
        }
        final view = await ViewBackendService.createView(
          parentViewId: pageId,
          name: text.trim().isNotEmpty ? text.trim() : blockType,
          layoutType: layout,
          openAfterCreate: false,
          ext: {if (databaseId != null) 'database_id': databaseId},
        ).getOrThrow();
        createdViewId = view.id;
        args = {
          ...args,
          if (isSubPage) 'page_id_ref': view.id,
          if (isDatabase) 'view_id_ref': view.id,
          if (isDatabase) 'parent_view_id': pageId,
        };
      }
      final node = createBlockNode(blockType, args);
      if (node == null) {
        final urlRequired = const {'image', 'video', 'file', 'link_preview'}
            .contains(blockType);
        final error = _error(
          'invalid_params',
          urlRequired
              ? 'block_type=$blockType 需要 url。'
              : switch (blockType) {
                  'gallery' => 'block_type=gallery 需要 image_urls。',
                  'table' => 'block_type=table 需要 rows。',
                  'ai_writer' => 'AI 写作块只在编辑器会话内有效，无法通过 MCP 持久化插入。',
                  _ => '不支持的 block_type：$blockType。',
                },
        );
        return createdViewId == null
            ? error
            : await _rollbackCreatedView(createdViewId, error);
      }

      final path = after != null
          ? after.path.next
          : parent.path.child(parent.children.length);
      final transaction = state.transaction..insertNode(path, node);
      nodeId = transaction.operations
          .whereType<InsertOperation>()
          .first
          .nodes
          .first
          .id;
      final insertedId = nodeId;
      writeStarted = true;
      final error = await persistDocument(
        pageId: pageId,
        workspaceId: workspaceId,
        state: state,
        transaction: transaction,
        verify: (document) => document.blocks.containsKey(insertedId),
      );
      if (error != null) {
        return createdViewId == null
            ? error
            : await _rollbackCreatedView(
                createdViewId,
                error,
                canRollback: false,
                pageId: pageId,
                blockId: nodeId,
              );
      }
      return _ok({
        'block_id': nodeId,
        'parent_id': parent.id,
        'type': node.type,
        'text': text,
        if (isSubPage) 'sub_page_id': createdViewId,
        if (isDatabase) 'database_view_id': createdViewId,
        if (databaseId != null) 'database_id': databaseId,
      });
    } catch (e) {
      if (createdViewId == null) rethrow;
      final failure = await _rollbackCreatedView(
        createdViewId,
        _error('write_failed', '插入失败：$e'),
        canRollback: !writeStarted || e is FlowyError,
        pageId: pageId,
        blockId: writeStarted ? nodeId : null,
      );
      return failure;
    } finally {
      await _closeEditorState(pageId, state);
    }
  }

  /// 仅撤回本次创建的视图；写入结果不明时保留资源并返回恢复所需的 ID。
  Future<CallToolResult> _rollbackCreatedView(
    String viewId,
    CallToolResult failure, {
    bool canRollback = true,
    String? pageId,
    String? blockId,
  }) async {
    if (canRollback) {
      try {
        // 已提交过写入时，先确认资源未被文档引用，避免误删成功写入的资源。
        if (blockId != null) {
          final document = await _documentService
              .getDocument(
                documentId: pageId!,
              )
              .getOrThrow();
          canRollback = !document.blocks.containsKey(blockId);
        }
        if (canRollback) {
          await ViewBackendService.deleteView(viewId: viewId).getOrThrow();
          if (await _findTrashItem(viewId) != null) return failure;
        }
      } catch (e) {
        Log.error('[MCP] rollback created view $viewId failed: $e');
      }
    }
    return _error(
      'insert_unconfirmed',
      '插入或资源清理尚未确认；已保留新建资源，请查询确认后再操作，不要直接重试。',
      details: {
        'created_view_id': viewId,
        if (blockId != null) 'block_id': blockId,
        'original_error': failure.content
            .whereType<TextContent>()
            .map((c) => c.text)
            .join('\n'),
      },
    );
  }

  Future<CallToolResult> _appendDateMention({
    required String pageId,
    required String workspaceId,
    required EditorState state,
    required Node parent,
    required Node? after,
    required Map<String, dynamic> args,
  }) async {
    final reminderValue = _stringArg(args, 'reminder')?.trim() ?? '';
    ReminderOption? reminderOption;
    if (reminderValue.isNotEmpty) {
      reminderOption = parseReminderOption(reminderValue);
      if (reminderOption == null || reminderOption == ReminderOption.none) {
        return _error('invalid_params', '不支持的 reminder：$reminderValue。');
      }
    }
    final rawDate = _stringArg(args, 'date')?.trim() ?? '';
    final date = rawDate.isEmpty ? DateTime.now() : DateTime.tryParse(rawDate);
    if (date == null) {
      return _error('invalid_params', 'date 不是合法的 ISO 8601 时间。');
    }

    const service = ReminderService();
    if (reminderOption != null && await service.fetchRemindersWhenReady() == null) {
      return _error('not_ready', '提醒服务尚未就绪，未插入日期。');
    }
    final reminderId = reminderOption == null ? null : nanoid();
    final node = _mentionDateNode({
      ...args,
      'date': date.toIso8601String(),
      if (reminderId != null) 'reminder_id': reminderId,
      if (reminderOption != null) 'reminder_option': reminderOption.name,
    });
    final path = after?.path.next ?? parent.path.child(parent.children.length);
    final transaction = state.transaction..insertNode(path, node);
    final host = transaction.operations.whereType<InsertOperation>().single.nodes.single;
    final hostId = host.id;
    final error = await persistDocument(
      pageId: pageId,
      workspaceId: workspaceId,
      state: state,
      transaction: transaction,
      verify: (data) => _verifiedBlock(data, host, host.delta!),
    );
    if (error != null) return error;
    if (reminderOption != null && reminderId != null) {
      final minutes = _intArg(
        args,
        'reminder_minutes',
        ReminderOption.customMinutes,
        1,
        60 * 24 * 30,
      );
      final scheduledAt = reminderOption == ReminderOption.custom
          ? date.subtract(Duration(minutes: minutes))
          : reminderOption.getNotificationDateTime(date);
      final reminder = ReminderPB(
        id: reminderId,
        objectId: pageId,
        title: '日期提醒',
        message: date.toIso8601String(),
        scheduledAt: Int64(scheduledAt.millisecondsSinceEpoch ~/ 1000),
        isAck: scheduledAt.isBefore(DateTime.now()),
        meta: {
          ReminderMetaKeys.createdAt: DateTime.now().millisecondsSinceEpoch.toString(),
          ReminderMetaKeys.includeTime: (args['include_time'] == true).toString(),
          ReminderMetaKeys.blockId: hostId,
          ReminderMetaKeys.notificationType: 'reminder',
        },
      );
      if (await _validateWorkspace(workspaceId) != null ||
          (await service.addReminder(reminder: reminder)).isFailure) {
        return _error('reminder_unconfirmed', '日期已插入，提醒未确认，请查询提醒列表，不要重复插入。',
            details: {'block_id': hostId, 'reminder_id': reminderId});
      }
      if (getIt.isRegistered<ReminderBloc>()) {
        getIt<ReminderBloc>().add(const ReminderEvent.refresh());
      }
    }
    return _ok({
      'block_id': hostId,
      'parent_id': parent.id,
      'type': 'date',
      'text': deltaText(host.delta!),
      if (reminderId != null) 'reminder_id': reminderId,
      if (reminderOption != null) 'reminder_option': reminderOption.name,
    });
  }

  @visibleForTesting
  static ReminderOption? parseReminderOption(String value) {
    return switch (value) {
      'at_time_of_event' => ReminderOption.atTimeOfEvent,
      'five_mins_before' => ReminderOption.fiveMinsBefore,
      'ten_mins_before' => ReminderOption.tenMinsBefore,
      'fifteen_mins_before' => ReminderOption.fifteenMinsBefore,
      'thirty_mins_before' => ReminderOption.thirtyMinsBefore,
      'one_hour_before' => ReminderOption.oneHourBefore,
      'two_hours_before' => ReminderOption.twoHoursBefore,
      'on_day_of_event' => ReminderOption.onDayOfEvent,
      'one_day_before' => ReminderOption.oneDayBefore,
      'two_days_before' => ReminderOption.twoDaysBefore,
      'one_week_before' => ReminderOption.oneWeekBefore,
      'custom' => ReminderOption.custom,
      _ => null,
    };
  }

  Future<CallToolResult> _updateBlock(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    final pageId = _stringArg(args, 'page_id')?.trim() ?? '';
    final blockId = _stringArg(args, 'block_id')?.trim() ?? '';
    final textArg = args['text'];
    final hasText = textArg is String;
    final text = hasText ? textArg : '';
    final hasChecked = args['checked'] is bool;
    final hasCollapsed = args['collapsed'] is bool;
    final hasLanguage = args['language'] is String;
    final hasIcon = args['icon'] is String;
    final hasHeaderRow = args['header_row'] is bool;
    final hasHeaderColumn = args['header_column'] is bool;
    if (!hasText &&
        !hasChecked &&
        !hasCollapsed &&
        !hasLanguage &&
        !hasIcon &&
        !hasHeaderRow &&
        !hasHeaderColumn) {
      return _error(
        'invalid_params',
        '至少需要提供一个要更新的字段：text、checked、collapsed、'
            'language、icon、header_row、header_column。',
      );
    }
    if (workspaceId.isEmpty || pageId.isEmpty || blockId.isEmpty) {
      return _error('invalid_params', '缺少 workspace_id、page_id 或 block_id。');
    }
    final pageError = await _requireWritableDocument(workspaceId, pageId);
    if (pageError != null) return pageError;

    final state = await _loadEditorState(pageId, workspaceId);
    if (state == null) {
      return _error('document_unavailable', '无法读取页面正文，文档可能尚未同步到本机。');
    }
    final node = _findNode(state.document, blockId);
    if (node == null) {
      await _closeEditorState(pageId, state);
      return _error('not_found', '块不存在。');
    }
    if (node.id == state.document.root.id) {
      await _closeEditorState(pageId, state);
      return _error('invalid_params', '不能通过 update_block 修改页面根块。');
    }
    if (forAskAi &&
        hasText &&
        node.delta?.any((op) => op.attributes?.isNotEmpty == true) == true) {
      await _closeEditorState(pageId, state);
      return _error(
        'rich_text',
        '该块含格式或引用，请用 document_text.get_block 读取后局部 edit_text，不能整块覆盖。',
      );
    }
    final built = buildUpdateAttributes(node, args);
    if (built.error != null) {
      await _closeEditorState(pageId, state);
      return _error('invalid_params', built.error!);
    }
    final attributes = built.attributes;
    if (attributes.isEmpty) {
      await _closeEditorState(pageId, state);
      return _error('unsupported_block', '该块不是可编辑的文本块。');
    }
    final transaction = state.transaction..updateNode(node, attributes);
    // 整段文本被替换时，原来的日期 mention 也会消失，需要同步清理提醒
    final reminderIds = attributes.containsKey(blockComponentDelta)
        ? _reminderIdsIn(node)
        : const <String>{};

    try {
      final error = await persistDocument(
        pageId: pageId,
        workspaceId: workspaceId,
        state: state,
        transaction: transaction,
        verify: (document) {
          final parsed = document.toDocument();
          final updated = parsed == null ? null : _findNode(parsed, blockId);
          if (updated == null) return false;
          if (attributes.containsKey(blockComponentDelta) &&
              (updated.delta?.toPlainText() ?? '') != text) {
            return false;
          }
          if (hasChecked &&
              updated.attributes[TodoListBlockKeys.checked] !=
                  args['checked']) {
            return false;
          }
          if (hasCollapsed &&
              updated.attributes[ToggleListBlockKeys.collapsed] !=
                  args['collapsed']) {
            return false;
          }
          if (hasLanguage &&
              updated.attributes[CodeBlockKeys.language] != args['language']) {
            return false;
          }
          if (hasIcon &&
              updated.attributes[CalloutBlockKeys.icon] !=
                  (args['icon'] as String)) {
            return false;
          }
          if (hasHeaderRow &&
              updated.attributes[SimpleTableBlockKeys.enableHeaderRow] !=
                  args['header_row']) {
            return false;
          }
          if (hasHeaderColumn &&
              updated.attributes[SimpleTableBlockKeys.enableHeaderColumn] !=
                  args['header_column']) {
            return false;
          }
          return true;
        },
      );
      if (error != null) return error;
    } finally {
      await _closeEditorState(pageId, state);
    }
    _removeReminders(reminderIds);
    return _ok({
      'block_id': blockId,
      if (attributes.containsKey(blockComponentDelta)) 'text': text,
      if (hasChecked) 'checked': args['checked'],
      if (hasCollapsed) 'collapsed': args['collapsed'],
      if (hasLanguage) 'language': args['language'],
      if (hasIcon) 'icon': args['icon'],
      if (hasHeaderRow) 'header_row': args['header_row'],
      if (hasHeaderColumn) 'header_column': args['header_column'],
    });
  }

  Future<CallToolResult> _deleteBlock(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    final pageId = _stringArg(args, 'page_id')?.trim() ?? '';
    final blockId = _stringArg(args, 'block_id')?.trim() ?? '';
    if (workspaceId.isEmpty || pageId.isEmpty || blockId.isEmpty) {
      return _error('invalid_params', '缺少 workspace_id、page_id 或 block_id。');
    }
    final pageError = await _requireWritableDocument(workspaceId, pageId);
    if (pageError != null) return pageError;

    final state = await _loadEditorState(pageId, workspaceId);
    if (state == null) {
      return _error('document_unavailable', '无法读取页面正文，文档可能尚未同步到本机。');
    }
    final node = _findNode(state.document, blockId);
    if (node == null) {
      await _closeEditorState(pageId, state);
      return _error('not_found', '块不存在。');
    }
    final parent = node.parent;
    if (node.id == state.document.root.id || parent == null) {
      await _closeEditorState(pageId, state);
      return _error('invalid_params', '不能删除页面根块。');
    }

    final deletedIds = _subtreeIds(node);
    final reminderIds = _reminderIdsIn(node);
    final transaction = state.transaction;
    if (parent.children.length == 1) {
      transaction.insertNode(node.path.next, paragraphNode());
    }
    transaction.deleteNode(node);

    try {
      final error = await persistDocument(
        pageId: pageId,
        workspaceId: workspaceId,
        state: state,
        transaction: transaction,
        verify: (document) =>
            deletedIds.every((id) => !document.blocks.containsKey(id)),
      );
      if (error != null) return error;
    } finally {
      await _closeEditorState(pageId, state);
    }
    _removeReminders(reminderIds);
    return _ok({
      'page_id': pageId,
      'deleted_block_ids': deletedIds,
      'deleted_count': deletedIds.length,
    });
  }

  Future<CallToolResult> _moveBlock(Map<String, dynamic> args) async {
    final workspaceId = _stringArg(args, 'workspace_id')?.trim() ?? '';
    final pageId = _stringArg(args, 'page_id')?.trim() ?? '';
    final blockId = _stringArg(args, 'block_id')?.trim() ?? '';
    if (workspaceId.isEmpty || pageId.isEmpty || blockId.isEmpty) {
      return _error('invalid_params', '缺少 workspace_id、page_id 或 block_id。');
    }
    final pageError = await _requireWritableDocument(workspaceId, pageId);
    if (pageError != null) return pageError;

    final state = await _loadEditorState(pageId, workspaceId);
    if (state == null) {
      return _error('document_unavailable', '无法读取页面正文，文档可能尚未同步到本机。');
    }
    final node = _findNode(state.document, blockId);
    final currentParent = node?.parent;
    if (node == null || currentParent == null) {
      await _closeEditorState(pageId, state);
      return _error('not_found', '块不存在。');
    }
    if (node.id == state.document.root.id) {
      await _closeEditorState(pageId, state);
      return _error('invalid_params', '不能移动页面根块。');
    }

    final afterKey = _stringArg(args, 'after_block_id')?.trim() ?? '';
    final parentKey = _stringArg(args, 'parent_block_id')?.trim() ?? '';
    Node? after;
    Node? targetParent;
    if (afterKey.isNotEmpty) {
      after = _findNode(state.document, afterKey);
      if (after == null) {
        await _closeEditorState(pageId, state);
        return _error('not_found', 'after_block_id 指向的块不存在。');
      }
      if (after.id == node.id) {
        await _closeEditorState(pageId, state);
        return _error('invalid_params', '不能把块移动到自身之后。');
      }
      targetParent = after.parent;
    } else if (parentKey.isNotEmpty) {
      targetParent = _findNode(state.document, parentKey);
    } else {
      targetParent = currentParent;
    }
    if (targetParent == null) {
      await _closeEditorState(pageId, state);
      return _error('not_found', '目标父块不存在。');
    }

    // 目标父块不能是自身或自身的子孙
    for (Node? cursor = targetParent; cursor != null; cursor = cursor.parent) {
      if (cursor.id == node.id) {
        await _closeEditorState(pageId, state);
        return _error('invalid_params', '不能把块移动到自身或其子块下。');
      }
    }

    final targetParentId = targetParent.id;
    final oldIndex = currentParent.children.indexOf(node);
    var targetIndex = after != null
        ? targetParent.children.indexOf(after) + 1
        : targetParent.children.length;
    // 同一父块内向后移动时，删掉自身后索引要回退一位
    if (targetParentId == currentParent.id && targetIndex > oldIndex) {
      targetIndex -= 1;
    }
    if (targetParentId == currentParent.id && targetIndex == oldIndex) {
      await _closeEditorState(pageId, state);
      return _ok({
        'page_id': pageId,
        'block_id': blockId,
        'parent_block_id': targetParentId,
        'moved': false,
      });
    }

    final destination = <int>[...targetParent.path, targetIndex];
    final transaction = state.transaction..deleteNode(node);
    if (targetParentId != currentParent.id &&
        currentParent.children.length == 1 &&
        currentParent.id != state.document.root.id) {
      // 移走唯一子块后父块会变空，补一个空段落避免块校验失败
      transaction.insertNode([...currentParent.path, 0], paragraphNode());
    }
    transaction.insertNode(destination, node, deepCopy: false);

    try {
      final error = await persistDocument(
        pageId: pageId,
        workspaceId: workspaceId,
        state: state,
        transaction: transaction,
        verify: (document) {
          final parsed = document.toDocument();
          final moved = parsed == null ? null : _findNode(parsed, blockId);
          return moved?.parent?.id == targetParentId;
        },
      );
      if (error != null) return error;
    } finally {
      await _closeEditorState(pageId, state);
    }

    return _ok({
      'page_id': pageId,
      'block_id': blockId,
      'parent_block_id': targetParentId,
      'index': targetIndex,
      'moved': true,
    });
  }

  Future<CallToolResult?> _requireWriteAccess(String workspaceId) async {
    final contextError = await _validateWorkspace(workspaceId);
    if (contextError != null) return contextError;
    final profile = await _currentProfile();
    if (profile == null) {
      return _error('not_logged_in', '客户端未登录，请先在小马笔记中登录账号。');
    }
    // 本地工作区由本机账号直接管理，不存在只读成员
    if (profile.workspaceType == WorkspaceTypePB.LocalW) return null;
    final role = await WorkspacePermissionService.getCurrentUserRole(
      workspaceId: workspaceId,
      userId: profile.id.toInt(),
    );
    if (role == null) {
      // 无法确认角色时拒绝写入，不能沿用界面层的默认放行
      return _error('permission_denied', '无法确认当前账号在该工作区的角色，已拒绝写入。');
    }
    if (role == AFRolePB.Guest) {
      return _error('permission_denied', '只读成员无法通过 MCP 修改内容。');
    }
    return null;
  }

  Future<CallToolResult?> _requireWritableDocument(
    String workspaceId,
    String pageId,
  ) async {
    final accessError = await _requireWriteAccess(workspaceId);
    if (accessError != null) return accessError;
    final view = await _view(workspaceId, pageId);
    if (view == null) {
      return _error('not_found', '页面不存在或无权访问。');
    }
    if (view.workspaceId.isNotEmpty && view.workspaceId != workspaceId) {
      return _error('workspace_mismatch', '页面不属于指定工作区。');
    }
    if (view.isSpace || view.layout != ViewLayoutPB.Document) {
      return _error('unsupported_layout', '仅文档页面支持内容修改。');
    }
    if (view.isLocked) {
      return _error('page_locked', '页面已锁定，无法修改。');
    }
    return null;
  }

  Future<UserWorkspacePB?> _workspaceById(
    UserProfilePB profile,
    String workspaceId,
  ) async {
    final result = await UserBackendService(userId: profile.id).getWorkspaces();
    final workspaces = result.fold((items) => items, (_) => null);
    if (workspaces == null) return null;
    for (final workspace in workspaces) {
      if (workspace.workspaceId == workspaceId) return workspace;
    }
    return null;
  }

  Future<TrashPB?> _findTrashItem(String viewId) async {
    final result = await TrashService().readTrash();
    final items = result.fold((trash) => trash.items, (_) => null);
    if (items == null) return null;
    for (final item in items) {
      if (item.id == viewId) return item;
    }
    return null;
  }

  Future<EditorState?> _loadEditorState(
    String pageId,
    String workspaceId,
  ) async {
    // ApplyAction 要求文档处于打开状态，写入期间保持打开，
    // 调用方在所有退出路径通过 _closeEditorState 按需关闭。
    final service = _documentService;
    final opened = await service.openDocument(
      documentId: pageId,
      workspaceId: workspaceId,
    );
    final data = opened.fold((document) => document, (error) {
      Log.error('[MCP] open document $pageId failed: $error');
      return null;
    });
    final document = data?.toDocument();
    if (document == null) {
      await _closeEditorState(pageId, null);
      return null;
    }
    return EditorState(document: document);
  }

  Future<void> _closeEditorState(String pageId, EditorState? state) async {
    state?.dispose();
    if (DocumentBloc.findOpen(pageId) != null) return;
    try {
      await _documentService.closeDocument(viewId: pageId).getOrThrow();
    } catch (e) {
      Log.warn('[MCP] close document $pageId failed: $e');
    }
  }

  /// 先提交到业务层，再更新本地状态，最后重新读取确认保存结果。
  @visibleForTesting
  Future<CallToolResult?> persistDocument({
    required String pageId,
    required String workspaceId,
    required EditorState state,
    required Transaction transaction,
    required bool Function(DocumentDataPB document) verify,
    bool batch = false,
  }) async {
    if (!_executionIsActive()) {
      return _error('permission_denied', '调用已过期或授权已撤销，未提交修改。');
    }
    final adapter = TransactionAdapter(
      documentId: pageId,
      documentService: _documentService,
    );
    try {
      if (batch) {
        // The editor normally sends each text delta separately. Submit all
        // text and block actions under a single native document write lock.
        final actions = adapter.transactionToBlockActions(transaction, state);
        await _documentService.applyAction(
          documentId: pageId,
          actions: [
            for (final action in actions) ...[
              if (action.textDeltaPayloadPB case final text?)
                BlockActionPB(
                  action: action.textDeltaType == TextDeltaType.create
                      ? BlockActionTypePB.InsertText
                      : BlockActionTypePB.ApplyTextDelta,
                  payload: BlockActionPayloadPB(
                    textId: text.textId,
                    delta: text.delta,
                  ),
                ),
              action.blockActionPB,
            ],
          ],
        ).getOrThrow().timeout(_writeTimeout);
      } else {
        await adapter.apply(transaction, state).timeout(_writeTimeout);
      }
    } on TimeoutException {
      return _error(
        'write_timeout',
        '写入超时，无法确认是否已保存；请用 get_page 或 list_blocks 查询确认，不要重复写入。',
      );
    } on FlowyError catch (error) {
      if (!batch) rethrow;
      return _error('write_unconfirmed', '批量提交未确认：${error.msg}。请回读结果，不要重复写入。');
    }
    try {
      await state.apply(transaction);
    } catch (e, st) {
      Log.error('[MCP] apply local transaction for $pageId failed: $e\n$st');
      return _error(
        'write_unconfirmed',
        '写入已提交但本地状态更新失败；请用 get_page 或 list_blocks 查询确认。',
      );
    }
    DocumentDataPB? fresh;
    try {
      fresh = await _readDocument(pageId, workspaceId);
    } catch (e) {
      Log.warn('[MCP] verify document $pageId failed: $e');
    }
    if (fresh == null || !verify(fresh)) {
      return _error(
        'write_unconfirmed',
        '写入已提交但未能确认保存结果；请用 get_page 或 list_blocks 查询确认。',
      );
    }
    return null;
  }

  Node? _findNode(Document document, String id) {
    Node? found;
    void walk(Node node) {
      if (found != null) return;
      if (node.id == id) {
        found = node;
        return;
      }
      for (final child in node.children) {
        walk(child);
      }
    }

    walk(document.root);
    return found;
  }

  List<String> _subtreeIds(Node node) {
    final ids = <String>[];
    void walk(Node node) {
      ids.add(node.id);
      for (final child in node.children) {
        walk(child);
      }
    }

    walk(node);
    return ids;
  }

  /// 收集块及其子块里所有日期 mention 关联的提醒 ID。
  Set<String> _reminderIdsIn(Node node) {
    final ids = <String>{};
    void walk(Node node) {
      final delta = node.delta;
      if (delta != null) {
        for (final operation in delta.toJson()) {
          if (operation is! Map) continue;
          final attributes = operation['attributes'];
          final mention =
              attributes is Map ? attributes[MentionBlockKeys.mention] : null;
          if (mention is! Map ||
              mention[MentionBlockKeys.type] != MentionType.date.name) {
            continue;
          }
          final reminderId = mention[MentionBlockKeys.reminderId];
          if (reminderId is String && reminderId.isNotEmpty) {
            ids.add(reminderId);
          }
        }
      }
      for (final child in node.children) {
        walk(child);
      }
    }

    walk(node);
    return ids;
  }

  void _removeReminders(Set<String> reminderIds) {
    for (final reminderId in reminderIds) {
      getIt<ReminderBloc>().add(
        ReminderEvent.removeReminder(reminderId: reminderId),
      );
    }
  }

  /// 按 args 计算 update_block 要写入的属性；块类型不匹配时返回错误文案。
  @visibleForTesting
  static ({Map<String, Object?> attributes, String? error})
      buildUpdateAttributes(Node node, Map<String, dynamic> args) {
    final attributes = <String, Object?>{};
    final textArg = args['text'];
    if (textArg is String && node.delta != null) {
      attributes[blockComponentDelta] = (Delta()..insert(textArg)).toJson();
    }
    if (args['checked'] is bool) {
      if (node.type != TodoListBlockKeys.type) {
        return (attributes: attributes, error: 'checked 仅适用于 todo_list 块。');
      }
      attributes[TodoListBlockKeys.checked] = args['checked'];
    }
    if (args['collapsed'] is bool) {
      if (!node.type.startsWith('toggle')) {
        return (attributes: attributes, error: 'collapsed 仅适用于 toggle 类块。');
      }
      attributes[ToggleListBlockKeys.collapsed] = args['collapsed'];
    }
    if (args['language'] is String) {
      if (node.type != CodeBlockKeys.type) {
        return (attributes: attributes, error: 'language 仅适用于 code 块。');
      }
      attributes[CodeBlockKeys.language] = args['language'];
    }
    if (args['icon'] is String) {
      if (node.type != CalloutBlockKeys.type) {
        return (attributes: attributes, error: 'icon 仅适用于 callout 块。');
      }
      final emoji = EmojiIconData.emoji(args['icon'] as String);
      attributes[CalloutBlockKeys.icon] = emoji.emoji;
      attributes[CalloutBlockKeys.iconType] = emoji.type.name;
    }
    if (args['header_row'] is bool || args['header_column'] is bool) {
      if (node.type != SimpleTableBlockKeys.type) {
        return (
          attributes: attributes,
          error: 'header_row / header_column 仅适用于 table 块。',
        );
      }
      if (args['header_row'] is bool) {
        attributes[SimpleTableBlockKeys.enableHeaderRow] = args['header_row'];
      }
      if (args['header_column'] is bool) {
        attributes[SimpleTableBlockKeys.enableHeaderColumn] =
            args['header_column'];
      }
    }
    return (attributes: attributes, error: null);
  }

  /// 按 block_type 和参数构造编辑器的块节点，覆盖斜杠菜单可插入的全部块类型。
  @visibleForTesting
  static Node? createBlockNode(String type, Map<String, dynamic> args) {
    final text = args['text'] is String ? args['text'] as String : '';
    final checked = args['checked'] == true;
    final collapsed = args['collapsed'] == true;
    switch (type) {
      case 'paragraph':
        return paragraphNode(text: text);
      case 'heading1':
        return headingNode(level: 1, text: text);
      case 'heading2':
        return headingNode(level: 2, text: text);
      case 'heading3':
        return headingNode(level: 3, text: text);
      case 'bulleted_list':
        return bulletedListNode(text: text);
      case 'numbered_list':
        return numberedListNode(delta: Delta()..insert(text));
      case 'todo_list':
        return todoListNode(checked: checked, text: text);
      case 'quote':
        return quoteNode(delta: Delta()..insert(text));
      case 'divider':
        return dividerNode();
      case 'toggle_list':
        return toggleListBlockNode(
          text: text,
          collapsed: collapsed,
          children: [paragraphNode()],
        );
      case 'toggle_heading1':
        return toggleHeadingNode(
          text: text,
          collapsed: collapsed,
          children: [paragraphNode()],
        );
      case 'toggle_heading2':
        return toggleHeadingNode(
          level: 2,
          text: text,
          collapsed: collapsed,
          children: [paragraphNode()],
        );
      case 'toggle_heading3':
        return toggleHeadingNode(
          level: 3,
          text: text,
          collapsed: collapsed,
          children: [paragraphNode()],
        );
      case 'code':
        final language = args['language'];
        return codeBlockNode(
          delta: Delta()..insert(text),
          language: language is String && language.isNotEmpty ? language : null,
        );
      case 'callout':
        final icon = args['icon'];
        return calloutNode(
          delta: Delta()..insert(text),
          emoji: EmojiIconData.emoji(
            icon is String && icon.isNotEmpty ? icon : '📌',
          ),
          defaultColor: Colors.transparent,
        );
      case 'math_equation':
        final formula = args['formula'];
        return mathEquationNode(
          formula: formula is String && formula.isNotEmpty ? formula : text,
        );
      case 'image':
      case 'video':
      case 'file':
        final url = args['url'];
        if (url is! String || url.isEmpty) return null;
        if (type == 'image') {
          return imageNode(url: url);
        }
        if (type == 'video') {
          return Node(
            type: VideoBlockKeys.type,
            attributes: {VideoBlockKeys.url: url},
          );
        }
        final fileName = args['file_name'];
        return fileNode(
          url: url,
          type: FileUrlType.network,
          name: fileName is String && fileName.isNotEmpty ? fileName : null,
        );
      case 'gallery':
        final urls = args['image_urls'];
        if (urls is! List || urls.isEmpty) return null;
        final images = urls
            .whereType<String>()
            .where((url) => url.isNotEmpty)
            .map(
              (url) => ImageBlockData(
                url: url,
                type: CustomImageType.external,
              ),
            )
            .toList();
        return images.isEmpty ? null : multiImageNode(images: images);
      case 'link_preview':
        final url = args['url'];
        if (url is! String || url.isEmpty) return null;
        return linkPreviewNode(url: url);
      case 'sub_page':
        final ref = args['page_id_ref'];
        if (ref is! String || ref.isEmpty) return null;
        return subPageNode(viewId: ref);
      case 'columns':
        final columnCount = args['column_count'];
        return simpleColumnsNode(
          columnCount: columnCount is int ? columnCount.clamp(2, 4) : 2,
        );
      case 'outline':
        return outlineBlockNode();
      case 'table':
        final rows = args['rows'];
        if (rows is! List || rows.isEmpty) return null;
        final cells = rows
            .map(
              (row) => row is List
                  ? row.map((cell) => '${cell ?? ''}').toList()
                  : <String>[],
            )
            .where((row) => row.isNotEmpty)
            .toList();
        if (cells.isEmpty) return null;
        final columnCount = cells.map((row) => row.length).reduce(min);
        return createSimpleTableBlockNode(
          columnCount: columnCount,
          rowCount: cells.length,
          // schema 约定首行即表头，未显式关闭时启用
          enableHeaderRow: args['header_row'] != false,
          enableHeaderColumn: args['header_column'] == true,
          contentBuilder: (rowIndex, columnIndex) =>
              cells[rowIndex][columnIndex],
        );
      case 'grid':
      case 'board':
      case 'calendar':
        // 需要先创建或定位数据库视图，由 _insertBlock 预先解析出 view_id
        final viewId = args['view_id_ref'];
        if (viewId is! String || viewId.isEmpty) return null;
        final parentId = args['parent_view_id'];
        return Node(
          type: switch (type) {
            'grid' => DatabaseBlockKeys.gridType,
            'board' => DatabaseBlockKeys.boardType,
            _ => DatabaseBlockKeys.calendarType,
          },
          attributes: {
            DatabaseBlockKeys.parentID: parentId is String ? parentId : '',
            DatabaseBlockKeys.viewID: viewId,
          },
        );
      case 'ai_writer':
        // AI 写作块只在编辑器会话内有效（编辑器以 inMemoryUpdate 插入），无法持久化
        return null;
      case 'date':
        return _mentionDateNode(args);
    }
    return null;
  }

  /// 日期是行内元素，每次插入都由独立段落承载。
  static Node _mentionDateNode(Map<String, dynamic> args) {
    final delta = Delta();
    final dateText = args['date'];
    final date = dateText is String && dateText.isNotEmpty
        ? dateText
        : DateTime.now().toIso8601String();
    final reminderId = args['reminder_id'];
    final reminderOption = args['reminder_option'];
    String? reminderOptionName;
    if (reminderOption is String && reminderOption.isNotEmpty) {
      for (final option in ReminderOption.values) {
        if (option.name == reminderOption) {
          reminderOptionName = option.name;
          break;
        }
      }
      reminderOptionName ??= parseReminderOption(reminderOption)?.name;
    }
    delta.insert(
      '​',
      attributes: MentionBlockKeys.buildMentionDateAttributes(
        date: date,
        reminderId:
            reminderId is String && reminderId.isNotEmpty ? reminderId : null,
        reminderOption: reminderOptionName,
        includeTime: args['include_time'] == true,
      ),
    );
    return paragraphNode(delta: delta);
  }

  /// 把 Markdown 文档的随机根块 ID 重映射为页面 ID。
  void _rebindDocumentRoot(DocumentDataPB data, String viewId) {
    final oldRoot = data.pageId;
    if (oldRoot.isEmpty || oldRoot == viewId) return;
    final root = data.blocks.remove(oldRoot);
    if (root == null) return;
    root.id = viewId;
    root.childrenId = viewId;
    data.blocks[viewId] = root;
    data.pageId = viewId;
    final children = data.meta.childrenMap.remove(oldRoot);
    if (children != null) {
      data.meta.childrenMap[viewId] = children;
    }
    for (final block in data.blocks.values) {
      if (block.parentId == oldRoot) {
        block.parentId = viewId;
      }
    }
  }

  /// database_id 参数既可以是数据库 ID，也可以是数据库视图 ID；
  /// 传入视图 ID 时通过数据库服务解析出真正的数据库 ID。
  Future<String?> _resolveDatabaseId(String workspace, String ref) async {
    final views = await _noteViews(workspace);
    if (views.containsKey(ref)) {
      return (await DatabaseViewBackendService(viewId: ref).getDatabaseId())
          .fold((id) => id, (_) => null);
    }
    final catalog = await DatabaseEventGetDatabases().send().getOrThrow();
    return catalog.items.any(
      (entry) => entry.databaseId == ref && views.containsKey(entry.viewId),
    )
        ? ref
        : null;
  }

  Future<CallToolResult?> _validateWorkspace(String workspaceId) async {
    if (!_executionIsActive()) {
      return _error('permission_denied', '调用已超时或授权已撤销。');
    }
    final profile = await _currentProfile();
    if (profile == null) {
      return _error('not_logged_in', '客户端未登录，请先在小马笔记中登录账号。');
    }
    final current = await _currentWorkspace();
    if (current == null) {
      return _error('not_logged_in', '客户端尚未打开任何工作区。');
    }
    if (workspaceId != current.id) {
      return _error(
        'workspace_mismatch',
        '请求的工作区不是客户端当前工作区，请使用 get_context 获取当前工作区。',
      );
    }
    return null;
  }

  Future<Map<String, ViewPB>> _noteViews(
    String workspace, {
    String? target,
  }) async {
    final profile = await _currentProfile();
    if (profile == null) throw StateError('请先登录');
    final request = GetWorkspaceViewPB(value: workspace);
    final shared =
        await FolderEventReadWorkspaceViews(request).send().getOrThrow();
    final personal =
        await FolderEventReadPrivateViews(request).send().getOrThrow();
    final snapshot = target == null
        ? await ViewBackendService.getAllViews().getOrThrow()
        : await ViewBackendService.getViewAncestors(target).getOrThrow();
    if (await _validateWorkspace(workspace) != null ||
        (await _currentProfile())?.id != profile.id) {
      throw StateError('当前工作区已切换或授权已失效');
    }
    return accessibleNoteViews(
      workspace,
      snapshot.items,
      shared: shared.items.map((v) => v.id).toSet(),
      personal: personal.items.map((v) => v.id).toSet(),
      local: profile.workspaceType == WorkspaceTypePB.LocalW,
    );
  }

  // The flat folder can still contain descendants of a hidden private root.
  @visibleForTesting
  static Map<String, ViewPB> accessibleNoteViews(
    String workspace,
    Iterable<ViewPB> snapshot, {
    required Set<String> shared,
    required Set<String> personal,
    bool local = false,
  }) {
    final children = <String, List<ViewPB>>{};
    for (final view in snapshot) {
      if (view.id.isEmpty ||
          view.id == workspace ||
          (view.workspaceId.isNotEmpty && view.workspaceId != workspace)) {
        continue;
      }
      if (view.parentViewId == workspace) {
        final sharedRoot = shared.contains(view.id) &&
            (view.isSpace
                ? view.spacePermission == SpacePermission.publicToAll
                : local);
        if (!personal.contains(view.id) && !sharedRoot) continue;
      } else if (view.isSpace &&
          view.spacePermission != SpacePermission.publicToAll) {
        continue;
      }
      (children[view.parentViewId] ??= []).add(view);
    }
    final allowed = <String, ViewPB>{};
    final pending = [workspace];
    while (pending.isNotEmpty) {
      for (final view in children[pending.removeLast()] ?? const <ViewPB>[]) {
        if (allowed.containsKey(view.id)) continue;
        allowed[view.id] = view;
        pending.add(view.id);
      }
    }
    return allowed;
  }

  Future<ViewPB?> _view(String workspace, String viewId) async {
    final allowed = await _noteViews(workspace, target: viewId);
    if (!allowed.containsKey(viewId)) return null;
    final result = await ViewBackendService.getView(viewId);
    return result.fold(
      (view) => view.id == viewId &&
              view.parentViewId == allowed[viewId]!.parentViewId
          ? view
          : null,
      (_) => null,
    );
  }

  Future<DocumentDataPB?> _readDocument(
    String pageId,
    String workspaceId,
  ) async {
    final service = _documentService;
    final local = await service.getDocument(
      documentId: pageId,
      workspaceId: workspaceId,
    );
    final localDocument = local.fold((document) => document, (_) => null);
    if (localDocument != null && localDocument.blocks.isNotEmpty) {
      return localDocument;
    }

    // 未打开的云端文档通过 getDocument 只会得到一个空实例，
    // 必须走 openDocument 触发同步，这与编辑器打开页面的路径一致。
    final opened = await service.openDocument(
      documentId: pageId,
      workspaceId: workspaceId,
    );
    final openedDocument = opened.fold((document) => document, (error) {
      Log.error('[MCP] open document $pageId failed: $error');
      return null;
    });
    if (openedDocument != null && openedDocument.blocks.isNotEmpty) {
      // 界面没有打开该文档时，读取后关闭，避免长期占用内存
      if (DocumentBloc.findOpen(pageId) == null) {
        await service.closeDocument(viewId: pageId);
      }
      return openedDocument;
    }
    Log.warn(
      '[MCP] read document $pageId empty: getDocument=${localDocument?.blocks.length} '
      'openDocument=${openedDocument?.blocks.length}',
    );

    final cloud = await service.getCloudDocument(
      documentId: pageId,
      workspaceId: workspaceId,
    );
    return cloud.fold((document) => document, (error) {
      Log.error('[MCP] read document $pageId failed: $error');
      return null;
    });
  }

  /// 用编辑器同一套转换构建块树，确保外部长文本也能提取。
  List<_McpBlock> _flattenDocument(Node parent) {
    final blocks = <_McpBlock>[];
    void walk(Node node, int depth) {
      for (final child in node.children) {
        final delta = child.delta;
        blocks.add(
          _McpBlock(child, depth, delta == null ? '' : deltaText(delta)),
        );
        walk(child, depth + 1);
      }
    }

    walk(parent, 0);
    return blocks;
  }

  /// Delta 纯文本；日期 mention 渲染成可读日期而不是零宽字符。
  @visibleForTesting
  static String deltaText(Delta delta) {
    final buffer = StringBuffer();
    for (final operation in delta.toJson()) {
      if (operation is! Map) continue;
      final attributes = operation['attributes'];
      final mention =
          attributes is Map ? attributes[MentionBlockKeys.mention] : null;
      if (mention is Map &&
          mention[MentionBlockKeys.type] == MentionType.date.name) {
        final rawDate = mention[MentionBlockKeys.date];
        final date = rawDate is String ? DateTime.tryParse(rawDate) : null;
        if (date != null) {
          final local = date.toLocal();
          final day = '${local.year}/${local.month}/${local.day}';
          final current = buffer.toString();
          if (current.isNotEmpty && !current.endsWith(' ')) {
            buffer.write(' ');
          }
          if (mention[MentionBlockKeys.includeTime] == true) {
            final hour = local.hour.toString().padLeft(2, '0');
            final minute = local.minute.toString().padLeft(2, '0');
            buffer.write('$day $hour:$minute');
          } else {
            buffer.write(day);
          }
          continue;
        }
      }
      final insert = operation['insert'];
      if (insert is String) buffer.write(insert);
    }
    return buffer.toString();
  }

  Map<String, dynamic> _blockToJson(_McpBlock block) {
    final truncated = block.text.length > _maxBlockChars;
    final node = block.node;
    final checked = node.attributes[TodoListBlockKeys.checked];
    final attributes = blockAttributes(node);
    final url = attributes['url'];
    final images = attributes[MultiImageBlockKeys.images];
    final imageUrls = images is List
        ? images
            .whereType<Map>()
            .map((image) => image['url'])
            .whereType<String>()
            .toList()
        : null;
    return {
      'block_id': node.id,
      'parent_id': node.parent?.id ?? '',
      'type': node.type,
      'text': truncated
          ? block.text.substring(0, _textBoundary(block.text, _maxBlockChars))
          : block.text,
      'text_truncated': truncated,
      'depth': block.depth,
      if (checked is bool) 'checked': checked,
      if (url is String && url.isNotEmpty) 'url': url,
      if (imageUrls != null && imageUrls.isNotEmpty) 'image_urls': imageUrls,
      if (attributes.isNotEmpty) 'attributes': attributes,
    };
  }

  /// 资源类块（图片、视频、文件、相册、链接预览等）的业务属性。
  /// 去掉 delta，避免与 text 字段重复；相册的 images 是 JSON 字符串，这里解析成列表。
  @visibleForTesting
  static Map<String, dynamic> blockAttributes(Node node) {
    final result = <String, dynamic>{};
    for (final entry in node.attributes.entries) {
      if (entry.key == blockComponentDelta) continue;
      final value = entry.value;
      if (value == null) continue;
      if (entry.key == MultiImageBlockKeys.images && value is String) {
        try {
          result[entry.key] = jsonDecode(value);
        } catch (_) {
          result[entry.key] = value;
        }
      } else {
        result[entry.key] = value;
      }
    }
    return result;
  }

  Map<String, dynamic> _viewToJson(ViewPB view) {
    final handwritten = view.layout == ViewLayoutPB.Document && isHandwritingNote(view);
    return {
      'page_id': view.id,
      'title': view.name,
      'layout': handwritten ? 'Handwriting' : view.layout.name,
      'parent_id': view.parentViewId,
      'is_document': view.layout == ViewLayoutPB.Document && !handwritten,
      'is_space': view.isSpace,
      if (view.isSpace)
        'visibility': view.spacePermission == SpacePermission.private
            ? 'private'
            : view.spacePermission == SpacePermission.closed
                ? 'closed'
                : 'shared',
      'last_edited': view.lastEdited.toInt(),
      if (view.icon.value.isNotEmpty) 'icon': view.icon.value,
      if (view.isLocked) 'is_locked': true,
    };
  }

  /// 提取块的纯文本；长文本块的内容保存在 meta.textMap 中。
  @visibleForTesting
  static String blockText(BlockPB block, MetaPB? meta) {
    final text = _parseText(block.data);
    if (text.isNotEmpty) return text;
    if (meta != null &&
        block.externalType == 'text' &&
        block.externalId.isNotEmpty) {
      final delta = meta.textMap[block.externalId];
      if (delta != null) return _parseText(delta);
    }
    return '';
  }

  static String _parseText(String raw) {
    if (raw.isEmpty) return '';
    try {
      final data = jsonDecode(raw);
      if (data is Map) {
        final delta = data['delta'];
        if (delta is List) {
          final buffer = StringBuffer();
          for (final operation in delta) {
            if (operation is Map && operation['insert'] is String) {
              buffer.write(operation['insert']);
            }
          }
          return buffer.toString();
        }
        final text = data['text'];
        if (text is String) return text;
      }
    } catch (_) {
      // 无法解析的块保留原始数据，不阻断整页读取
    }
    return '';
  }

  Future<UserProfilePB?> _currentProfile() async {
    final result = await UserBackendService.getCurrentUserProfile();
    return result.fold((profile) => profile, (_) => null);
  }

  Future<WorkspacePB?> _currentWorkspace() async {
    final result = await FolderEventReadCurrentWorkspace().send();
    return result.fold((workspace) => workspace, (_) => null);
  }

  String? _stringArg(Map<String, dynamic> args, String key) {
    final value = args[key];
    return value is String ? value : null;
  }

  int _intArg(
    Map<String, dynamic> args,
    String key,
    int defaultValue,
    int min,
    int max,
  ) {
    final value = args[key];
    final parsed = value is int ? value : int.tryParse('$value');
    if (parsed == null) return defaultValue;
    return parsed.clamp(min, max);
  }

  CallToolResult _ok(Map<String, dynamic> data) {
    return CallToolResult(content: [TextContent(text: jsonEncode(data))]);
  }

  CallToolResult _error(
    String code,
    String message, {
    Map<String, dynamic>? details,
  }) {
    final body = jsonEncode({
      'error': {
        'code': code,
        'message': message,
        if (details != null) 'details': details,
      },
    });
    return CallToolResult(
      isError: true,
      content: [TextContent(text: body)],
    );
  }
}

class _McpBlock {
  const _McpBlock(this.node, this.depth, this.text);

  final Node node;
  final int depth;
  final String text;
}
