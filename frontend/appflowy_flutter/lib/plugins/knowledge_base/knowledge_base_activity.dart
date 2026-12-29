import 'dart:math' as math;

import 'package:appflowy/shared/af_icon_button.dart';
import 'package:flutter/material.dart';

import 'knowledge_base_service.dart';
import 'knowledge_base_style.dart';

class KnowledgeBaseActivity extends StatefulWidget {
  const KnowledgeBaseActivity({
    super.key,
    required this.load,
    required this.onClose,
  });
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>) load;
  final VoidCallback onClose;

  @override
  State<KnowledgeBaseActivity> createState() => _KnowledgeBaseActivityState();
}

class _KnowledgeBaseActivityState extends State<KnowledgeBaseActivity> {
  static const _actions = {
    'kb.created': ('创建知识库', 'Knowledge base created'),
    'kb.updated': ('更新知识库', 'Knowledge base updated'),
    'kb.deleted': ('删除知识库', 'Knowledge base deleted'),
    'kb.duplicated': ('复制知识库', 'Knowledge base duplicated'),
    'kb.clone_started': ('开始克隆', 'Clone started'),
    'kb.clone_completed': ('完成克隆', 'Clone completed'),
    'kb.clone_failed': ('克隆失败', 'Clone failed'),
    'knowledge.created': ('添加知识', 'Knowledge added'),
    'knowledge.updated': ('更新知识', 'Knowledge updated'),
    'knowledge.deleted': ('删除知识', 'Knowledge deleted'),
    'knowledge.batch_deleted': ('批量删除知识', 'Knowledge batch deleted'),
    'knowledge.reparse_started': ('开始重新解析', 'Reparse started'),
    'knowledge.parse_canceled': ('取消解析', 'Parsing canceled'),
    'knowledge.move_started': ('开始移动知识', 'Knowledge move started'),
    'knowledge.move_completed': ('完成移动知识', 'Knowledge move completed'),
    'knowledge.move_failed': ('移动知识失败', 'Knowledge move failed'),
    'tag.created': ('创建标签', 'Tag created'),
    'tag.updated': ('更新标签', 'Tag updated'),
    'tag.deleted': ('删除标签', 'Tag deleted'),
    'datasource.created': ('创建数据源', 'Data source created'),
    'datasource.updated': ('更新数据源', 'Data source updated'),
    'datasource.deleted': ('删除数据源', 'Data source deleted'),
    'datasource.sync_started': ('开始同步数据源', 'Data source sync started'),
    'datasource.sync_completed': ('数据源同步完成', 'Data source sync completed'),
    'datasource.sync_failed': ('数据源同步失败', 'Data source sync failed'),
    'datasource.paused': ('暂停数据源', 'Data source paused'),
    'datasource.resumed': ('恢复数据源', 'Data source resumed'),
    'kb.share_added': ('添加共享', 'Share added'),
    'kb.share_permission_changed': ('修改共享权限', 'Share permission changed'),
    'kb.share_removed': ('移除共享', 'Share removed'),
    'wiki.content_changed': ('更新 Wiki 内容', 'Wiki content changed'),
    'faq.import_started': ('开始导入 FAQ', 'FAQ import started'),
    'faq.import_completed': ('完成导入 FAQ', 'FAQ import completed'),
    'faq.import_failed': ('导入 FAQ 失败', 'FAQ import failed'),
  };
  static const _outcomes = {
    'accepted': ('已受理', 'Accepted'),
    'success': ('成功', 'Success'),
    'failed': ('失败', 'Failed'),
    'partial': ('部分成功', 'Partial'),
    'canceled': ('已取消', 'Canceled'),
    'denied': ('已拒绝', 'Denied'),
  };
  static const _targets = {
    'knowledge_base': ('知识库', 'Knowledge base'),
    'knowledge': ('文档', 'Document'),
    'data_source': ('数据源', 'Data source'),
    'knowledge_tag': ('标签', 'Tag'),
    'knowledge_move': ('知识移动', 'Document move'),
    'faq_entry': ('FAQ 条目', 'FAQ entry'),
    'wiki': ('Wiki', 'Wiki'),
    'knowledge_base_share': ('知识库共享', 'Knowledge base share'),
    'wiki_page': ('Wiki 页面', 'Wiki page'),
  };
  final _rows = <Map<String, dynamic>>[];
  String _action = '', _outcome = '';
  int _cursor = 0;
  bool _busy = false;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  String t(String zh, String en) => kbText(context, zh, en);
  String _label(Map<String, (String, String)> labels, String key) {
    final pair = labels[key];
    return pair == null ? (key.isEmpty ? '—' : key) : t(pair.$1, pair.$2);
  }

