import 'dart:async';

import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';

import '../application/agent_service.dart';
import '../application/agent_starter_question.dart';

class AgentFollowUpQuestions extends StatefulWidget {
  const AgentFollowUpQuestions({
    super.key,
    required this.load,
    required this.onQuestion,
  });

  final Future<AgentFollowUpSet?> Function(bool regenerate) load;
  final ValueChanged<AgentStarterQuestion>? onQuestion;

  @override
  State<AgentFollowUpQuestions> createState() => _AgentFollowUpQuestionsState();
}

class _AgentFollowUpQuestionsState extends State<AgentFollowUpQuestions> {
  AgentFollowUpSet? _set;
  Timer? _poll;
  int _attempts = 0;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_fetch());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _fetch({bool regenerate = false}) async {
    try {
      final set = await widget.load(regenerate);
      if (!mounted) return;
      if (set?.status == 'generating' && _attempts++ < 25) {
        final delay = Duration(seconds: (_attempts * 2).clamp(2, 5));
        _poll = Timer(delay, () => unawaited(_fetch()));
        return;
      }
      setState(() {
        _set = set;
        _loading = false;
        _failed = set?.status == 'failed' || set?.status == 'generating';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _set = null;
        _loading = false;
        _failed = true;
      });
    }
  }

  void _regenerate() {
    setState(() {
      _attempts = 0;
      _loading = true;
      _failed = false;
    });
    unawaited(_fetch(regenerate: true));
  }

  @override
  Widget build(BuildContext context) {
    final items = _set?.items ?? const <AgentStarterQuestion>[];
    if (items.isEmpty && !_loading && !_failed) return const SizedBox.shrink();
    final theme = AppFlowyTheme.of(context);
    final muted = theme.textColorScheme.secondary;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            children: [
              Semantics(
                liveRegion: true,
                child: Text(
                  _loading
                      ? '正在生成追问…'
                      : _failed
                          ? '追问推荐暂不可用'
                          : '继续问',
                  style: TextStyle(fontSize: 13, color: muted),
                ),
              ),
              if (!_loading && _set?.allowRegenerate == true)
                TextButton.icon(
                  onPressed: widget.onQuestion == null ? null : _regenerate,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('换一批'),
                ),
            ],
          ),
          if (items.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final item in items)
                  OutlinedButton(
                    onPressed: _loading || widget.onQuestion == null
                        ? null
                        : () => widget.onQuestion!(item),
                    style: OutlinedButton.styleFrom(
                      alignment: AlignmentDirectional.centerStart,
                      foregroundColor: theme.textColorScheme.primary,
                      side: BorderSide(color: muted.withValues(alpha: .30)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: Text(item.question),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
