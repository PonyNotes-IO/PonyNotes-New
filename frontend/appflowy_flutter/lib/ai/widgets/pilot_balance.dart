import 'package:appflowy/ai/service/pilot_receipt.dart';
import 'package:appflowy/features/agent/application/agent_internal_service.dart';
import 'package:appflowy/features/workspace/logic/workspace_bloc.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

class PilotBalance extends StatefulWidget {
  const PilotBalance({
    super.key,
    this.model,
    this.service,
    this.account = false,
    this.fallback = const SizedBox.shrink(),
  });
  final String? model;
  final AgentInternalService? service;
  final bool account;
  final Widget fallback;
  @override
  State<PilotBalance> createState() => _PilotBalanceState();
}

class _PilotBalanceState extends State<PilotBalance> {
  late final _api = widget.service ?? AgentInternalService();
  String? _workspace;
  String? _identity;
  int _revision = 0;
  Map<String, dynamic>? _data;

  @override
  void initState() {
    super.initState();
    pilotBalanceRevision.addListener(_load);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = context.watch<UserWorkspaceBloc?>()?.state;
    final workspace =
        widget.account ? null : state?.currentWorkspace?.workspaceId;
    final identity = '${state?.userProfile.id}|$workspace';
    if (_identity == identity) return;
    _identity = identity;
    _workspace = workspace;
    _data = null;
    _load();
  }

  Future<void> _load() async {
    if (!pilotDesktop) return;
    final revision = ++_revision;
    try {
      final data = await _api.pilotBalance(workspace: _workspace);
      if (mounted && revision == _revision) setState(() => _data = data);
    } catch (_) {
      // Older servers have no pilot endpoints.
      if (mounted && revision == _revision && _data != null) {
        setState(() => _data = null);
      }
    }
  }

  @override
  void dispose() {
    pilotBalanceRevision.removeListener(_load);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    if (data == null ||
        data['available'] == null ||
        (!widget.account && !pilotCovers(data, widget.model))) {
      return widget.fallback;
    }
    return TextButton(
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        padding: const EdgeInsets.symmetric(horizontal: 6),
      ),
      onPressed: () async {
        await showDialog<void>(
          context: context,
          builder: (_) => _Ledger(api: _api, data: data),
        );
        if (mounted) await _load();
      },
      child: Text(
        widget.account
            ? 'AI 测试积分   ${data['available']}  ·  查看明细'
            : '${data['available']} 测试积分',
        style: TextStyle(fontSize: widget.account ? 14 : 12),
      ),
    );
  }
}

class _Ledger extends StatefulWidget {
  const _Ledger({required this.api, required this.data});
  final AgentInternalService api;
  final Map<String, dynamic> data;

  @override
  State<_Ledger> createState() => _LedgerState();
}

class _LedgerState extends State<_Ledger> {
  final _items = <Map>[];
  bool _loading = false;
  bool _more = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final page = await widget.api.pilotLedger(
        cursor: _items.isEmpty ? null : _items.last['id'] as int,
      );
      final items = (page['items'] as List).whereType<Map>();
      _items.addAll(items);
      _more = items.length == 40;
    } catch (_) {
      _failed = true;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _time(dynamic value) {
    final date = DateTime.tryParse('$value')?.toLocal();
    return date?.toString().substring(0, 16) ?? '';
  }

  String _title(Map item) {
    if (item['kind'] == 'GRANT') return '内测赠送   +${item['amount']}';
    if (item['kind'] == 'EXPIRE') return '积分到期   −${item['amount']}';
    return pilotReceiptLabel(
          {'status': item['status'], 'credits': item['total']},
        ) ??
        '待核对';
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    return AlertDialog(
      title: const Text('AI 测试积分'),
      content: SizedBox(
        width: 470,
        height: 440,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('可用 ${data['available']}     冻结 ${data['frozen']}'),
            if (data['expires_at'] != null)
              Text('最近到期  ${_time(data['expires_at'])}'),
            const SizedBox(height: 8),
            for (final p in (data['offers'] as List? ?? []).whereType<Map>())
              Text(
                "${p['model']} · 每百万 Token 输入 ${p['input']} 元，缓存 ${p['cached']} 元，输出 ${p['output']} 元。每元 ${(num.tryParse('${p['markup']}') ?? 0) * 20} 积分。",
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const Divider(),
            Expanded(
              child: ListView.builder(
                itemCount: _items.length + 1,
                itemBuilder: (_, i) {
                  if (i == _items.length) {
                    if (_loading) {
                      return const Center(child: LinearProgressIndicator());
                    }
                    if (_failed || _more) {
                      return TextButton(
                        onPressed: _load,
                        child: Text(_failed ? '读取失败，点此重试' : '加载更多'),
                      );
                    }
                    return _items.isEmpty
                        ? const Text('暂无明细')
                        : const SizedBox.shrink();
                  }
                  final item = _items[i];
                  final u = item['usage'];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(_title(item)),
                    subtitle: Text(
                      [
                        "${_time(item['time'])}  ${item['model'] ?? ''}",
                        if (u is Map)
                          "普通输入 ${(u['input'] as int) - (u['cached'] as int)} · 缓存 ${u['cached']} · 输出 ${u['output']}",
                        if (item['unit_input'] != null)
                          "单价（元/百万） ${item['unit_input']} / ${item['unit_cached']} / ${item['unit_output']}   K = ${item['markup']}",
                        for (final d
                            in (item['debits'] as List? ?? []).whereType<Map>())
                          "${d['source'] == 'PILOT' ? '内测赠送' : '测试余额'} −${d['amount']}（${_time(d['expires_at'])} 到期）",
                        if (item['kind'] == 'GRANT')
                          "有效期至 ${_time(item['expires_at'])}",
                      ].join('\n'),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