  Future<void> _load({bool more = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      if (!more) {
        _cursor = 0;
        _rows.clear();
      }
    });
    try {
      final result = await widget.load({
        if (more) 'after_id': _cursor,
        if (_action.isNotEmpty) 'action': _action,
        if (_outcome.isNotEmpty) 'outcome': _outcome,
      });
      if (!mounted) return;
      _rows.addAll((result['events'] as List).cast<Map<String, dynamic>>());
      _cursor = result['next_cursor'] as int? ?? 0;
    } catch (e) {
      _error = e;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _filter(
    String title,
    String allLabel,
    String selected,
    Map<String, (String, String)> options,
    ValueChanged<String> select,
  ) {
    final style = KnowledgeBaseStyle.of(context);
    final menuText = style.body.copyWith(fontSize: 14, height: 1.4);
    final labels = {
      '': allLabel,
      for (final key in options.keys) key: _label(options, key),
    };
    return Theme(
      data: Theme.of(context).copyWith(
        hoverColor: style.fill,
        focusColor: style.border,
      ),
      child: AFPopupMenuButton<String>(
        tooltip: title,
        enabled: !_busy,
        position: PopupMenuPosition.under,
        offset: const Offset(0, 14),
        constraints: const BoxConstraints(
          minWidth: 204,
          maxWidth: 204,
          maxHeight: 264,
        ),
        menuPadding: const EdgeInsets.all(6),
        color: style.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 4,
        shadowColor: Colors.black26,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: style.border),
        ),
        clipBehavior: Clip.antiAlias,
        itemBuilder: (_) => [
          for (final entry in labels.entries)
            PopupMenuItem(
              value: entry.key,
              height: 36,
              padding: EdgeInsets.zero,
              child: Semantics(
                selected: entry.key == selected,
                child: Ink(
                  decoration: BoxDecoration(
                    color: entry.key == selected ? style.fill : null,
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Container(
                    alignment: AlignmentDirectional.centerStart,
                    constraints: const BoxConstraints(minHeight: 36),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text(entry.value, style: menuText),
                  ),
                ),
              ),
            ),
        ],
        onSelected: (key) {
          select(key);
          _load();
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: Text(title)),
            const SizedBox(width: 4),
            Icon(
              Icons.filter_alt_outlined,
              size: 16,
              color: selected.isEmpty ? style.muted : style.accent,
            ),
          ],
        ),
      ),
    );
  }

  Widget _line(List<Widget> cells) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        child: Row(
          children: [
            for (final (index, cell) in cells.indexed)
              Expanded(
                flex: const [14, 20, 40, 16, 11][index],
                child: Align(alignment: Alignment.centerLeft, child: cell),
              ),
          ],
        ),
      );

  Widget _badge(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .08),
          borderRadius: BorderRadius.circular(5),
        ),
        child: Text(text, style: TextStyle(color: color, fontSize: 12)),
      );

  Widget _record(Map<String, dynamic> row) {
    final stamp =
        DateTime.tryParse(row['created_at'] as String? ?? '')?.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    final actor = row['actor_user_id'] as String?;
    final actorName = (row['actor_name'] as String?)?.trim();
    final outcome = row['outcome'] as String? ?? '';
    final style = KnowledgeBaseStyle.of(context);
    final count = row['item_count'];
    return _line([
      Text(
        stamp == null
            ? '—'
            : '${stamp.year}/${two(stamp.month)}/${two(stamp.day)}\n${two(stamp.hour)}:${two(stamp.minute)}:${two(stamp.second)}',
        style: const TextStyle(fontSize: 12),
      ),
      _badge(_label(_actions, row['action'] as String? ?? ''), style.accent),
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            row['target_name'] as String? ??
                _label(_targets, row['target_type'] as String? ?? ''),
          ),
          if (count != null)
            Text(t('共 $count 项', '$count items'), style: style.caption),
        ],
      ),
      Text(
        actorName != null && actorName.isNotEmpty
            ? actorName
            : actor == ''
                ? t('系统触发', 'System')
                : actor == null
                    ? '—'
                    : t('未知用户', 'Unknown user'),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      _badge(
        _label(_outcomes, outcome),
        ['failed', 'denied'].contains(outcome)
            ? Theme.of(context).colorScheme.error
            : style.accent,
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 18, 28, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    t('活动记录', 'Activity log'),
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  AFIconButton(
                    tooltip: t('刷新', 'Refresh'),
                    icon: const Icon(Icons.refresh, size: 17),
                    onPressed: _busy ? null : _load,
                  ),
                ],
              ),
              Text(
                t(
                  '查看这个知识库的重要变更与后台任务记录。记录默认遵循审计日志保留策略。',
                  'View changes and background tasks for this knowledge base. Audit log retention applies.',
                ),
                style: style.caption,
              ),
              if (_action.isNotEmpty || _outcome.isNotEmpty)
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: [
                    if (_action.isNotEmpty) Text(_label(_actions, _action)),
                    if (_outcome.isNotEmpty) Text(_label(_outcomes, _outcome)),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () {
                              _action = '';
                              _outcome = '';
                              _load();
                            },
                      child: Text(t('清除筛选', 'Clear filters')),
                    ),
                  ],
                ),
            ],
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: LayoutBuilder(
              builder: (_, box) => SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: math.max(640.0, box.maxWidth),
                  child: Container(
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      border: Border.all(color: style.border),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Column(
                      children: [
                        ColoredBox(
                          color: style.fill,
                          child: _line([
                            Text(t('时间', 'Time')),
                            _filter(
                              t('操作', 'Action'),
                              t('全部操作', 'All actions'),
                              _action,
                              _actions,
                              (key) => _action = key,
                            ),
                            Text(t('对象', 'Object')),
                            Text(t('发起人', 'Initiator')),
                            _filter(
                              t('结果', 'Result'),
                              t('全部结果', 'All results'),
                              _outcome,
                              _outcomes,
                              (key) => _outcome = key,
                            ),
                          ]),
                        ),
                        if (_busy) const LinearProgressIndicator(),
                        Expanded(
                          child: ListView.builder(
                            itemCount: _rows.length + 1,
                            itemBuilder: (_, i) {
                              if (i < _rows.length) {
                                return Column(
                                  children: [
                                    _record(_rows[i]),
                                    Divider(
                                      height: 1,
                                      color: style.border,
                                    ),
                                  ],
                                );
                              }
                              if (_busy) return const SizedBox.shrink();
                              if (_error != null) {
                                return Column(
                                  children: [
                                    Text(kbError(context, _error)),
                                    TextButton(
                                      onPressed: () => _load(more: _cursor > 0),
                                      child: Text(t('重试', 'Retry')),
                                    ),
                                  ],
                                );
                              }
                              if (_cursor > 0) {
                                return TextButton(
                                  onPressed: () => _load(more: true),
                                  child: Text(t('加载更多', 'Load more')),
                                );
                              }
                              if (_rows.isEmpty) {
                                return Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Center(
                                    child: Text(
                                      t(
                                        '暂无匹配的活动记录',
                                        'No matching activity records',
                                      ),
                                    ),
                                  ),
                                );
                              }
                              return const SizedBox.shrink();
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          child: Row(
            children: [
              Icon(Icons.info, size: 16, color: style.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  t(
                    '此页的更改即时生效，无需保存',
                    'Changes on this page take effect immediately.',
                  ),
                  style: style.caption,
                ),
              ),
              OutlinedButton(
                onPressed: widget.onClose,
                child: Text(t('关闭', 'Close')),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
