import 'package:appflowy/features/agent/application/agent_error.dart';
import 'package:appflowy/ai/service/pilot_receipt.dart';
import 'package:appflowy/ai/widgets/credit_reply_usage.dart';
import 'package:appflowy/ai/widgets/pilot_balance.dart';
import 'package:appflowy/features/agent/presentation/agent_composer.dart';
import 'package:appflowy/features/agent/presentation/agent_composer_input.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';

/// Continues a cloud thread using only ordinary text messages.
class ChatTranscript extends StatefulWidget {
  const ChatTranscript({
    super.key,
    required this.title,
    required this.load,
    required this.send,
    required this.knowledgeAllowed,
    required this.onBack,
  });

  final String title;
  final Future<Map<String, dynamic>> Function() load;
  final VoidCallback onBack;
  final bool knowledgeAllowed;
  final Future<void> Function(Map<String, dynamic> question) send;

  @override
  State<ChatTranscript> createState() => _ChatTranscriptState();
}

class _ChatTranscriptState extends State<ChatTranscript> {
  late Future<Map<String, dynamic>> _result = widget.load();
  final _input = TextEditingController();
  final _focus = FocusNode();
  bool _sending = false;
  bool _dismissAgent = false;
  bool _dismissKnowledge = false;
  String? _error;
  String? _model;
  String? _requestId;
  String? _pendingText;

