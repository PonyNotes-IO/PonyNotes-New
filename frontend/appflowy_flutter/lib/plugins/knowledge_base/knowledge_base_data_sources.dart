import 'dart:async';

import 'package:appflowy/plugins/knowledge_base/knowledge_base_data_source_editor.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_style.dart';
import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

class KnowledgeBaseDataSources extends StatefulWidget {
  const KnowledgeBaseDataSources({
    super.key,
    required this.base,
    required this.service,
    required this.onClose,
    required this.onChanged,
    this.embedded = false,
  });

  final KnowledgeBase base;
  final KnowledgeBaseService service;
  final VoidCallback onClose;
  final VoidCallback onChanged;
  final bool embedded;

  @override
  State<KnowledgeBaseDataSources> createState() =>
      _KnowledgeBaseDataSourcesState();
}

class _KnowledgeBaseDataSourcesState extends State<KnowledgeBaseDataSources> {
  static const _providers = {
    'feishu': (
      '飞书',
      'Feishu',
      '同步飞书知识库中的文档、表格、文件',
      Icons.cloud,
      Color(0xFF14B8A6)
    ),
    'lark': (
      'Lark（飞书国际版）',
      'Lark',
      '同步 Lark 知识库中的文档、表格、文件',
      Icons.send_rounded,
      Color(0xFF557DF5)
    ),
    'feishu_drive': (
      '飞书云盘',
      'Feishu Drive',
      '同步飞书云盘文件夹中的文档、表格、文件',
      Icons.cloud,
      Color(0xFF14B8A6)
    ),
    'lark_drive': (
      'Lark 云盘',
      'Lark Drive',
      '同步 Lark 云盘文件夹中的文档、表格、文件',
      Icons.send_rounded,
      Color(0xFF557DF5)
    ),
    'notion': (
      'Notion',
      'Notion',
      '同步 Notion 中的页面和数据库',
      Icons.article_outlined,
      Color(0xFF383838)
    ),
    'confluence': (
      'Confluence',
      'Confluence',
      '将 Confluence 空间和页面同步为 Markdown',
      FontAwesomeIcons.confluence,
      Color(0xFF1868DB)
    ),
    'yuque': (
      '语雀',
      'Yuque',
      '同步语雀知识库中的文档',
      Icons.eco_rounded,
      Color(0xFF4CB571)
    ),
    'dingtalk': (
      '钉钉文档',
      'DingTalk',
      '同步钉钉知识库中的在线文档',
      Icons.bolt_rounded,
      Color(0xFF168BF0)
    ),
    'ima': (
      '腾讯 IMA',
      'Tencent IMA',
      '同步腾讯 IMA 知识库中的文档、笔记与文件',
      Icons.hub_rounded,
      Color(0xFF50BD45)
    ),
    'rss': (
      'RSS / Atom 订阅',
      'RSS / Atom',
      '同步 RSS / Atom 订阅源中的文章',
      Icons.rss_feed_rounded,
      Color(0xFFF28B37)
    ),
    'gitlab': (
      'GitLab',
      'GitLab',
      '同步 GitLab 项目中的文件',
      FontAwesomeIcons.gitlab,
      Color(0xFFEB6D35)
    ),
    'seafile': (
      'Seafile',
      'Seafile',
      '同步 Seafile 资料库中的目录与文件',
      Icons.cloud_sync_outlined,
      Color(0xFFF3AE25)
    ),
  };
  late Future<Map<String, dynamic>> _data = _load();
  Map<String, dynamic>? _definition;
  Map<String, dynamic>? _source;
  Timer? _poll;
  String? _busyId;
  static const _featured = ['feishu', 'notion', 'yuque', 'gitlab'];

