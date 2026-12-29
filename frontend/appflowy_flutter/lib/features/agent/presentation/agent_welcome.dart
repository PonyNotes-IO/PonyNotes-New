import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';

import '../application/agent_starter_question.dart';

class AgentWelcome extends StatelessWidget {
  const AgentWelcome({
    super.key,
    required this.pageHeight,
    required this.prompts,
    this.onPrompt,
    this.onRefresh,
    this.loading = false,
    this.failed = false,
    this.empty = false,
    this.footer,
  });

  final double pageHeight;
  final List<AgentStarterQuestion> prompts;
  final ValueChanged<AgentStarterQuestion>? onPrompt;
  final VoidCallback? onRefresh;
  final bool loading;
  final bool failed;
  final bool empty;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final textColor = theme.textColorScheme.primary;
    final secondary = textColor.withValues(alpha: .72);
    final promptStyle = OutlinedButton.styleFrom(
      foregroundColor: secondary,
      side: BorderSide(color: textColor.withValues(alpha: .08)),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      minimumSize: const Size(0, 36),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: TextStyle(
        fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
        fontSize: 12,
        fontWeight: FontWeight.w400,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 600;
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            24,
            (pageHeight * (compact ? .10 : .16)).clamp(40, 128),
            24,
            24,
          ),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              children: [
                Text(
                  '小马笔记AI，让你的知识触手可及',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: compact ? 22 : 26,
                    fontWeight: FontWeight.w600,
                    height: 1.5,
                    color: textColor,
                  ),
                ),
                SizedBox(height: compact ? 48 : 98),
                if (prompts.isNotEmpty || loading || failed || empty)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Semantics(
                          liveRegion: loading || failed || empty,
                          child: Text(
                            failed
                                ? '推荐问题暂不可用'
                                : loading && prompts.isEmpty
                                    ? '正在加载推荐问题…'
                                    : empty
                                        ? '当前范围暂无推荐问题'
                                        : '你可以这样问我',
                            style: TextStyle(fontSize: 12, color: secondary),
                          ),
                        ),
                      ),
                      if (onRefresh != null || loading)
                        AFIconButton(
                          tooltip:
                              failed || empty ? '重试加载推荐问题' : '换一组问题',
                          constraints: const BoxConstraints.tightFor(
                            width: 36,
                            height: 36,
                          ),
                          padding: EdgeInsets.zero,
                          style: IconButton.styleFrom(
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: onRefresh,
                          icon: Icon(Icons.refresh, size: 14, color: secondary),
                        ),
                    ],
                  ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 780),
                  child: Column(
                    children: [
                      for (var index = 0;
                          index < prompts.length;
                          index += 2) ...[
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final prompt in prompts.skip(index).take(2))
                              OutlinedButton(
                                onPressed: onPrompt == null
                                    ? null
                                    : () => onPrompt!(prompt),
                                style: promptStyle,
                                child: Text.rich(
                                  TextSpan(
                                    text: prompt.question,
                                    children: prompt.isFaq
                                        ? const [
                                            TextSpan(
                                              text: '  FAQ',
                                              style: TextStyle(
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ]
                                        : null,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                          ],
                        ),
                        if (index + 2 < prompts.length)
                          const SizedBox(height: 8),
                      ],
                    ],
                  ),
                ),
                if (footer != null) footer!,
              ],
            ),
          ),
        );
      },
    );
  }
}
