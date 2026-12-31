import 'package:appflowy/ai/service/credit_usage.dart';
import 'package:appflowy/ai/service/pilot_receipt.dart';
import 'package:appflowy/ai/widgets/credit_ledger_details.dart';
import 'package:appflowy/ai/widgets/credit_reply_usage.dart';
import 'package:appflowy/features/agent/application/agent_error.dart';
import 'package:appflowy/features/agent/application/agent_internal_service.dart';
import 'package:appflowy/workspace/presentation/settings/shared/settings_body.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

class SettingsAiCreditsView extends StatefulWidget {
  const SettingsAiCreditsView({
    super.key,
    required this.userId,
    required this.workspaceId,
    this.workspaceName = '',
    required this.serverUrl,
    required this.signedIn,
    this.service,
  });

  final String userId;
  final String workspaceId;
  final String workspaceName;
  final String serverUrl;
  final bool signedIn;
  final AgentInternalService? service;

  @override
  State<SettingsAiCreditsView> createState() => _SettingsAiCreditsViewState();
}

class _SettingsAiCreditsViewState extends State<SettingsAiCreditsView> {
  final _defaultApi = AgentInternalService();
  late Future<Map<String, dynamic>>? _balance;
  int _revision = 0;
  bool _showAgent = true;

  (String, String, String, bool, AgentInternalService?) _scope(
    SettingsAiCreditsView view,
  ) => (
    view.userId,
    view.workspaceId,
    view.serverUrl,
    view.signedIn,
    view.service,
  );

  @override
  void initState() {
    super.initState();
    _balance = _loadBalance();
    pilotBalanceRevision.addListener(_settlement);
  }