  @override
  void didUpdateWidget(ChatTranscript oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.knowledgeAllowed != widget.knowledgeAllowed) {
      _result = widget.load();
    }
  }

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool _blockedKnowledge(Map<String, dynamic> data) =>
      data['knowledge_selected'] == true &&
      !_dismissKnowledge &&
      (data['knowledge_blocked'] as bool? ?? !widget.knowledgeAllowed);

  Future<void> _send(Map<String, dynamic> data) async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    final blocked = [
      if (data['agent_selected'] == true && !_dismissAgent) '智能体',
      if (_blockedKnowledge(data)) '知识库',
    ];
    if (blocked.isNotEmpty) {
      setState(() => _error = '没有${blocked.join("和")}权限，请取消选中后再发送');
      return;
    }
    if (data['busy'] == true) {
      setState(() {
        _error = '上一条回答尚未结束，请稍后再发送';
        _result = widget.load();
      });
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    if (text != _pendingText) {
      _pendingText = text;
      _requestId = const Uuid().v4();
    }
    try {
      await widget.send({
        'request_id': _requestId,
        'query': text,
        if (_model != null) 'model': _model,
        if (_dismissAgent) 'dismiss_agent': true,
        if (_dismissKnowledge) 'dismiss_knowledge': true,
      });
      if (!mounted) return;
      _input.clear();
      pilotBalanceRevision.value++;
      _pendingText = null;
      _dismissAgent = false;
      _dismissKnowledge = false;
      _result = widget.load();
    } catch (e) {
      if (!mounted) return;
      _error = e is AgentRequestError ? e.message : '发送失败，草稿已保留，请重试';
      // Network errors keep the idempotency key. A confirmed release is final.
      if (e is AgentRequestError && e.code == 'AI_REQUEST_RELEASED') {
        _pendingText = null;
        pilotBalanceRevision.value++;
      }
      if (e is AgentRequestError && e.statusCode == 403) {
        _result = widget.load();
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Widget _composer(Map<String, dynamic> data) {
    final models = (data['models'] as List? ?? []).whereType<Map>();
    final selected = models.where((m) => m['id'] == _model).firstOrNull ??
        models.firstOrNull;
    return AgentComposerFrame(
      child: AgentComposer(
        compact: true,
        inputFocus: _focus,
        input: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              children: [
                if (data['agent_selected'] == true && !_dismissAgent)
                  _selection('智能体', () => _dismissAgent = true),
                if (_blockedKnowledge(data))
                  _selection('知识库', () => _dismissKnowledge = true)
                else if (data['knowledge_selected'] == true &&
                    !_dismissKnowledge)
                  const Text('普通问答不会自动检索历史知识库。'),
              ],
            ),
            Focus(
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.enter &&
                    !HardwareKeyboard.instance.isShiftPressed &&
                    _input.value.composing.isCollapsed) {
                  _send(data);
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: AgentComposerInput(
                controller: _input,
                focusNode: _focus,
                onImagePasted: null,
                enabled: !_sending,
              ),
            ),
          ],
        ),
        leading: const [],
        modelSelector: selected == null
            ? const SizedBox.shrink()
            : AFPopupMenuButton<String>(
                tooltip: '选择模型',
                enabled: !_sending,
                onSelected: (value) => setState(() => _model = value),
                itemBuilder: (_) => [
                  for (final model in models)
                    PopupMenuItem<String>(
                      value: model['id'] as String,
                      child: Text(model['name'] as String),
                    ),
                ],
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(selected['name'] as String),
                    const Icon(Icons.expand_more, size: 16),
                  ],
                ),
              ),
        actions: [
          ValueListenableBuilder(
            valueListenable: _input,
            builder: (_, value, __) => AIComposerSendButton(
              sending: _sending,
              onPressed: !_sending && value.text.trim().isNotEmpty
                  ? () => _send(data)
                  : null,
            ),
          ),
        ],
        footer: _error == null
            ? null
            : Text(
                _error!,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: 13,
                ),
              ),
      ),
    );
  }

  Widget _selection(String label, VoidCallback dismiss) => InputChip(
        label: Text(label),
        deleteButtonTooltipMessage: '取消选中$label',
        onDeleted: _sending
            ? null
            : () => setState(() {
                  dismiss();
                  _error = null;
                }),
      );

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final foreground = theme.textColorScheme.primary;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
          child: Row(
            children: [
              AFIconButton(
                tooltip: '返回问 AI',
                icon: const Icon(Icons.arrow_back, size: 20),
                onPressed: widget.onBack,
              ),
              Expanded(
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: foreground,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: theme.borderColorScheme.primary),
        Expanded(
          child: FutureBuilder<Map<String, dynamic>>(
            future: _result,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError || snapshot.data?['messages'] is! List) {
                return Center(
                  child: TextButton.icon(
                    onPressed: () => setState(() => _result = widget.load()),
                    icon: const Icon(Icons.refresh),
                    label: const Text('历史加载失败，点击重试'),
                  ),
                );
              }
              final data = snapshot.data!;
              final changed = data['scope_changed'] == true;
              final messages = (snapshot.data!['messages'] as List)
                  .whereType<Map>()
                  .where(
                    (m) =>
                        (m['role'] == 'user' || m['role'] == 'assistant') &&
                        m['content'] is String,
                  )
                  .toList();
              return Column(
                children: [
                  if (changed)
                    const Padding(
                      padding:
                          EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      child: Text('引用内容的访问权限已变化，受限消息已隐藏。可继续普通对话。'),
                    ),
                  Expanded(
                    child: messages.isEmpty
                        ? (changed
                            ? const SizedBox.shrink()
                            : const Center(child: Text('暂无文字消息')))
                        : Align(
                            alignment: Alignment.topCenter,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 800),
                              child: ListView.separated(
                                reverse: true,
                                padding: const EdgeInsets.all(20),
                                itemCount: messages.length,
                                separatorBuilder: (_, __) =>
                                    const SizedBox(height: 24),
                                itemBuilder: (context, index) {
                                  final message =
                                      messages[messages.length - 1 - index];
                                  final question = message['role'] == 'user';
                                  return Align(
                                    alignment: question
                                        ? Alignment.centerRight
                                        : Alignment.centerLeft,
                                    child: Container(
                                      padding: question
                                          ? const EdgeInsets.symmetric(
                                              horizontal: 16,
                                              vertical: 12,
                                            )
                                          : EdgeInsets.zero,
                                      decoration: question
                                          ? BoxDecoration(
                                              color: theme
                                                  .textColorScheme.action
                                                  .withValues(alpha: .08),
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                            )
                                          : null,
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          SelectableText(
                                            message['content'] as String,
                                            style: TextStyle(
                                              color: foreground,
                                              fontSize: 15,
                                              height: 1.6,
                                            ),
                                          ),
                                          if (!question)
                                            CreditReplyUsage(
                                              message: Map<String, dynamic>.from(
                                                message,
                                              ),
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
                  if (data['visibility'] != 'shared')
                    PilotBalance(model: _model ??
                        (data['models'] as List? ?? []).whereType<Map>().firstOrNull?['id'] as String?),
                  _composer(data),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}
