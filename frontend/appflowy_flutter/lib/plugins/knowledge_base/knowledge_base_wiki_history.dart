import 'dart:math' as math;

import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_style.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:diffutil_dart/diffutil.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

enum _View { changes, compare, original }

class KnowledgeBaseWikiHistory extends StatefulWidget {
  const KnowledgeBaseWikiHistory({
    super.key,
    required this.page,
    required this.history,
    required this.canWrite,
    required this.loadRevision,
    required this.revert,
  });

  final Map<String, dynamic> page;
  final Future<Map<String, dynamic>> history;
  final bool canWrite;
  final Future<Map<String, dynamic>> Function(String pageId, int version)
      loadRevision;
  final Future<void> Function(String pageId, int version, int latest) revert;

  @override
  State<KnowledgeBaseWikiHistory> createState() => _WikiHistoryState();
}

class _WikiHistoryState extends State<KnowledgeBaseWikiHistory> {
  int? _selection;
  _View _view = _View.changes;
  final _requests = <int, Future<Map<String, dynamic>>>{};
  bool _restoring = false;

  Future<void> _restore(String id, int version, int latest) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(kbText(dialog, '回滚到 V$version？', 'Restore V$version?')),
        content: Text(
          kbText(
            dialog,
            '回滚会生成一个新版本，当前版本会保留在历史记录中。',
            'Restoring creates a new version and keeps the current one in history.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(kbText(dialog, '取消', 'Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(kbText(dialog, '确认回滚', 'Restore')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _restoring = true);
    try {
      await widget.revert(id, version, latest);
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) {
        setState(() => _restoring = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(kbError(context, error))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    final size = MediaQuery.sizeOf(context);
    final title = kbText(context, '版本历史', 'Version history');
    return Dialog(
      backgroundColor: style.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 2,
      insetPadding: const EdgeInsets.all(12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: math.min(size.width * (size.width < 700 ? 1 : .87), 1180),
        height: math.min(size.height * .825, 800),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
          child: Column(
            children: [
              SizedBox(
                height: 76,
                child: Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: style.accent.withValues(alpha: .08),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(Icons.history, color: style.accent, size: 24),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        '$title · ${widget.page['title']}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style:
                            style.title.copyWith(fontWeight: FontWeight.w600),
                      ),
                    ),
                    AFIconButton(
                      tooltip: kbText(context, '关闭', 'Close'),
                      onPressed: () => Navigator.pop(context),
                      icon: Icon(Icons.close, size: 18, color: style.muted),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: style.border),
              Expanded(
                child: FutureBuilder<Map<String, dynamic>>(
                  future: widget.history,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return Center(
                        child: Text(kbError(context, snapshot.error)),
                      );
                    }
                    final data = snapshot.data;
                    if (data == null) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (data['status'] == 'awaiting_sync') {
                      return Center(
                        child:
                            Text(kbText(context, '等待知识库同步', 'Awaiting sync')),
                      );
                    }
                    final latest = data['version'];
                    if (latest is! int || latest < 1) {
                      return Center(
                        child:
                            Text(kbText(context, '暂无版本记录', 'No versions yet')),
                      );
                    }
                    return _versions(style, data, latest);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _versions(
    KnowledgeBaseStyle style,
    Map<String, dynamic> data,
    int latest,
  ) {
    final versions = <int, Map<String, dynamic>>{};
    for (final item in (data['revisions'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()) {
      final v = item['version'];
      if (v is int && v > 0 && v < latest) versions[v] = item;
    }
    versions[latest] = {
      if (widget.page['version'] == latest) ...widget.page,
      ...data,
    };
    final numbers = versions.keys.toList()..sort((a, b) => b.compareTo(a));
    final selected = _selection ?? latest;
    final pageId = data['page_id'] as String?;
    final needed = {
      selected,
      if (_view == _View.changes) selected - 1,
    }.where((v) => versions[v]?['snapshot_available'] == true && v < latest);
    final details = pageId == null || needed.isEmpty
        ? _details(style, versions, selected, latest, pageId)
        : FutureBuilder<List<Map<String, dynamic>>>(
            key: ValueKey((selected, _view)),
            future: Future.wait([
              for (final v in needed)
                _requests.putIfAbsent(v, () => widget.loadRevision(pageId, v)),
            ]),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(kbError(context, snapshot.error)),
                      TextButton(
                        onPressed: () => setState(() {
                          for (final v in needed) {
                            _requests.remove(v);
                          }
                        }),
                        child: Text(kbText(context, '重试', 'Retry')),
                      ),
                    ],
                  ),
                );
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final loaded = {...versions};
              for (final row in snapshot.data!) {
                final v = row['version'] as int;
                loaded[v] = {...?versions[v], ...row};
              }
              return _details(style, loaded, selected, latest, pageId);
            },
          );
    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxWidth < 700;
        final list = ListView.separated(
          primary: false,
          scrollDirection: compact ? Axis.horizontal : Axis.vertical,
          padding: compact
              ? const EdgeInsets.symmetric(vertical: 6)
              : const EdgeInsets.fromLTRB(0, 18, 16, 8),
          itemCount: numbers.length,
          separatorBuilder: (_, __) => const SizedBox(width: 6, height: 6),
          itemBuilder: (context, i) {
            final number = numbers[i];
            return _versionTile(
              style,
              versions[number]!,
              number,
              selected,
              latest,
              compact,
            );
          },
        );
        if (compact) {
          return Column(
            children: [
              SizedBox(height: 80, child: list),
              Divider(height: 1, color: style.border),
              Expanded(child: details),
            ],
          );
        }
        return Row(
          children: [
            SizedBox(
              width: (box.maxWidth * .19).clamp(165, 212).toDouble(),
              child: list,
            ),
            VerticalDivider(width: 1, color: style.border),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 18),
                child: details,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _versionTile(
    KnowledgeBaseStyle style,
    Map<String, dynamic> row,
    int v,
    int selected,
    int latest,
    bool compact,
  ) {
    final date = DateTime.tryParse(row['updated_at'] as String? ?? '');
    final source = switch (row['edit_source']) {
      'user' => kbText(context, '手动编辑', 'Manual edit'),
      'pipeline' => kbText(context, '自动生成', 'Generated'),
      'agent' => kbText(context, '智能体编辑', 'Agent edit'),
      'revert' => kbText(context, '版本回滚', 'Version restored'),
      _ => '',
    };
    return Material(
      color: v == selected ? style.fill : style.surface,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: () => setState(() {
          _selection = v;
          _view = _View.changes;
        }),
        child: SizedBox(
          width: compact ? 160 : null,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      'V$v',
                      style: style.body.copyWith(
                        fontWeight: FontWeight.w600,
                        color: v == selected ? style.accent : style.primary,
                      ),
                    ),
                    if (v == latest)
                      Text(
                        kbText(
                          context,
                          '当前版本',
                          'Current',
                        ),
                        style: style.caption.copyWith(
                          color: v == selected ? style.accent : style.muted,
                        ),
                      ),
                  ],
                ),
                if (source.isNotEmpty || date != null)
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          source,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: style.caption,
                        ),
                      ),
                      if (date != null)
                        Text(
                          DateFormat('M/d HH:mm').format(date.toLocal()),
                          style: style.caption,
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _details(
    KnowledgeBaseStyle style,
    Map<int, Map<String, dynamic>> versions,
    int v,
    int latest,
    String? pageId,
  ) {
    final old = v != latest;
    final compare = _view == _View.compare;
    final original = _view == _View.original;
    final from = compare ? v : v - 1;
    final to = compare ? latest : v;
    final heading = original || from == 0 ? 'V$to' : 'V$from  →  V$to';
    final description = original
        ? kbText(context, '此版本的原文', 'Page at this version')
        : compare
            ? kbText(
                context,
                '此版本与当前版本的差异',
                'Changes through the current version',
              )
            : from == 0
                ? kbText(context, '初始版本', 'Initial version')
                : kbText(
                    context,
                    '上一版到此版本的更新',
                    'Changes since the previous version',
                  );
    final header = Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                heading,
                style: style.body.copyWith(fontWeight: FontWeight.w600),
              ),
              Text(description, style: style.caption),
            ],
          ),
          if (old)
            Wrap(
              spacing: 12,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  decoration: BoxDecoration(
                    color: style.fill,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  padding: const EdgeInsets.all(3),
                  child: Wrap(
                    children: [
                      for (final (mode, label) in [
                        (_View.changes, kbText(context, '版本变更', 'Changes')),
                        (
                          _View.compare,
                          kbText(context, '对比当前', 'Compare to current')
                        ),
                        (
                          _View.original,
                          kbText(context, '查看原文', 'View original')
                        ),
                      ])
                        Material(
                          color: _view == mode ? style.surface : style.fill,
                          borderRadius: BorderRadius.circular(5),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(5),
                            onTap: () => setState(() => _view = mode),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              child: Text(
                                label,
                                style: style.label.copyWith(
                                  color: _view == mode
                                      ? style.accent
                                      : style.secondary,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (widget.canWrite)
                  TextButton.icon(
                    onPressed: !_restoring &&
                            pageId != null &&
                            versions[v]?['snapshot_available'] == true
                        ? () => _restore(pageId, v, latest)
                        : null,
                    style: TextButton.styleFrom(
                      foregroundColor: style.isDark
                          ? Colors.pink.shade200
                          : Colors.pink.shade400,
                    ),
                    icon: const Icon(Icons.undo, size: 16),
                    label:
                        Text(kbText(context, '回滚到此版本', 'Restore this version')),
                  ),
              ],
            ),
        ],
      ),
    );
    final target = versions[to]!;
    final base = versions[from];
    final sections = <Widget>[];
    var missing = false;
    for (final (key, label) in [
      ('title', kbText(context, '标题', 'Title')),
      ('summary', kbText(context, '摘要', 'Summary')),
      ('content', kbText(context, '正文', 'Content')),
    ]) {
      final after = target[key];
      final before = from == 0 ? '' : base?[key];
      if (after is! String ||
          (!original && before is! String) ||
          (key == 'content' &&
              (target['truncated'] == true ||
                  (!original && base?['truncated'] == true)))) {
        missing = true;
        continue;
      }
      if (original ? after.isEmpty : before == after) continue;
      sections.add(
        _section(
          style,
          label,
          original ? [('', after)] : _changes(before as String, after),
        ),
      );
    }
    if (missing || sections.isEmpty) {
      final unavailable = target['snapshot_available'] == false ||
          (!original && base?['snapshot_available'] == false);
      final message = unavailable
          ? kbText(
              context,
              '无法核验此版本的来源访问权限，仅显示版本记录。',
              'Only version metadata is available for this snapshot.',
            )
          : missing
              ? kbText(
                  context,
                  '此版本缺少完整快照，部分内容无法显示。',
                  'Some content is unavailable because the full snapshot is missing.',
                )
              : original
                  ? kbText(context, '此版本没有正文', 'This version is empty')
                  : kbText(context, '内容无变更', 'No content changes');
      sections.insert(
        0,
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(message, style: style.label),
        ),
      );
      if (!old &&
          missing &&
          target['content'] is String &&
          target['content'] != '' &&
          base?['content'] == null) {
        sections.add(
          _section(
            style,
            kbText(context, '当前正文', 'Current content'),
            [('', target['content'] as String)],
          ),
        );
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        Divider(height: 1, color: style.border),
        Expanded(
          child: ListView(
            key: ValueKey((v, _view)),
            primary: false,
            padding: const EdgeInsets.fromLTRB(1, 16, 2, 3),
            children: sections,
          ),
        ),
      ],
    );
  }

  Widget _section(
    KnowledgeBaseStyle style,
    String label,
    List<(String, String)> lines,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: style.label.copyWith(color: style.secondary)),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: style.surface,
              border: Border.all(color: style.border),
              borderRadius: BorderRadius.circular(10),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: .04),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (sign, text) in lines)
                  ColoredBox(
                    color: switch (sign) {
                      '+' => style.isDark
                          ? const Color(0xFF214334)
                          : const Color(0xFFE4EFE8),
                      '−' => style.isDark
                          ? const Color(0xFF503634)
                          : const Color(0xFFF4EAEA),
                      _ => Colors.transparent,
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        text,
                        style: style.body.copyWith(fontSize: 15, height: 1.45),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// Group adjacent lines so a long unchanged passage lays out as a single paragraph.
List<(String, String)> _changes(String before, String after) {
  List<String> lines(String value) =>
      value.isEmpty ? [] : value.replaceAll('\r\n', '\n').split('\n');
  final a = lines(before);
  final b = lines(after);
  final edits = calculateListDiff(
    a.indexed.toList(),
    b.indexed.toList(),
    detectMoves: false,
    equalityChecker: (x, y) => x.$2 == y.$2,
  ).getUpdatesWithData();
  final removed = <int>{};
  final added = <int>{};
  for (final edit in edits) {
    if (edit is DataRemove<(int, String)>) removed.add(edit.data.$1);
    if (edit is DataInsert<(int, String)>) added.add(edit.data.$1);
  }
  final groups = <(String, List<String>)>[];
  void append(String sign, String line) {
    if (groups.isEmpty || groups.last.$1 != sign) groups.add((sign, []));
    groups.last.$2.add(sign.isEmpty ? line : '$sign $line');
  }

  var i = 0;
  var j = 0;
  while (i < a.length || j < b.length) {
    if (removed.contains(i)) {
      append('−', a[i++]);
    } else if (added.contains(j)) {
      append('+', b[j++]);
    } else {
      append('', b[j++]);
      i++;
    }
  }
  return [for (final (sign, group) in groups) (sign, group.join('\n'))];
}
