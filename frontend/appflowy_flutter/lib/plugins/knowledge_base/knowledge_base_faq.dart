import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/workspace/presentation/home/home_stack.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flowy_infra/file_picker/file_picker_service.dart'
    show FilePickerService;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import 'knowledge_base_actions.dart';
import 'knowledge_base_contents.dart' show KnowledgeBaseSearchField;
import 'knowledge_base_cubit.dart';
import 'knowledge_base_service.dart';
import 'knowledge_base_settings.dart';
import 'knowledge_base_style.dart';

part 'knowledge_base_faq_dialogs.dart';

class KnowledgeBaseFaq extends StatefulWidget {
  const KnowledgeBaseFaq({super.key, required this.base});

  final KnowledgeBase base;

  @override
  State<KnowledgeBaseFaq> createState() => _KnowledgeBaseFaqState();
}

class _KnowledgeBaseFaqState extends State<KnowledgeBaseFaq> {
  KnowledgeBaseService get _service =>
      context.read<KnowledgeBaseCubit>().service;

  late Future<Map<String, dynamic>> _entries;
  Future<Map<String, dynamic>>? _detail;
  final Set<int> _checked = {};
  Timer? _debounce;
  int? _selected;
  int _page = 1;
  String _keyword = '';
  bool _batch = false;
  bool _busy = false;
  bool _savingEdit = false;

  bool get _canWrite => widget.base.canWrite && widget.base.ready;
  String _t(String zh, String en) => kbText(context, zh, en);

  @override
  void initState() {
    super.initState();
    _entries = _read('list', {'page': 1});
  }

  @override
  void didUpdateWidget(covariant KnowledgeBaseFaq oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.base.ready != widget.base.ready) _reload(firstPage: true);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<Map<String, dynamic>> _read(
    String operation, [
    Map<String, dynamic> params = const {},
  ]) =>
      _service.post(
        'faq_read',
        {...widget.base.target, 'operation': operation, ...params},
      );

  Future<Map<String, dynamic>> _write(
    String operation, [
    Map<String, dynamic> params = const {},
  ]) =>
      _service.post(
        'faq_write',
        {...widget.base.target, 'operation': operation, ...params},
      );

  void _reload({bool firstPage = false}) => setState(() {
        if (firstPage) _page = 1;
        _checked.clear();
        _entries = _read('list', {'page': _page, 'keyword': _keyword});
      });

  void _select(int? id) => setState(() {
        _selected = id;
        _detail = id == null ? null : _read('get', {'id': id});
      });

