import 'package:appflowy/ai/service/credit_usage.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

String creditLabel(BuildContext context, String key, [List<String>? args]) =>
    'aiCredits.$key'.tr(context: context, args: args);

List<String> creditTokenLabels(BuildContext context, CreditTokenUsage usage) {
  final locale = Localizations.localeOf(context).toString();
  final format = NumberFormat.decimalPattern(locale);
  return [
    if (usage.input case final value?)
      creditLabel(context, 'tokensInput', [format.format(value)]),
    if (usage.cached case final value?)
      creditLabel(context, 'tokensCached', [format.format(value)]),
    if (usage.output case final value?)
      creditLabel(context, 'tokensOutput', [format.format(value)]),
  ];
}

/// Usage and billing are read only from the matching assistant message.
class CreditReplyUsage extends StatelessWidget {
  const CreditReplyUsage({super.key, required this.message});

  final Map<String, dynamic> message;

  @override
  Widget build(BuildContext context) {
    final receipt = message['billing'];
    var usage = CreditTokenUsage.agentReply(message['usage']);
    var model = creditText(message['model']);
    String? settlement;
    String? requestId;
    if (receipt is Map &&
        creditText(receipt['request_id']) != null &&
        (message['request_id'] == null ||
            message['request_id'] == receipt['request_id'])) {
      requestId = creditText(receipt['request_id']);
      model ??= creditText(receipt['model']);
      if (receipt['usage'] case final Map data when usage == null) {
        final reported = CreditTokenUsage.read(
          data,
          inputKey: 'input',
          cacheKey: 'cached',
          outputKey: 'output',
        );
        if (reported.hasCounts) usage = reported;
      }
      settlement = switch (receipt['status']) {
        'RESERVED' || 'PENDING_USAGE' => creditLabel(context, 'pending'),
        'RELEASED' => creditLabel(context, 'released'),
        'SETTLED' => switch (creditAmount(receipt['credits'])) {
            final value? => creditLabel(context, 'replyCharged', [value]),
            null => null,
          },
        _ => null,
      };
    }
    if (usage == null && settlement == null) return const SizedBox.shrink();
    final labels = [
      if (model != null && settlement != null) model,
      if (usage != null) ...[
        creditLabel(context, 'replyUsage'),
        ...creditTokenLabels(context, usage),
      ],
      if (settlement != null) settlement,
    ];
    final theme = Theme.of(context);
    final text = Text(
      labels.join(' · '),
      textAlign: TextAlign.end,
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: requestId == null
            ? text
            : Tooltip(
                message: creditLabel(context, 'requestId', [requestId]),
                child: text,
              ),
      ),
    );
  }
}