  @override
  void didUpdateWidget(covariant SettingsAiCreditsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_scope(widget) != _scope(oldWidget)) {
      _revision++;
      _balance = _loadBalance();
    }
  }

  @override
  void dispose() {
    pilotBalanceRevision.removeListener(_settlement);
    super.dispose();
  }

  void _settlement() {
    if (widget.signedIn) _refresh();
  }

  void _refresh() => setState(() {
    _revision++;
    _balance = _loadBalance();
  });

  Future<T> _read<T>(
    Future<T> Function(AgentInternalService, AgentCloudAccount) request,
  ) async {
    final view = widget;
    final scope = _scope(view);
    final api = view.service ?? _defaultApi;
    final server = view.serverUrl.replaceAll(RegExp(r'/+$'), '');
    bool matches(AgentCloudAccount account) =>
        mounted &&
        scope == _scope(widget) &&
        account.userId == view.userId &&
        account.baseUrl == server;

    final account = await api.billingAccount();
    if (!matches(account)) throw AgentRequestError(401, '');
    final result = await request(api, account);
    if (!mounted || !matches(await api.billingAccount())) {
      throw AgentRequestError(401, '');
    }
    return result;
  }

  Future<Map<String, dynamic>>? _loadBalance() => widget.signedIn
      ? _read((api, account) => api.pilotBalance(account: account))
      : null;

  @override
  Widget build(BuildContext context) {
    final workspace = widget.workspaceId;
    final theme = AppFlowyTheme.of(context);
    final colors = theme.textColorScheme;
    final caption = theme.textStyle.caption.standard(color: colors.secondary);
    return DefaultTabController(
      length: 2,
      child: SettingsBody(
        title: creditLabel(context, 'title'),
        description: creditLabel(context, 'subtitle'),
        children: [
          if (!widget.signedIn)
            _CreditPanel(
              child: _CreditNotice(label: creditLabel(context, 'signIn')),
            )
          else ...[
            FutureBuilder<Map<String, dynamic>>(
              key: ValueKey(_revision),
              future: _balance,
              builder: (context, snapshot) => _balanceCard(snapshot),
            ),
            SizedBox(height: theme.spacing.xl),
            TabBar(
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelColor: colors.primary,
              unselectedLabelColor: colors.secondary,
              labelStyle: theme.textStyle.heading4.enhanced(),
              unselectedLabelStyle: theme.textStyle.heading4.standard(),
              labelPadding: const EdgeInsets.symmetric(horizontal: 10),
              dividerHeight: 0,
              indicatorSize: TabBarIndicatorSize.tab,
              indicator: BoxDecoration(
                color: theme.fillColorScheme.contentHover,
                borderRadius: BorderRadius.circular(6),
              ),
              onTap: (index) => setState(() => _showAgent = index == 0),
              tabs: [
                for (final label in ['agent', 'ledger'])
                  Tab(
                    height: MediaQuery.textScalerOf(context).scale(20) + 10,
                    text: creditLabel(context, label),
                  ),
              ],
            ),
            SizedBox(height: theme.spacing.m),
            if (_showAgent) ...[
              if (creditText(widget.workspaceName) case final name?) ...[
                Text(
                  creditLabel(context, 'agentWorkspace', [name]),
                  style: theme.textStyle.body.enhanced(color: colors.primary),
                ),
                const SizedBox(height: 4),
              ],
              Text(creditLabel(context, 'agentHint'), style: caption),
              SizedBox(height: theme.spacing.m),
              if (workspace.isEmpty)
                _CreditPanel(
                  child: _CreditNotice(
                    label: creditLabel(context, 'workspaceRequired'),
                  ),
                )
              else
                _CreditHistory<AgentCreditCall, String>(
                  key: ValueKey(('agent', _revision)),
                  amountLabel: creditLabel(context, 'estimateColumn'),
                  read: (cursor) => _read(
                    (api, account) => api.pilotAgentUsage(
                      workspace: workspace,
                      cursor: cursor,
                      account: account,
                    ),
                  ),
                  row: (item) => _agentRow(context, item),
                ),
            ] else ...[
              Text(creditLabel(context, 'ledgerHint'), style: caption),
              SizedBox(height: theme.spacing.m),
              _CreditHistory<CreditLedgerEntry, int>(
                key: ValueKey(('ledger', _revision)),
                amountLabel: creditLabel(context, 'creditsColumn'),
                read: (cursor) => _read(
                  (api, account) async => CreditPage.ledger(
                    await api.pilotLedger(cursor: cursor, account: account),
                    cursor,
                  ),
                ),
                row: (item) => _ledgerRow(context, item),
              ),
            ],
          ],
          SizedBox(height: theme.spacing.l),
          _CreditPanel(
            child: _CreditExpansion(
              title: Text(creditLabel(context, 'rules')),
              icon: Icons.info_outline_rounded,
              children: [
                Text(creditLabel(context, 'pilotRule'), style: caption),
                const SizedBox(height: 8),
                Text(creditLabel(context, 'agentRule'), style: caption),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _balanceCard(AsyncSnapshot<Map<String, dynamic>> snapshot) {
    final response = snapshot.data;
    final available = creditAmount(response?['available']);
    final frozen = creditAmount(response?['frozen']);
    final expiry = creditTime(response?['expires_at']);
    final offers = response?['offers'];
    final loading = snapshot.connectionState != ConnectionState.done;
    final theme = AppFlowyTheme.of(context);
    final colors = theme.textColorScheme;
    final caption = theme.textStyle.caption.standard(color: colors.secondary);
    final rates = [
      if (offers is List)
        for (final offer in offers.whereType<Map>())
          if (creditText(offer['deployment'] ?? offer['model'])
              case final model?)
            if ([
                  offer['input'],
                  offer['cached'],
                  offer['output'],
                  offer['markup'],
                ].map(creditText).nonNulls.toList()
                case [final input, final cached, final output, final markup])
              (
                model,
                input,
                cached,
                output,
                markup,
                creditText(offer['version']),
              ),
    ];
    return _CreditPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 12, 6),
            child: Row(
              children: [
                Icon(
                  Icons.account_balance_wallet_outlined,
                  size: 19,
                  color: colors.action,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    creditLabel(context, 'balance'),
                    style: theme.textStyle.body.enhanced(color: colors.primary),
                  ),
                ),
                if (snapshot.error == null ||
                    creditUnavailable(snapshot.error!))
                  IconButton(
                    tooltip: creditLabel(context, 'refresh'),
                    icon: const Icon(Icons.refresh_rounded),
                    iconSize: 18,
                    color: colors.secondary,
                    visualDensity: VisualDensity.compact,
                    onPressed: loading ? null : _refresh,
                  ),
              ],
            ),
          ),
          if (loading)
            const _CreditLoading()
          else if (snapshot.error case final error?)
            _creditError(context, error, _refresh)
          else if (available != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  OverflowBar(
                    alignment: MainAxisAlignment.spaceBetween,
                    spacing: 16,
                    overflowSpacing: 8,
                    children: [
                      Text(
                        available,
                        style: theme.textStyle.heading1
                            .enhanced(color: colors.primary)
                            .copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                      ),
                      if (frozen != null || expiry != null)
                        Wrap(
                          spacing: 16,
                          runSpacing: 6,
                          children: [
                            if (frozen != null)
                              Text(
                                creditLabel(context, 'frozen', [frozen]),
                                style: caption,
                              ),
                            if (expiry != null)
                              Text(
                                creditLabel(context, 'expiry', [
                                  _date(context, expiry),
                                ]),
                                style: caption,
                              ),
                          ],
                        ),
                    ],
                  ),
                  if (response?['mode'] != 'CREDITS') ...[
                    const SizedBox(height: 8),
                    Text(creditLabel(context, 'pilotPaused'), style: caption),
                  ],
                ],
              ),
            )
          else
            _CreditNotice(
              label: creditLabel(
                context,
                response?['mode'] == 'CREDITS'
                    ? 'missingBalance'
                    : 'notEnabled',
              ),
            ),
          if (rates.isNotEmpty) ...[
            const AFDivider(),
            _CreditExpansion(
              title: Text(creditLabel(context, 'modelRates')),
              icon: Icons.sell_outlined,
              children: [
                for (final (model, input, cached, output, markup, version)
                    in rates)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          model,
                          style: theme.textStyle.body.enhanced(
                            color: colors.primary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          creditLabel(context, 'rateBreakdown', [
                            input,
                            cached,
                            output,
                            markup,
                          ]),
                          style: caption,
                        ),
                        if (version != null)
                          Text(
                            creditLabel(context, 'priceVersion', [version]),
                            style: caption,
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _CreditHistory<T, C extends Object> extends StatefulWidget {
  const _CreditHistory({
    super.key,
    required this.read,
    required this.row,
    required this.amountLabel,
  });

  final Future<CreditPage<T, C>> Function(C? cursor) read;
  final Widget Function(T item) row;
  final String amountLabel;

  @override
  State<_CreditHistory<T, C>> createState() => _CreditHistoryState<T, C>();
}

class _CreditHistoryState<T, C extends Object>
    extends State<_CreditHistory<T, C>> {
  final _items = <T>[];
  final _seenCursors = <C>{};
  C? _cursor;
  Object? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await widget.read(_cursor);
      if (!mounted) return;
      setState(() {
        _items.addAll(page.items);
        final next = page.nextCursor;
        _cursor = next != null && _seenCursors.add(next) ? next : null;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        if (error case AgentRequestError(statusCode: 401 || 403)) {
          _items.clear();
          _cursor = null;
          _seenCursors.clear();
        }
        _error = error;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final labelStyle = theme.textStyle.caption.enhanced(
      color: theme.textColorScheme.secondary,
    );
    return _CreditPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_items.isNotEmpty)
            ColoredBox(
              color: theme.surfaceContainerColorScheme.layer01,
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 9, 48, 9),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        creditLabel(context, 'recordColumn'),
                        style: labelStyle,
                      ),
                    ),
                    Flexible(
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: Text(
                          widget.amountLabel,
                          style: labelStyle,
                          textAlign: TextAlign.end,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          for (var index = 0; index < _items.length; index++) ...[
            const AFDivider(),
            widget.row(_items[index]),
          ],
          if (_loading)
            const _CreditLoading()
          else if (_error case final error?)
            _creditError(context, error, _load)
          else if (_cursor != null) ...[
            if (_items.isNotEmpty) const AFDivider(),
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: AFGhostTextButton.primary(
                  text: creditLabel(context, 'more'),
                  onTap: _load,
                ),
              ),
            ),
          ] else if (_items.isEmpty)
            _CreditNotice(label: creditLabel(context, 'empty')),
        ],
      ),
    );
  }
}

Widget _creditError(BuildContext context, Object error, VoidCallback retry) {
  if (creditUnavailable(error)) {
    return _CreditNotice(label: creditLabel(context, 'unavailable'));
  }
  final key = switch (error) {
    AgentRequestError(statusCode: 401) => 'sessionChanged',
    AgentRequestError(statusCode: 403) => 'noAccess',
    _ => 'error',
  };
  return _CreditNotice(
    label: creditLabel(context, key),
    action: AFGhostTextButton.primary(
      text: creditLabel(context, 'retry'),
      onTap: retry,
    ),
  );
}

String _date(BuildContext context, DateTime time) => DateFormat.yMMMd(
  Localizations.localeOf(context).toString(),
).add_Hms().format(time);

Widget _ledgerRow(BuildContext context, CreditLedgerEntry item) {
  final theme = AppFlowyTheme.of(context);
  final colors = theme.textColorScheme;
  final (icon, status, statusColor) = switch ((item.kind, item.status)) {
    ('GRANT', _) => (Icons.card_giftcard_rounded, 'grant', colors.success),
    ('EXPIRE', _) => (Icons.schedule_outlined, 'expired', colors.secondary),
    (_, 'SETTLED') => (Icons.receipt_long_outlined, 'settled', colors.success),
    (_, 'RESERVED' || 'PENDING_USAGE') => (
      Icons.receipt_long_outlined,
      'pending',
      colors.warning,
    ),
    (_, 'RELEASED') => (
      Icons.receipt_long_outlined,
      'released',
      colors.secondary,
    ),
    _ => (Icons.receipt_long_outlined, 'unknownStatus', colors.secondary),
  };
  final amount = switch ((item.kind, item.status, item.amount, item.charged)) {
    ('GRANT', _, final String value, _) => '+$value',
    ('EXPIRE', _, final String value, _) => '−$value',
    (_, 'SETTLED', _, final String value) => '−$value',
    _ => null,
  };
  final statusLabel = creditLabel(context, status);
  final showUsage = item.kind != 'GRANT' && item.kind != 'EXPIRE';
  final scene = switch (item.scene?.toLowerCase()) {
    'plain' => 'sceneAgentPlain',
    'chat_session' || 'chat_stream' || 'chat' => 'sceneChat',
    'agent' => 'sceneAgent',
    'rag' => 'sceneRag',
    'wiki' => 'sceneWiki',
    'ocr' => 'sceneOcr',
    'tts' => 'sceneTts',
    _ => 'sceneUnknown',
  };
  return _CreditRecord(
    icon: icon,
    title: showUsage ? creditLabel(context, scene) : statusLabel,
    model: item.model,
    time: item.time,
    status: statusLabel,
    statusColor: statusColor,
    amount: amount,
    amountColor: item.kind == 'GRANT' ? colors.success : colors.primary,
    usage: showUsage ? item.usage : null,
    details: [
      if (showUsage) _TokenCounts(usage: item.usage),
      if (item.requestId != null ||
          item.priceVersion != null ||
          item.unitInput != null ||
          item.unitCached != null ||
          item.unitOutput != null ||
          item.markup != null ||
          item.debits.any((debit) => debit.amount != null))
        CreditLedgerDetails(
          entry: item,
          textStyle: theme.textStyle.caption
              .standard(color: colors.secondary)
              .copyWith(height: 1.55),
        ),
      if (item.kind == 'GRANT')
        if (item.expires case final expiry?)
          Text(
            creditLabel(context, 'expiry', [_date(context, expiry)]),
            style: theme.textStyle.caption.standard(color: colors.secondary),
          ),
    ],
  );
}

Widget _agentRow(BuildContext context, AgentCreditCall call) => _CreditRecord(
  icon: Icons.auto_awesome_outlined,
  title: creditLabel(context, 'sceneAgent'),
  model: call.model,
  time: call.time,
  status: creditLabel(context, 'shadow'),
  amount: call.estimate ?? creditLabel(context, 'noEstimate'),
  usage: call.usage,
  details: [_TokenCounts(usage: call.usage)],
);

class _CreditRecord extends StatelessWidget {
  const _CreditRecord({
    required this.icon,
    required this.title,
    required this.time,
    this.model,
    this.status,
    this.statusColor,
    this.amount,
    this.amountColor,
    this.usage,
    this.details = const [],
  });

  final IconData icon;
  final String title;
  final DateTime? time;
  final String? model;
  final String? status;
  final Color? statusColor;
  final String? amount;
  final Color? amountColor;
  final CreditTokenUsage? usage;
  final List<Widget> details;

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final colors = theme.textColorScheme;
    final caption = theme.textStyle.caption.standard(color: colors.secondary);
    final counts = usage;
    final summary = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 3,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textStyle.body.enhanced(color: colors.primary),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 2,
                children: [
                  if (model case final name?) Text(name, style: caption),
                  Text(
                    time == null
                        ? creditLabel(context, 'unknownTime')
                        : _date(context, time!),
                    style: caption,
                  ),
                  if (status != null && status != title)
                    Text(status!, style: caption.copyWith(color: statusColor)),
                  if ((counts?.input, counts?.output) case (
                    final int input,
                    final int output,
                  ))
                    Text(
                      creditLabel(context, 'tokensTotal', [
                        NumberFormat.decimalPattern(
                          context.locale.toString(),
                        ).format(input + output),
                      ]),
                      style: caption,
                    ),
                ],
              ),
            ],
          ),
        ),
        if (amount != null) ...[
          const SizedBox(width: 8),
          Flexible(
            child: Align(
              alignment: AlignmentDirectional.topEnd,
              child: Text(
                amount!,
                textAlign: TextAlign.end,
                style: theme.textStyle.body
                    .enhanced(color: amountColor ?? colors.primary)
                    .copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
              ),
            ),
          ),
        ],
      ],
    );
    if (details.isNotEmpty) {
      return _CreditExpansion(title: summary, icon: icon, children: details);
    }
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 48, 12),
      child: Row(
        children: [
          Icon(icon, size: 18, color: colors.secondary),
          const SizedBox(width: 12),
          Expanded(child: summary),
        ],
      ),
    );
  }
}