  void _notice(String text) => ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(text)),
      );

  Future<Map<String, dynamic>> _save(Map<String, dynamic> entry, [int? id]) =>
      _write(id == null ? 'create' : 'update', {
        if (id != null) 'id': id,
        'entry': entry,
      });

  Future<void> _add() async {
    final service = _service;
    final base = widget.base;
    final saved = await showDialog<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (context) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640, maxHeight: 740),
          child: _FaqEditor(
            read: _read,
            onSave: (entry) => service.post('faq_write', {
              ...base.target,
              'operation': 'create',
              'entry': entry,
            }),
            onSaved: (entry) => Navigator.pop(context, entry),
            onCancel: () => Navigator.pop(context),
          ),
        ),
      ),
    );
    if (saved != null && mounted) {
      _select(saved['id'] as int);
      _reload(firstPage: true);
    }
  }

  Future<void> _manage(String operation, List<int> ids) async {
    if (_busy || !_canWrite || _savingEdit || ids.isEmpty) return;
    setState(() => _busy = true);
    try {
      if (operation == 'delete') {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(_t('删除 FAQ 条目', 'Delete FAQ entries')),
            content: Text(
              _t(
                '确定删除选中的 ${ids.length} 条问答？',
                'Delete the ${ids.length} selected entries?',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(_t('取消', 'Cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(_t('删除', 'Delete')),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return;
      }
      final tag = operation == 'tag' ? await _pickTag(context, _read) : null;
      if (!mounted || operation == 'tag' && tag == null) return;
      await _write(operation, {'ids': ids, if (tag != null) 'tag_id': tag.$1});
      if (!mounted) return;
      if (ids.contains(_selected)) {
        _select(operation == 'delete' ? null : _selected);
      }
      _reload();
    } catch (error) {
      if (mounted) _notice(kbError(context, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _FaqImport(write: _write),
    );
    if (changed == true && mounted) _reload(firstPage: true);
  }

  Future<void> _export(String format) async {
    setState(() => _busy = true);
    try {
      final bytes = await _service.exportFaq(widget.base, format);
      if (!mounted) return;
      final desktop = !kIsWeb &&
          (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
      final path = await FilePicker.platform.saveFile(
        dialogTitle: _t('另存为', 'Save as'),
        fileName: 'faq_export.$format',
        bytes: desktop ? null : bytes,
      );
      if (desktop && path != null) {
        await File(path).writeAsBytes(bytes, flush: true);
      }
    } catch (error) {
      if (mounted) _notice(kbError(context, error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _settings() async {
    final cubit = context.read<KnowledgeBaseCubit>();
    final base = widget.base;
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => KnowledgeBaseSettings(
        base: base,
        service: cubit.service,
        onVisibility: () =>
            showKnowledgeBaseVisibility(context, base, cubit.service),
      ),
    );
    if (changed == true && mounted) await cubit.load();
  }

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    return Material(
      color: homeContentBackgroundColor(context),
      child: LayoutBuilder(
        builder: (context, bounds) {
          final narrow = bounds.maxWidth < 540;
          final showDetail = !narrow || _selected != null;
          return Row(
            children: [
              if (!narrow || !showDetail) ...[
                SizedBox(
                  key: const ValueKey('knowledge-base-middle-pane'),
                  width: narrow ? bounds.maxWidth : 228,
                  child: _navigation(style, narrow),
                ),
                if (showDetail)
                  VerticalDivider(width: 1, thickness: 1, color: style.border),
              ],
              if (showDetail)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _toolbar(style, narrow),
                      Divider(height: 1, color: style.border),
                      Expanded(child: _editor()),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _navigation(KnowledgeBaseStyle style, bool narrow) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.base.name,
                    style: style.title,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: _t('添加 FAQ', 'Add FAQ'),
                  icon: const Icon(Icons.add, size: 20),
                  position: PopupMenuPosition.under,
                  enabled: _canWrite && !_busy && !_savingEdit,
                  onSelected: (action) =>
                      action == 'create' ? _add() : _import(),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'create',
                      child: Text(_t('新增 FAQ 条目', 'New FAQ entry')),
                    ),
                    PopupMenuItem(
                      value: 'import',
                      child: Text(_t('导入 FAQ', 'Import FAQ')),
                    ),
                  ],
                ),
              ],
            ),
            if (narrow) _toolbar(style, false),
            const SizedBox(height: 6),
            KnowledgeBaseSearchField(
              initialQuery: _keyword,
              hint: _t('搜索问题和答案…', 'Search questions and answers…'),
              onChanged: (value) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 300), () {
                  _keyword = value.trim();
                  _reload(firstPage: true);
                });
              },
            ),
            const SizedBox(height: 8),
            Expanded(
              child: FutureBuilder(
                future: _entries,
                builder: (_, snapshot) => _entryList(snapshot, style),
              ),
            ),
            if (_batch)
              Wrap(
                children: [
                  PopupMenuButton<String>(
                    enabled: _checked.isNotEmpty && !_busy && !_savingEdit,
                    tooltip: _t('批量处理', 'Batch actions'),
                    icon: const Icon(Icons.checklist),
                    onSelected: (operation) =>
                        _manage(operation, _checked.toList()),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'enable',
                        child: Text(_t('启用', 'Enable')),
                      ),
                      PopupMenuItem(
                        value: 'disable',
                        child: Text(_t('禁用', 'Disable')),
                      ),
                      PopupMenuItem(
                        value: 'tag',
                        child: Text(_t('设置标签', 'Set tag')),
                      ),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text(_t('删除', 'Delete')),
                      ),
                    ],
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      _batch = false;
                      _checked.clear();
                    }),
                    child: Text(_t('退出批量处理', 'Exit batch mode')),
                  ),
                ],
              ),
          ],
        ),
      );

  Widget _entryList(
    AsyncSnapshot<Map<String, dynamic>> snapshot,
    KnowledgeBaseStyle style,
  ) {
    if (!widget.base.ready) {
      return _faqMessage(_t('知识库正在准备', 'Knowledge base is being prepared'));
    }
    if (snapshot.connectionState == ConnectionState.waiting) {
      return const Center(child: CircularProgressIndicator());
    }
    if (snapshot.hasError) {
      return _faqMessage(
        kbError(context, snapshot.error),
        retry: () => _reload(),
      );
    }
    final entries = _faqRows(snapshot.data?['data']);
    final total = snapshot.data?['total'] as int? ?? 0;
    final lastPage = math.max(1, (total / 50).ceil());
    if (entries.isEmpty && _page == 1) {
      return _faqMessage(
        _keyword.isEmpty
            ? _t('暂无 FAQ 条目', 'No FAQ entries yet')
            : _t('无匹配条目', 'No matching entries'),
      );
    }
    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            itemCount: entries.length,
            itemBuilder: (_, index) => _card(entries[index], style),
          ),
        ),
        if (lastPage > 1 || _page > 1)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: _t('上一页', 'Previous page'),
                onPressed: _page > 1
                    ? () {
                        _page--;
                        _reload();
                      }
                    : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Text('$_page / $lastPage', style: style.caption),
              IconButton(
                tooltip: _t('下一页', 'Next page'),
                onPressed: _page < lastPage
                    ? () {
                        _page++;
                        _reload();
                      }
                    : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
      ],
    );
  }

  Widget _card(Map<String, dynamic> entry, KnowledgeBaseStyle style) {
    final id = entry['id'] as int;
    final enabled = entry['is_enabled'] == true;
    final selected = _selected == id;
    final count =
        '${_faqTexts(entry['similar_questions']).length} ${_t('相似问', 'similar')}  '
        '${_faqTexts(entry['negative_questions']).length} ${_t('反例', 'negative')}  '
        '${_faqTexts(entry['answers']).length} ${_t('答案', 'answers')}';
    final date =
        DateTime.tryParse(entry['updated_at']?.toString() ?? '')?.toLocal();
    final dateLabel = date == null
        ? ''
        : MaterialLocalizations.of(context).formatCompactDate(date);
    final radius = BorderRadius.circular(10);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: selected ? style.surface : style.fill,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: selected
                ? style.accent.withValues(alpha: .30)
                : Colors.transparent,
          ),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: _busy || _savingEdit
              ? null
              : () {
                  if (_batch) {
                    setState(
                      () => _checked.contains(id)
                          ? _checked.remove(id)
                          : _checked.add(id),
                    );
                  } else if (!selected) {
                    _select(id);
                  }
                },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(9, 4, 6, 7),
            child: Row(
              children: [
                if (_batch)
                  Checkbox(
                    value: _checked.contains(id),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                    onChanged: _busy
                        ? null
                        : (value) => setState(() {
                              if (value == true) {
                                _checked.add(id);
                              } else {
                                _checked.remove(id);
                              }
                            }),
                  ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              entry['standard_question'] as String? ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: style.label.copyWith(
                                fontWeight: FontWeight.w600,
                                color: selected ? style.accent : style.primary,
                              ),
                            ),
                          ),
                          if (_canWrite && !_batch)
                            PopupMenuButton<String>(
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(minWidth: 130),
                              enabled: !_busy && !_savingEdit,
                              tooltip: _t('条目操作', 'Entry actions'),
                              icon: const Icon(Icons.more_horiz, size: 16),
                              style: IconButton.styleFrom(
                                minimumSize: const Size(28, 28),
                              ),
                              onSelected: (operation) {
                                if (operation == 'batch') {
                                  setState(() {
                                    _batch = true;
                                    _checked.add(id);
                                  });
                                } else {
                                  unawaited(_manage(operation, [id]));
                                }
                              },
                              itemBuilder: (_) => [
                                PopupMenuItem(
                                  value: enabled ? 'disable' : 'enable',
                                  child: Text(
                                    enabled
                                        ? _t('禁用', 'Disable')
                                        : _t('启用', 'Enable'),
                                  ),
                                ),
                                PopupMenuItem(
                                  value: 'batch',
                                  child: Text(_t('批量处理', 'Batch actions')),
                                ),
                                PopupMenuItem(
                                  value: 'delete',
                                  child: Text(_t('删除', 'Delete')),
                                ),
                              ],
                            ),
                        ],
                      ),
                      Text(
                        count,
                        style: style.caption,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              dateLabel,
                              style: style.caption,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            enabled
                                ? _t('● 开启', '● Enabled')
                                : _t('● 已禁用', '● Disabled'),
                            style: style.caption.copyWith(
                              color:
                                  enabled ? _faqGreen(style) : style.secondary,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _toolbar(KnowledgeBaseStyle style, bool narrow) => Padding(
        padding: const EdgeInsets.fromLTRB(18, 10, 10, 10),
        child: Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 6,
          children: [
            if (narrow)
              IconButton(
                tooltip: _t('返回条目列表', 'Back to entries'),
                onPressed: _savingEdit ? null : () => _select(null),
                icon: const Icon(Icons.arrow_back),
              ),
            _toolbarActions(style),
            if (widget.base.canManage)
              IconButton.filledTonal(
                tooltip: _t('知识库设置', 'Knowledge base settings'),
                onPressed: widget.base.ready ? _settings : null,
                icon: const Icon(Icons.settings_outlined, size: 18),
              ),
          ],
        ),
      );

  Widget _toolbarActions(KnowledgeBaseStyle style) => DecoratedBox(
        decoration: BoxDecoration(
          color: style.fill,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PopupMenuButton<String>(
              enabled: widget.base.ready && !_busy,
              position: PopupMenuPosition.under,
              onSelected: _export,
              tooltip: _t('下载', 'Download'),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'csv',
                  child: Text(_t('导出 CSV', 'Export CSV')),
                ),
                PopupMenuItem(
                  value: 'json',
                  child: Text(_t('导出 JSON', 'Export JSON')),
                ),
              ],
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Row(
                  children: [
                    const Icon(Icons.download_outlined, size: 17),
                    const SizedBox(width: 5),
                    Text(_t('下载', 'Download')),
                  ],
                ),
              ),
            ),
            Container(width: 1, height: 16, color: style.border),
            TextButton.icon(
              onPressed: widget.base.ready
                  ? () => showDialog<void>(
                        context: context,
                        builder: (_) => _FaqSearch(read: _read),
                      )
                  : null,
              icon: const Icon(Icons.search, size: 18),
              label: Text(_t('检索测试', 'Retrieval test')),
              style: TextButton.styleFrom(foregroundColor: style.primary),
            ),
          ],
        ),
      );

  Widget _editor() {
    final detail = _detail;
    if (detail == null) {
      return _faqMessage(_t('选择条目查看问答', 'Select an entry to view its details'));
    }
    return FutureBuilder(
      future: detail,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        final entry = snapshot.data;
        if (entry == null) {
          return _faqMessage(
            kbError(context, snapshot.error),
            retry: () => _select(_selected),
          );
        }
        return _FaqEditor(
          key: ValueKey((detail, _canWrite)),
          entry: entry,
          read: _read,
          onSaved: (_) {
            _select(_selected);
            _reload();
          },
          onCancel: () => _select(_selected),
          onSaving: (saving) => setState(() => _savingEdit = saving),
          onSave:
              _canWrite ? (values) => _save(values, entry['id'] as int) : null,
        );
      },
    );
  }

  Widget _faqMessage(String text, {VoidCallback? retry}) => Center(
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: retry == null
              ? Text(
                  text,
                  textAlign: TextAlign.center,
                  style: KnowledgeBaseStyle.of(context).label,
                )
              : TextButton(
                  onPressed: retry,
                  child: Text('$text  ${_t('重试', 'Retry')}'),
                ),
        ),
      );
}

List<Map<String, dynamic>> _faqRows(Object? raw) =>
    raw is List ? raw.whereType<Map<String, dynamic>>().toList() : const [];

List<String> _faqTexts(Object? raw) =>
    raw is List ? raw.whereType<String>().toList() : [];
Color _faqGreen(KnowledgeBaseStyle style) =>
    style.isDark ? const Color(0xFF79C9A0) : const Color(0xFF327759);