  bool _routeCurrent = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.isCurrentOf(context) ?? true;
    final resumed = current && !_routeCurrent;
    _routeCurrent = current;
    if (resumed && _definition == null && _busyId == null) {
      _data = _load();
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<Map<String, dynamic>> _load() async {
    if (!widget.base.canManage) throw const KnowledgeBaseException(403);
    final results = await Future.wait([
      for (final operation in ['types', 'list'])
        widget.service.post(
          'data_source',
          {...widget.base.target, 'operation': operation},
        ),
    ]);
    if (mounted &&
        _routeCurrent &&
        _definition == null &&
        (results[1]['sources'] as List)
            .any((s) => s['latest_sync_log']?['status'] == 'running')) {
      _poll?.cancel();
      _poll = Timer(const Duration(seconds: 5), () {
        if (mounted &&
            _routeCurrent &&
            _definition == null &&
            _busyId == null) {
          _back();
        }
      });
    }
    return {...results[0], ...results[1]};
  }

  void _back() => setState(() {
        _definition = null;
        _source = null;
        _data = _load();
      });

  String _label(String type) {
    final provider = _providers[type];
    return provider == null ? type : kbText(context, provider.$1, provider.$2);
  }

  String t(String zh, String en) => kbText(context, zh, en);

  void _edit(Map<String, dynamic> definition, [Map<String, dynamic>? source]) {
    _poll?.cancel();
    setState(() {
      _definition = definition;
      _source = source;
    });
  }

  Future<void> _operate(Map<String, dynamic> source, String operation) async {
    if (_busyId != null) return;
    setState(() => _busyId = source['id'] as String);
    try {
      if (operation == 'delete') {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(t('断开连接？', 'Disconnect source?')),
            content: Text(
              t(
                '断开后，「${source['name']}」将停止同步到此知识库。',
                'This stops future syncs from ${source['name']} to this knowledge base.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(t('取消', 'Cancel')),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(t('断开连接', 'Disconnect')),
              ),
            ],
          ),
        );
        if (!mounted || confirmed != true) return;
      }
      await widget.service.post('data_source', {
        ...widget.base.target,
        'operation': operation,
        'source_id': source['id'],
      });
      if (mounted) widget.onChanged();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(kbError(context, error))));
      }
    } finally {
      if (mounted) {
        _busyId = null;
        _back();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    final inset = widget.embedded ? 32.0 : 20.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding:
              EdgeInsets.fromLTRB(inset, widget.embedded ? 26 : 12, inset, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  t('数据源管理', 'Data source management'),
                  style: style.title.copyWith(
                    fontSize: 21,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (!widget.embedded)
                IconButton(
                  tooltip: t('关闭数据源设置', 'Close data sources'),
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close, size: 18),
                ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(inset, 4, inset, 24),
          child: Text(
            t(
              '配置外部数据源，自动同步内容到知识库',
              'Configure external data sources to sync content to this knowledge base',
            ),
            style: style.label,
          ),
        ),
        Expanded(
          child: _definition != null
              ? KnowledgeBaseDataSourceEditor(
                  key: ValueKey((_source?['id'], _definition!['type'])),
                  base: widget.base,
                  service: widget.service,
                  definition: _definition!,
                  source: _source,
                  onBack: _back,
                  onChanged: widget.onChanged,
                )
              : FutureBuilder<Map<String, dynamic>>(
                  future: _data,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(20),
                              child: Text(kbError(context, snapshot.error)),
                            ),
                            TextButton(
                              onPressed: _back,
                              child: Text(t('重试', 'Retry')),
                            ),
                          ],
                        ),
                      );
                    }
                    if (!snapshot.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    return _settingsCards(
                      (snapshot.data!['types'] as List)
                          .cast<Map<String, dynamic>>(),
                      (snapshot.data!['sources'] as List)
                          .cast<Map<String, dynamic>>(),
                      inset,
                    );
                  },
                ),
        ),
        Divider(height: 1, color: style.border),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: inset, vertical: 12),
          child: Row(
            children: [
              Icon(Icons.info, size: 17, color: style.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  t(
                    '此页的更改即时生效，无需保存',
                    'Changes on this page take effect immediately.',
                  ),
                  style: style.label,
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  foregroundColor: style.primary,
                  side: BorderSide(color: style.border),
                  minimumSize: const Size(84, 34),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                onPressed: widget.onClose,
                child: Text(t('关闭', 'Close')),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _settingsCards(
    List<Map<String, dynamic>> types,
    List<Map<String, dynamic>> sources,
    double inset,
  ) {
    final definitions = {for (final d in types) d['type'] as String: d};
    final cards = <Widget>[];
    final more = <Map<String, dynamic>>[];
    for (final type in {
      ..._featured,
      ...definitions.keys,
      for (final s in sources) s['type'] as String,
    }) {
      final definition = definitions[type];
      final connections = sources.where((s) => s['type'] == type);
      for (final source in connections) {
        cards.add(_connectionCard(type, definition, source));
      }
      if (definition != null) {
        if (connections.isEmpty && _featured.contains(type)) {
          cards.add(_connectionCard(type, definition, null));
        } else {
          more.add(definition);
        }
      }
    }
    return ListView(
      padding: EdgeInsets.fromLTRB(inset, 8, inset, 20),
      children: [
        if (cards.isEmpty && more.isEmpty)
          Text(t('暂无可用数据源', 'No data source connectors are available.')),
        LayoutBuilder(
          builder: (_, box) => Wrap(
            spacing: 16,
            runSpacing: 16,
            children: [
              for (final card in cards)
                SizedBox(
                  width: box.maxWidth >= 620
                      ? (box.maxWidth - 16) / 2
                      : box.maxWidth,
                  child: card,
                ),
            ],
          ),
        ),
        if (more.isNotEmpty)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: PopupMenuButton<Map<String, dynamic>>(
              tooltip: t('添加其他连接', 'Add another connection'),
              icon: const Icon(Icons.add_link, size: 19),
              enabled: _busyId == null,
              onSelected: (definition) => _edit(definition),
              itemBuilder: (_) => [
                for (final d in more)
                  PopupMenuItem(
                    value: d,
                    child: Text(_label(d['type'] as String)),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _connectionCard(
    String type,
    Map<String, dynamic>? definition,
    Map<String, dynamic>? source,
  ) {
    final style = KnowledgeBaseStyle.of(context);
    final green =
        style.isDark ? const Color(0xFF88D9AE) : const Color(0xFF347650);
    final provider = _providers[type];
    final connected = source != null;
    final running = source?['latest_sync_log']?['status'] == 'running';
    final idle = _busyId == null && !running;
    final edit =
        definition != null && idle ? () => _edit(definition, source) : null;
    final description = definition?['description'] as String? ?? '';
    final logo = Theme.of(context).brightness == Brightness.dark ? '_dark' : '';
    Widget action(String label, IconData icon, VoidCallback? onTap) =>
        SizedBox.square(
          dimension: 30,
          child: IconButton(
            tooltip: label,
            icon: Icon(icon, size: 17),
            color: style.secondary,
            visualDensity: VisualDensity.compact,
            onPressed: onTap,
            padding: EdgeInsets.zero,
          ),
        );
    Widget pill(
      String label, {
      Color? tint,
      bool outlined = false,
      bool dot = false,
      String? result,
      Color? resultColor,
    }) =>
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: outlined
                ? style.surface
                : tint?.withValues(alpha: .12) ?? style.fill,
            border: outlined ? Border.all(color: style.border) : null,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Text.rich(
            TextSpan(
              text: '${dot ? '●  ' : ''}$label',
              children: [
                if (result != null)
                  TextSpan(text: result, style: TextStyle(color: resultColor)),
              ],
            ),
            style: style.caption.copyWith(color: tint ?? style.secondary),
          ),
        );
    final schedule = switch (source?['sync_schedule']) {
      null || '' => t('仅手动', 'Manual'),
      '0 0 * * * *' => t('每小时', 'Hourly'),
      '0 0 */6 * * *' => t('每6小时', 'Every 6 hours'),
      '0 0 */12 * * *' => t('每12小时', 'Every 12 hours'),
      final other => other.toString(),
    };
    final stamp =
        DateTime.tryParse(source?['last_sync_at'] as String? ?? '')?.toLocal();
    final result = switch (source?['latest_sync_log']?['status']) {
      'running' => t('同步中', 'Syncing'),
      'success' => t('成功', 'Success'),
      'failed' => t('失败', 'Failed'),
      'partial' => t('部分完成', 'Partially synced'),
      'canceled' => t('已取消', 'Canceled'),
      _ => stamp == null ? t('未同步', 'Never synced') : t('已同步', 'Synced'),
    };
    final local = MaterialLocalizations.of(context);
    final elapsed = stamp == null ? null : DateTime.now().difference(stamp);
    final justNow =
        elapsed != null && !elapsed.isNegative && elapsed.inMinutes == 0;
    final day = stamp == null
        ? ''
        : DateUtils.isSameDay(stamp, DateTime.now())
            ? t('今天', 'Today')
            : local.formatCompactDate(stamp);
    return Material(
      key: ValueKey(
        connected ? 'kb-source-${source['id']}' : 'kb-connect-$type',
      ),
      color: style.surface,
      elevation: 2,
      shadowColor: Colors.black.withValues(alpha: .12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: style.border),
      ),
      child: InkWell(
        onTap: edit,
        hoverColor: style.primary.withValues(alpha: .025),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (_featured.contains(type))
                    Image.asset(
                      'assets/images/icons/sync_$type$logo.png',
                      width: 54,
                      height: 54,
                    )
                  else
                    Icon(
                      provider?.$4 ?? Icons.input,
                      color: provider?.$5,
                      size: 36,
                    ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                connected &&
                                        source['name'] is String &&
                                        source['name'] != _label(type)
                                    ? "${_label(type)} · ${source['name']}"
                                    : _label(type),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: style.body
                                    .copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                            if (connected) ...[
                              action(
                                t('立即同步', 'Sync now'),
                                Icons.sync,
                                idle ? () => _operate(source, 'sync') : null,
                              ),
                              action(
                                t('编辑连接', 'Edit connection'),
                                Icons.edit_outlined,
                                edit,
                              ),
                              action(
                                t('断开连接', 'Disconnect'),
                                Icons.link_off,
                                idle ? () => _operate(source, 'delete') : null,
                              ),
                            ],
                          ],
                        ),
                        Text(
                          t(provider?.$3 ?? description, description),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: style.label.copyWith(fontSize: 13),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 6,
                runSpacing: 5,
                children: [
                  pill(
                    !connected
                        ? t('未连接', 'Not connected')
                        : source['status'] == 'paused'
                            ? t('已暂停', 'Paused')
                            : source['status'] == 'error'
                                ? t('连接异常', 'Connection error')
                                : t('已连接', 'Connected'),
                    dot: true,
                    tint: connected && source['status'] == 'active'
                        ? green
                        : null,
                  ),
                  if (connected)
                    pill(
                      justNow && !running
                          ? '$schedule · ${t('刚刚', 'Just now')} · '
                          : '$schedule · ',
                      result: result,
                      resultColor: switch (source['latest_sync_log']
                          ?['status']) {
                        'running' => style.accent,
                        'success' => green,
                        'failed' => Theme.of(context).colorScheme.error,
                        _ => null,
                      },
                    ),
                  if (stamp != null)
                    pill(
                      '${t('最近同步：', 'Last sync: ')}$day ${local.formatTimeOfDay(TimeOfDay.fromDateTime(stamp), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context) || Localizations.localeOf(context).languageCode == 'zh')}',
                      outlined: true,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