class _TokenCounts extends StatelessWidget {
  const _TokenCounts({required this.usage});

  final CreditTokenUsage usage;

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final style = theme.textStyle.caption.standard(
      color: theme.textColorScheme.secondary,
    );
    final labels = creditTokenLabels(context, usage);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Wrap(
        spacing: 12,
        runSpacing: 3,
        children: [
          if (labels.isEmpty)
            Text(creditLabel(context, 'usageUnavailable'), style: style),
          for (final label in labels) Text(label, style: style),
          if (usage.input != null && usage.cached == null)
            Text(creditLabel(context, 'cacheUnavailable'), style: style),
        ],
      ),
    );
  }
}

class _CreditExpansion extends StatelessWidget {
  const _CreditExpansion({
    required this.title,
    required this.icon,
    required this.children,
  });

  final Widget title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    final colors = theme.textColorScheme;
    return ListTileTheme(
      data: ListTileThemeData(
        minLeadingWidth: 18,
        minVerticalPadding: 12,
        horizontalTitleGap: 12,
        titleTextStyle: theme.textStyle.body.enhanced(color: colors.primary),
      ),
      child: ExpansionTile(
        title: title,
        leading: Icon(icon, size: 18, color: colors.secondary),
        iconColor: colors.secondary,
        collapsedIconColor: colors.secondary,
        textColor: colors.primary,
        collapsedTextColor: colors.primary,
        backgroundColor: theme.surfaceContainerColorScheme.layer01,
        shape: const Border(),
        collapsedShape: const Border(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16),
        childrenPadding: const EdgeInsetsDirectional.fromSTEB(46, 0, 16, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        expandedAlignment: AlignmentDirectional.centerStart.resolve(
          Directionality.of(context),
        ),
        children: children,
      ),
    );
  }
}

class _CreditLoading extends StatelessWidget {
  const _CreditLoading();

  @override
  Widget build(BuildContext context) => const Center(
    child: Padding(
      padding: EdgeInsets.all(16),
      child: SizedBox.square(
        dimension: 18,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    ),
  );
}

class _CreditNotice extends StatelessWidget {
  const _CreditNotice({required this.label, this.action});

  final String label;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            label,
            style: theme.textStyle.body.standard(
              color: theme.textColorScheme.secondary,
            ),
          ),
          if (action != null) action!,
        ],
      ),
    );
  }
}

class _CreditPanel extends StatelessWidget {
  const _CreditPanel({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    return SizedBox(
      width: double.infinity,
      child: Material(
        color: theme.backgroundColorScheme.primary,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: theme.borderColorScheme.primary),
          borderRadius: BorderRadius.circular(12),
        ),
        child: child,
      ),
    );
  }
}
