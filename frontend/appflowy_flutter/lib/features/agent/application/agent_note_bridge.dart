import 'package:appflowy/features/mcp/application/mcp_tools.dart';
import 'package:mcp_dart/mcp_dart.dart';

enum AgentNoteAccess { read, edit, destructive }

/// A mixed tool must not advertise itself as read-only. Narrow its policy only
/// for validated actions; unknown operations retain the stricter tool policy.
AgentNoteAccess noteAccess(McpToolSpec spec, Map<String, dynamic> args) {
  if (spec.isQuery(args)) return AgentNoteAccess.read;
  switch ((spec.name, args['action'])) {
    case ('document_text', 'get_block'):
    case (
        'document_versions',
        'list_document_versions' ||
            'get_document_version' ||
            'diff_document_versions'
      ):
    case ('document_sync', _) when args['operation'] == 'status':
    case ('app_navigation', 'editor_selection_action')
        when args['operation'] == 'find':
      return AgentNoteAccess.read;
    case ('document_text', 'edit_text'):
      return _textAccess(args);
    case ('document_blocks', 'batch_edit'):
      final edits = args['edits'];
      if (edits is! List || edits.isEmpty) return AgentNoteAccess.destructive;
      for (final edit in edits) {
        if (edit is! Map ||
            (edit['action'] != 'format_text' &&
                edit['action'] != 'convert_block' &&
                (edit['action'] != 'edit_text' ||
                    _textAccess(edit) == AgentNoteAccess.destructive))) {
          return AgentNoteAccess.destructive;
        }
      }
      return AgentNoteAccess.edit;
    case ('document_text', 'format_text'):
    case ('document_versions', 'save_document_version'):
    case (
        'document_blocks',
        'convert_block' ||
            'duplicate_block' ||
            'update_block_style' ||
            'update_equation' ||
            'update_media_block' ||
            'insert_person_mention'
      ):
      return AgentNoteAccess.edit;
    case ('document_blocks', 'edit_simple_table')
        when const ['insert', 'duplicate'].contains(args['operation']):
      return AgentNoteAccess.edit;
    case ('update_block', _)
        when args['text'] is String && (args['text'] as String).trim().isEmpty:
      return AgentNoteAccess.destructive;
  }
  return spec.destructive ? AgentNoteAccess.destructive : AgentNoteAccess.edit;
}

AgentNoteAccess _textAccess(Map edit) {
  final replacement = edit['replacement_delta'];
  if (replacement is List &&
      replacement.any(
        (op) =>
            op is Map &&
            op['insert'] is String &&
            (op['insert'] as String).trim().isNotEmpty,
      )) {
    return AgentNoteAccess.edit;
  }
  return AgentNoteAccess.destructive;
}

/// Validation and authorization run again at the business boundary, after approval.
class AgentNoteBridge {
  AgentNoteBridge({
    required this.tools,
    required this.workspaceId,
    this.conversationId,
    required this.isCurrent,
    required this.approve,
  });
  final McpTools tools;
  final String workspaceId;
  final String? conversationId;
  final Future<bool> Function() isCurrent;
  final Future<bool> Function(
    McpToolSpec,
    Map<String, dynamic>,
    DocumentEditPreview?,
  ) approve;

  Future<CallToolResult> execute(
    String name,
    Map<String, dynamic> arguments,
  ) async {
    try {
      if (!await isCurrent()) throw StateError('账号、工作区或任务授权已失效');
      (name, arguments) = tools.resolveCall(name, arguments);
      if (arguments['workspace_id'] != null &&
          arguments['workspace_id'] != workspaceId) {
        throw StateError('工具不属于当前工作区');
      }
      if (conversationId != null && arguments['page_id'] == conversationId) {
        throw StateError('对话 ID 不是笔记页面 ID，请用 search_notes 查询目标笔记');
      }
      final spec =
          tools.toolSpecs.where((spec) => spec.name == name).firstOrNull;
      if (spec == null) throw StateError('未知笔记工具');
      spec.inputSchema.validate(arguments);
      final batch =
          name == 'document_blocks' && arguments['action'] == 'batch_edit';
      final needsText = batch &&
          (arguments['edits'] as List? ?? [])
              .any((edit) => edit['action'] != 'convert_block');
      if (tools.isToolAllowed?.call(name) == false ||
          (needsText && tools.isToolAllowed?.call('document_text') == false)) {
        throw StateError('此笔记工具已被禁用');
      }
      if (name == McpTools.createAutomationTool) {
        // Only the validated schedule can be approved, never the raw call.
        return tools.executeAgentAutomation(
          arguments,
          approve: (validated) => approve(spec, validated, null),
          isCurrent: isCurrent,
        );
      }
      final preview =
          batch ? await tools.previewDocumentBatch(arguments) : null;
      if (noteAccess(spec, arguments) != AgentNoteAccess.read &&
          !await approve(spec, arguments, preview)) {
        throw StateError('用户拒绝执行');
      }
      if (!await isCurrent()) throw StateError('账号、工作区或任务授权已失效');
      return tools.executeTool(name, arguments, approvedBatch: preview);
    } catch (error) {
      return CallToolResult(
        content: [TextContent(text: '$error')],
        isError: true,
      );
    }
  }
}
