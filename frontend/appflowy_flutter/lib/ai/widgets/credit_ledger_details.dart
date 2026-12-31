import 'package:appflowy/ai/service/credit_usage.dart';
import 'package:appflowy/ai/widgets/credit_reply_usage.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

class CreditLedgerDetails extends StatelessWidget {
  const CreditLedgerDetails({
    super.key,
    required this.entry,
    this.showUsage = false,
    this.textStyle,
  });

  final CreditLedgerEntry entry;
  final bool showUsage;
  final TextStyle? textStyle;

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).toString();
    final localized = EasyLocalization.of(context) != null;
    String label(String key, String value, String fallback) =>
        localized ? creditLabel(context, key, [value]) : fallback;

    final numbers = NumberFormat.decimalPattern(locale);
    String count(int value) =>
        localized ? numbers.format(value) : value.toString();

    String debitLabel(CreditLedgerDebit debit, String amount) {
      final bucket = switch (debit.source) {
        'PILOT' => label('debitPilot', amount, '内测赠送 −$amount'),
        null => label('debitBucket', amount, '积分桶 −$amount'),
        _ => label('debitTest', amount, '测试余额 −$amount'),
      };
      final expires = debit.expires;
      if (expires == null) return bucket;
      final time = DateFormat.yMMMd(locale).add_Hm().format(expires);
      return "$bucket · ${label('expiry', time, '$time 到期')}";
    }

    final rates = [
      if (entry.unitInput case final value?)
        label('unitInput', value, '输入 $value'),
      if (entry.unitCached case final value?)
        label('unitCached', value, '缓存 $value'),
      if (entry.unitOutput case final value?)
        label('unitOutput', value, '输出 $value'),
    ];
    final usage = entry.usage;
    final input = usage.input;
    final uncached = usage.uncached;
    final labels = [
      if (showUsage && usage.hasCounts)
        [
          if (uncached != null)
            label('tokensUncached', count(uncached), '普通输入 $uncached')
          else if (input != null)
            label('tokensInput', count(input), '输入 $input'),
          if (usage.cached case final value?)
            label('tokensCached', count(value), '缓存 $value'),
          if (usage.output case final value?)
            label('tokensOutput', count(value), '输出 $value'),
        ].join(' · '),
      if (entry.priceVersion case final value?)
        label('priceVersion', value, '价格版本 $value'),
      if (rates.isNotEmpty)
        label(
          'historicalRates',
          rates.join(' · '),
          "历史单价（元/百万 Token） · ${rates.join(' · ')}",
        ),
      if (entry.markup case final value?)
        label('rateMarkup', value, '倍率 $value'),
      for (final debit in entry.debits)
        if (debit.amount case final amount?) debitLabel(debit, amount),
    ];
    final requestId = entry.requestId;
    if (labels.isEmpty && requestId == null) return const SizedBox.shrink();
    final style = textStyle ?? Theme.of(context).textTheme.bodySmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (labels.isNotEmpty) Text(labels.join('\n'), style: style),
        if (requestId != null)
          SelectableText(
            label('requestId', requestId, '请求编号 $requestId'),
            style: style,
          ),
      ],
    );
  }
}
