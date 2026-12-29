import 'package:appflowy/core/helpers/target_platform.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';

/// Shared positioning for the welcome and conversation composers.
class AgentComposerFrame extends StatelessWidget {
  const AgentComposerFrame({super.key, required this.child});

  final Widget child;

  static const double toolbarSpacing = 10;

  // The composer's 1 px border brings the toolbar-to-edge gap to 8 px.
  static const double composerBottomPadding = 7;

  static double horizontalInset(double width) => width < 600 ? 16 : 52;

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) => Padding(
            padding: EdgeInsets.fromLTRB(
              horizontalInset(constraints.maxWidth),
              12,
              horizontalInset(constraints.maxWidth),
              16,
            ),
            child: Align(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 780),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    child,
                    const SizedBox(height: 8),
                    Text(
                      '内容由 AI 生成，请仔细甄别',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11,
                        color: AppFlowyTheme.of(context)
                            .textColorScheme
                            .primary
                            .withValues(alpha: .42),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}

class AgentComposer extends StatefulWidget {
  const AgentComposer({
    super.key,
    required this.input,
    required this.leading,
    required this.modelSelector,
    required this.actions,
    this.backgroundColor,
    this.inputFocus,
    this.footer,
    this.compact = false,
    this.toolbarSpacing = 8,
    this.bottomPadding,
  });

  final Widget input;
  final List<Widget> leading;
  final Widget modelSelector;
  final List<Widget> actions;
  final Color? backgroundColor;
  final FocusNode? inputFocus;
  final Widget? footer;
  final bool compact;
  final double toolbarSpacing;
  final double? bottomPadding;

  @override
  State<AgentComposer> createState() => _AgentComposerState();
}

class _AgentComposerState extends State<AgentComposer> {
  bool _toolbarSelected = false;

  void _selectToolbar(bool selected) {
    if (_toolbarSelected != selected) {
      setState(() => _toolbarSelected = selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final compact = widget.compact;
    final padding = compact ? 12.0 : 16.0;
    final inputFocus = widget.inputFocus;
    final idleBorderColor = compact
        ? theme.textColorScheme.primary.withValues(alpha: .07)
        : theme.borderColorScheme.primary;
    return ListenableBuilder(
      listenable: Listenable.merge([inputFocus]),
      builder: (context, child) => Container(
        padding: EdgeInsets.fromLTRB(
          padding,
          padding,
          padding,
          widget.bottomPadding ?? padding,
        ),
        decoration: BoxDecoration(
          color: widget.backgroundColor ?? theme.surfaceColorScheme.layer01,
          border: Border.all(
            color: inputFocus?.hasFocus == true || _toolbarSelected
                ? const Color(0xFFFEA58C)
                : idleBorderColor,
          ),
          borderRadius: BorderRadius.circular(20),
          boxShadow: compact
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: .06),
                    blurRadius: 12,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: child,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(minHeight: compact ? 40 : 72),
            child: widget.input,
          ),
          SizedBox(height: widget.toolbarSpacing),
          TapRegion(
            enabled: inputFocus != null,
            behavior: HitTestBehavior.translucent,
            onTapInside: (_) => _selectToolbar(true),
            onTapOutside: (_) => _selectToolbar(false),
            child: LayoutBuilder(
              builder: (context, constraints) =>
                  compact && constraints.maxWidth < 520
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Align(
                              alignment: Alignment.centerRight,
                              child: widget.modelSelector,
                            ),
                            Row(
                              children: [
                                ...widget.leading,
                                const Spacer(),
                                ...widget.actions,
                              ],
                            ),
                          ],
                        )
                      : Row(
                          children: [
                            ...widget.leading,
                            const SizedBox(width: 8),
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: widget.modelSelector,
                              ),
                            ),
                            const SizedBox(width: 8),
                            ...widget.actions,
                          ],
                        ),
            ),
          ),
          if (widget.footer != null) ...[
            const SizedBox(height: 8),
            widget.footer!,
          ],
        ],
      ),
    );
  }
}

class AIComposerAttachmentIcon extends StatelessWidget {
  const AIComposerAttachmentIcon({super.key});

  @override
  Widget build(BuildContext context) {
    if (!Theme.of(context).platform.isDesktop) {
      return const Icon(Icons.attach_file, size: 18);
    }

    // The supplied image includes padding around the paperclip.
    return const SizedBox.square(
      dimension: 18,
      child: OverflowBox(
        minWidth: 28,
        maxWidth: 28,
        minHeight: 28,
        maxHeight: 28,
        child: ImageIcon(
          AssetImage('assets/images/icons/ask_ai_attachment.png'),
          size: 28,
        ),
      ),
    );
  }
}

class AIComposerSendButton extends StatelessWidget {
  const AIComposerSendButton({
    super.key,
    required this.onPressed,
    this.sending = false,
  });

  final VoidCallback? onPressed;
  final bool sending;

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    return AFIconButton.filled(
      tooltip: '发送消息',
      onPressed: onPressed,
      style: IconButton.styleFrom(
        backgroundColor: theme.textColorScheme.primary,
        foregroundColor: theme.surfaceColorScheme.primary,
        disabledBackgroundColor:
            theme.textColorScheme.primary.withValues(alpha: .12),
        disabledForegroundColor: theme.surfaceColorScheme.primary,
        minimumSize: const Size(30, 30),
        maximumSize: const Size(30, 30),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: sending
          ? const SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
              ),
            )
          : const Icon(
              Icons.arrow_upward,
              size: 18,
            ),
    );
  }
}
