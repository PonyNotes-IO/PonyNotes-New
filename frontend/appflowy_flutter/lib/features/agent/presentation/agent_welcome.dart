import 'package:appflowy/features/workspace/logic/workspace_feature_roles.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';

class AgentWelcome extends StatelessWidget {
  const AgentWelcome({
    super.key,
    required this.pageHeight,
    required this.input,
    required this.inputFocus,
    required this.enabled,
    required this.suggestionSet,
    required this.onSuggestionSetChanged,
    this.starterPrompts,
    this.footer,
  });

  final double pageHeight;
  final TextEditingController input;
  final FocusNode inputFocus;
  final bool enabled;
  final int suggestionSet;
  final ValueChanged<int> onSuggestionSetChanged;
  final List<String>? starterPrompts;
  final Widget? footer;

  static List<List<String>> _suggestions(bool canUseKnowledge) => [
        [
          '帮我总结最近的笔记，提炼重点',
          canUseKnowledge ? '从知识库中查找相关资料' : '为我解释一个复杂的概念',
          '把会议记录整理成待办清单',
          '对比两份资料的异同',
          '帮我拟一份本周工作计划',
          '把这个想法扩展成一篇文章',
        ],
        const [
          '梳理笔记中的关键观点和结论',
          '为这个主题整理一份学习提纲',
          '从资料中提取重要数据',
          '把零散笔记整理成结构化文档',
          '帮我润色这段文字',
          '根据项目记录生成一份周报',
        ],
      ];

  void _useSuggestion(String prompt) {
    input.value = TextEditingValue(
      text: prompt,
      selection: TextSelection.collapsed(offset: prompt.length),
    );
    inputFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final textColor = theme.textColorScheme.primary;
    final tertiary = textColor.withValues(alpha: .42);
    final promptStyle = OutlinedButton.styleFrom(
      foregroundColor: textColor.withValues(alpha: .65),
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
    final groups = _suggestions(
      WorkspaceAccess.maybeOf(context)?.knowledge != FeatureRole.none,
    );
    final prompts = starterPrompts ?? groups[suggestionSet];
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
                if (prompts.isNotEmpty)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        '你可以这样问我',
                        style: TextStyle(fontSize: 12, color: tertiary),
                      ),
                      if (starterPrompts == null)
                        IconButton(
                          tooltip: '换一组问题',
                          constraints: const BoxConstraints.tightFor(
                            width: 28,
                            height: 28,
                          ),
                          padding: EdgeInsets.zero,
                          style: IconButton.styleFrom(
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () => onSuggestionSetChanged(
                            (suggestionSet + 1) % groups.length,
                          ),
                          visualDensity: VisualDensity.compact,
                          icon: Icon(Icons.refresh, size: 14, color: tertiary),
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
                                onPressed: enabled
                                    ? () => _useSuggestion(prompt)
                                    : null,
                                style: promptStyle,
                                child:
                                    Text(prompt, textAlign: TextAlign.center),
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
