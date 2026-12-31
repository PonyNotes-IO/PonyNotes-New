import 'dart:convert';

import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy/shared/settings/rounded_dropdown.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../application/agent_controller.dart';
import '../application/agent_conversations.dart';
import '../application/agent_permissions.dart';

class AgentReplyActions extends StatefulWidget {
  const AgentReplyActions({
    super.key,
    required this.agent,
    required this.message,
    required this.text,
  });

  final AgentController agent;
  final Map<String, dynamic> message;
  final String text;

  @override
  State<AgentReplyActions> createState() => _AgentReplyActionsState();
}

class _AgentReplyActionsState extends State<AgentReplyActions>
    with AutomaticKeepAliveClientMixin {
  String? _branchId;
  bool _forking = false;

  @override
  bool get wantKeepAlive => _forking;

  Future<void> _fork(String messageId) async {
    setState(() => _forking = true);
    updateKeepAlive();
    try {
      final branch = await widget.agent.forkReply(
        messageId,
        _branchId ??= const Uuid().v4(),
      );
      if (!mounted) return;
      _branchId = null;
      if (branch.degraded) _notice('已创建分支，部分运行环境未能复制');
      AgentConversations.requestOpen(branch.id);
    } catch (error) {
      if (mounted) _notice(agentDisplayText('创建分支失败：$error'));
    } finally {
      if (mounted) {
        setState(() => _forking = false);
        updateKeepAlive();
      }
    }
  }

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.text));
      if (mounted) _notice('已复制回复');
    } catch (_) {
      if (mounted) _notice('无法访问剪贴板，请重试');
    }
  }

  Future<void> _save() async {
    final agent = widget.agent;
    final text = widget.text;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SaveAgentReply(agent: agent, text: text),
    );
    if (mounted && saved == true) _notice('已加入知识库，正在建立索引');
  }

  void _showInfo() {
    final message = widget.message;
    final time = agentMessageTime(message);
    final fields = <String, String>{
      if (message['request_id'] is String)
        '请求 ID': message['request_id'] as String,
      if (message['id'] is String) '消息 ID': message['id'] as String,
      '对话 ID': widget.agent.chatId,
      if (time != null)
        '回复时间': '${MaterialLocalizations.of(context).formatFullDate(time)} '
            '${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(time), alwaysUse24HourFormat: true)}',
    };
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('请求信息'),
        content: SingleChildScrollView(
          child: SelectionArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final field in fields.entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text('${field.key}  ${field.value}'),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  void _notice(String content) => ScaffoldMessenger.maybeOf(context)
      ?.showSnackBar(SnackBar(content: Text(content)));

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final agent = widget.agent;
    final messageId = widget.message['id'];
    final style = IconButton.styleFrom(
      foregroundColor: AppFlowyTheme.of(context).textColorScheme.secondary,
      padding: EdgeInsets.zero,
      minimumSize: const Size.square(36),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(
        children: [
          if (agent.independent && !agent.collaborative)
            AFIconButton(
              style: style,
              tooltip: '从此回复创建分支',
              onPressed: messageId is String &&
                      agent.connected &&
                      !agent.running &&
                      !_forking
                  ? () => _fork(messageId)
                  : null,
              icon: _forking
                  ? const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.account_tree_outlined, size: 17),
            ),
          AFIconButton(
            style: style,
            tooltip: '复制回复',
            onPressed: _copy,
            icon: const Icon(Icons.content_copy_outlined, size: 17),
          ),
          if (WorkspaceAccess.maybeOf(context) != null)
            AFIconButton(
              style: style,
              tooltip: '加入知识库',
              onPressed: agent.connected ? _save : null,
              icon: const Icon(Icons.bookmark_add_outlined, size: 18),
            ),
          AFIconButton(
            style: style,
            tooltip: '请求信息',
            onPressed: _showInfo,
            icon: const Icon(Icons.info_outline, size: 18),
          ),
        ],
      ),
    );
  }
}

DateTime? agentMessageTime(Map<String, dynamic> message) =>
    DateTime.tryParse('${message['created_at'] ?? ''}')?.toLocal();

class _SaveAgentReply extends StatefulWidget {
  const _SaveAgentReply({required this.agent, required this.text});

  final AgentController agent;
  final String text;

  @override
  State<_SaveAgentReply> createState() => _SaveAgentReplyState();
}

class _SaveAgentReplyState extends State<_SaveAgentReply> {
  late final _workspace = widget.agent.workspaceId;
  late final _clearance = widget.agent.clearanceVersion;
  late final _service = KnowledgeBaseService(() async {
    if (_clearance != widget.agent.clearanceVersion) {
      throw const KnowledgeBaseException(401);
    }
    final account = await widget.agent.replyAccount();
    return (account.baseUrl, account.accessToken);
  });
  late final _choices = _service.bases().then(
        (bases) => bases
            .where(
              (base) =>
                  base.workspaceId == _workspace &&
                  (widget.agent.canUseSharedKnowledge ||
                      base.visibility == 'private') &&
                  base.ready &&
                  base.canManage,
            )
            .toList(),
      );
  late final _title = TextEditingController(
    text: String.fromCharCodes(
      (widget.agent.documentName.trim().isEmpty
              ? 'AI 回复'
              : widget.agent.documentName.trim())
          .runes
          .take(100),
    ),
  );
  KnowledgeBase? _base;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _service.close();
    _title.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final base = _base;
    final title = _title.text.trim();
    if (base == null || _saving) return;
    if (title.isEmpty) {
      setState(() => _error = '请输入标题');
      return;
    }
    if (utf8.encode(widget.text).length > 256 * 1024) {
      setState(() => _error = '回复超出 256 KB，无法加入知识库');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await _service.post('save_answer', {
        ...base.target,
        'title': title,
        'content': widget.text,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = kbError(context, error);
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_saving,
        child: AlertDialog(
          title: const Text('加入知识库'),
          scrollable: true,
          content: SizedBox(
            width: 360,
            child: FutureBuilder<List<KnowledgeBase>>(
              future: _choices,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Text(kbError(context, snapshot.error));
                }
                final bases = snapshot.data;
                if (bases == null) {
                  return const LinearProgressIndicator();
                }
                if (bases.isEmpty) {
                  return const Text('当前工作区没有可写入的知识库。');
                }
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    roundedDropdownButton<KnowledgeBase>(
                      context: context,
                      isExpanded: true,
                      value: _base,
                      hint: const Text('选择知识库'),
                      items: [
                        for (final base in bases)
                          DropdownMenuItem(
                            value: base,
                            child: Text(
                              '${base.name} · ${base.visibility == 'shared' ? '共享' : '私有'}',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: _saving
                          ? null
                          : (value) => setState(() => _base = value),
                    ),
                    TextField(
                      controller: _title,
                      enabled: !_saving,
                      maxLength: 100,
                      decoration: const InputDecoration(labelText: '标题'),
                    ),
                    if (_base?.visibility == 'shared')
                      const Text('保存后，可访问此知识库的成员可以查看这条回复。'),
                    if (_error != null)
                      Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: _saving ? null : () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: _base == null || _saving ? null : _save,
              child: Text(_saving ? '保存中…' : '保存'),
            ),
          ],
        ),
      );
}
