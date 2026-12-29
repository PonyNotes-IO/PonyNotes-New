import 'dart:async';

import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:markdown_widget/markdown_widget.dart';
import 'package:url_launcher/url_launcher.dart';

import '../application/agent_automation.dart';

class AgentAutomationResultDialog extends StatelessWidget {
  const AgentAutomationResultDialog({
    super.key,
    required this.name,
    required this.run,
    required this.icon,
    required this.statusColor,
    required this.metadata,
  });

  final String name;
  final AgentAutomationRun run;
  final IconData icon;
  final Color statusColor;
  final String metadata;

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final colors = theme.textColorScheme;
    final statusColor =
        run.status == 'succeeded' ? colors.success : this.statusColor;
    final inset = MediaQuery.sizeOf(context).width < 600 ? 16.0 : 28.0;
    final border = colors.primary.withValues(alpha: .1);
    final body = TextStyle(
      fontSize: 15,
      height: 1.65,
      color: colors.primary,
      fontWeight: FontWeight.normal,
    );
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
      backgroundColor: theme.surfaceColorScheme.primary,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820, maxHeight: 800),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(inset, 16, inset - 8, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                '运行结果',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: body.copyWith(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Flexible(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: statusColor.withValues(alpha: .09),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 9,
                                    vertical: 4,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(icon, size: 15, color: statusColor),
                                      const SizedBox(width: 4),
                                      Flexible(
                                        child: Text(
                                          run.statusLabel,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: statusColor,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                        ),
                      ),
                      _CopyResult(run: run),
                      AFIconButton(
                        tooltip: '关闭',
                        icon: const Icon(Icons.close_rounded, size: 20),
                        color: colors.secondary,
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  Text(
                    [name, if (metadata.isNotEmpty) metadata].join(' · '),
                    style: TextStyle(
                      color: colors.secondary,
                      fontSize: 13,
                      height: 1.5,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: border),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(inset, 16, inset, 24),
                child: SelectionArea(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (run.error.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.all(14),
                          margin: EdgeInsets.only(
                            bottom: run.answer.isEmpty ? 0 : 12,
                          ),
                          decoration: BoxDecoration(
                            color: colors.error.withValues(alpha: .08),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            run.error,
                            style: body.copyWith(color: colors.error),
                          ),
                        ),
                      if (run.answer.isNotEmpty)
                        MarkdownBlock(
                          data: run.answer,
                          selectable: false,
                          generator: MarkdownGenerator(
                            linesMargin:
                                const EdgeInsets.symmetric(vertical: 6),
                          ),
                          config: _config(context, body, border),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  MarkdownConfig _config(BuildContext context, TextStyle body, Color border) {
    final colors = AppFlowyTheme.of(context).textColorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    const minColumnWidth = 96.0;
    final tint = colors.primary.withValues(alpha: dark ? .09 : .045);
    TextStyle heading(double size) => body.copyWith(
          fontSize: size,
          height: 1.45,
          fontWeight: FontWeight.w600,
        );
    return (dark ? MarkdownConfig.darkConfig : MarkdownConfig.defaultConfig)
        .copy(
      configs: [
        PConfig(textStyle: body),
        H1Config(style: heading(22)),
        H2Config(style: heading(19)),
        H3Config(style: heading(17)),
        CodeConfig(
          style: TextStyle(
            backgroundColor: tint,
            color: colors.primary,
            fontSize: 14,
          ),
        ),
        LinkConfig(
          style: TextStyle(color: colors.action),
          onTap: (url) async {
            final uri = Uri.tryParse(url);
            if (uri != null &&
                (uri.isScheme('https') || uri.isScheme('http'))) {
              await launchUrl(uri);
            }
          },
        ),
        ImgConfig(
          builder: (url, attributes) =>
              Text(attributes['alt'] ?? url, style: body),
        ),
        TableConfig(
          defaultColumnWidth: const MaxColumnWidth(
            FixedColumnWidth(minColumnWidth),
            IntrinsicColumnWidth(),
          ),
          border: TableBorder.all(color: border),
          headerRowDecoration: BoxDecoration(color: tint),
          headPadding: const EdgeInsets.symmetric(vertical: 9, horizontal: 12),
          bodyPadding: const EdgeInsets.symmetric(vertical: 9, horizontal: 12),
          wrapper: (child) => LayoutBuilder(
            builder: (context, constraints) {
              final table = child as Table;
              final minWidth =
                  table.children.first.children.length * minColumnWidth;
              if (minWidth <= constraints.maxWidth) {
                return SizedBox(width: constraints.maxWidth, child: table);
              }
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(width: minWidth, child: table),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _CopyResult extends StatefulWidget {
  const _CopyResult({required this.run});
  final AgentAutomationRun run;

  @override
  State<_CopyResult> createState() => _CopyResultState();
}

class _CopyResultState extends State<_CopyResult> {
  bool copied = false;
  Timer? reset;

  @override
  void dispose() {
    reset?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppFlowyTheme.of(context).textColorScheme;
    return AFIconButton(
      tooltip: copied ? '已复制' : '复制结果',
      color: copied ? colors.success : colors.secondary,
      icon: Icon(copied ? Icons.check_rounded : Icons.copy_outlined, size: 18),
      onPressed: () async {
        final run = widget.run;
        final text =
            [run.error, run.answer].where((s) => s.isNotEmpty).join('\n\n');
        await Clipboard.setData(ClipboardData(text: text));
        if (!mounted) return;
        setState(() => copied = true);
        reset?.cancel();
        reset = Timer(
          const Duration(seconds: 2),
          () => setState(() => copied = false),
        );
      },
    );
  }
}
