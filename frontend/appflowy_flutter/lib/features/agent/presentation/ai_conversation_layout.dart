import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';

/// Shared by ordinary chat and agent sessions. Each supplies its own history.
class AIConversationLayout extends StatelessWidget {
  const AIConversationLayout({
    super.key,
    required this.scaffold,
    required this.history,
    required this.content,
  });

  final GlobalKey<ScaffoldState> scaffold;
  final Widget history;
  final Widget content;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 820;
          return Scaffold(
            key: scaffold,
            backgroundColor: Theme.of(context).brightness == Brightness.dark
                ? const Color(0xFF191919)
                : Colors.white,
            drawer: wide ? null : Drawer(child: SafeArea(child: history)),
            appBar: wide
                ? null
                : AppBar(
                    title: const Text('问 AI'),
                    leading: AFIconButton(
                      tooltip: 'AI 历史会话',
                      icon: const Icon(Icons.menu),
                      onPressed: () => scaffold.currentState?.openDrawer(),
                    ),
                  ),
            body: Row(
              children: [
                if (wide) ...[
                  SizedBox(width: 208, child: history),
                  VerticalDivider(
                    width: 1,
                    color: AppFlowyTheme.of(context)
                        .borderColorScheme
                        .primary
                        .withValues(alpha: .35),
                  ),
                ],
                Expanded(child: content),
              ],
            ),
          );
        },
      );
}
