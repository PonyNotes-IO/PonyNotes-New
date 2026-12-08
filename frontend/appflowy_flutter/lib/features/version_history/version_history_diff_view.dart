import 'package:appflowy/features/version_history/version_history_diff.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

class HistoryDiffView extends StatelessWidget {
  const HistoryDiffView({
    super.key,
    required this.difference,
    required this.unchangedMessage,
  });

  final HistoryDiff difference;
  final String unchangedMessage;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final text = theme.textTheme.bodyMedium?.copyWith(
      fontSize: 18,
      height: 1.5,
      fontWeight: FontWeight.w500,
    );

    return ListView.builder(
      primary: false,
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
      itemCount: difference.lines.length + (difference.hasChanges ? 0 : 1),
      itemBuilder: (context, index) {
        if (!difference.hasChanges) {
          if (index == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(unchangedMessage),
            );
          }
          index--;
        }
        final line = difference.lines[index];
        final (mark, background) = switch (line.change) {
          HistoryChange.added => (
              '+ ',
              dark ? const Color(0xFF263C31) : const Color(0xFFE3EFE7),
            ),
          HistoryChange.removed => (
              '− ',
              dark ? const Color(0xFF462E2D) : const Color(0xFFF1E8E8),
            ),
          HistoryChange.unchanged => ('  ', Colors.transparent),
        };
        return ColoredBox(
          color: background,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText('$mark${line.text}', style: text),
              if (line.attributesChanged)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 14),
                  child: Text(
                    'versionHistory.attributesChanged'.tr(),
                    style: theme.textTheme.labelMedium,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
