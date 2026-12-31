import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy/shared/af_switch.dart';
import 'package:appflowy/shared/settings/rounded_dropdown.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:appflowy/workspace/presentation/home/home_stack.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flowy_infra/file_picker/file_picker_service.dart'
    show FilePickerService;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import 'knowledge_base_actions.dart';
import 'knowledge_base_contents.dart' show KnowledgeBaseSearchField;
import 'knowledge_base_cubit.dart';
import 'knowledge_base_service.dart';
import 'knowledge_base_style.dart';

part 'knowledge_base_faq_batch.dart';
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
  final _addMenuFocus = FocusNode();
  late final _documentChanges =
      context.read<KnowledgeBaseCubit>().documentChanges;
  Timer? _debounce;
  int? _selected;
  int _page = 1;
  String _keyword = '';
  bool _busy = false;
  bool _savingEdit = false;

  bool get _canWrite => widget.base.canWrite && widget.base.ready;
  String _t(String zh, String en) => kbText(context, zh, en);

  @override
  void initState() {
    super.initState();
    _documentChanges.addListener(_onDocumentsChanged);
    _entries = _read('list', {'page': 1});
  }

  void _onDocumentsChanged() {
    if (_documentChanges.value?.$1 == widget.base.id) _reload(firstPage: true);
  }

  @override
  void didUpdateWidget(covariant KnowledgeBaseFaq oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.base.ready != widget.base.ready) _reload(firstPage: true);
  }

  @override
  void dispose() {
    _documentChanges.removeListener(_onDocumentsChanged);
    _addMenuFocus.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  late final _read = _faqRequest(_service, widget.base, 'faq_read');
  late final _write = _faqRequest(_service, widget.base, 'faq_write');

  void _reload({bool firstPage = false}) => setState(() {
        if (firstPage) _page = 1;
        _entries = _read('list', {'page': _page, 'keyword': _keyword});
      });

  void _select(int? id) => setState(() {
        _selected = id;
        _detail = id == null ? null : _read('get', {'id': id});
      });

  void _notice(String text) => ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(text)),
      );

  Future<void> _manage(String operation, List<int> ids) async {
    if (_busy || !_canWrite || _savingEdit || ids.isEmpty) return;
    setState(() => _busy = true);
    try {
      if (operation == 'delete' &&
          !await _confirmFaqDelete(context, ids.length)) {
        return;
      }
      if (!mounted) return;
      await _write(operation, {'ids': ids});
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

  Future<void> _openBatch(Map<String, dynamic> entry) async {
    if (_busy || !_canWrite || _savingEdit) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _FaqBatchDialog(
        initialEntry: entry,
        initialPage: _page,
        initialKeyword: _keyword,
        read: _read,
        write: _write,
        onChanged: (operation, ids) {
          if (!mounted) return;
          if (ids.contains(_selected)) {
            _select(operation == 'delete' ? null : _selected);
          }
          _reload();
        },
      ),
    );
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
                  child: ColoredBox(
                    color: style.isDark
                        ? AppFlowyPrimitiveTokens.neutralBlack20
                        : Colors.transparent,
                    child: _navigation(style, narrow),
                  ),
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
                if (widget.base.canWrite)
                  knowledgeBaseFaqAddMenu(
                    context,
                    widget.base,
                    busy: _busy || _savingEdit,
                    focusNode: _addMenuFocus,
                    onChanged: (id) {
                      if (id != null) _select(id);
                    },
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
              AFIconButton(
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
              AFIconButton(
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

  Widget _entryMenu(Map<String, dynamic> entry, KnowledgeBaseStyle style) {
    final id = entry['id'] as int;
    final enabled = entry['is_enabled'] == true;
    final itemStyle = _menuItemStyle(context, style);
    return MenuAnchor(
      consumeOutsideTap: true,
      style: _menuStyle(style, AlignmentDirectional.bottomStart),
      menuChildren: [
        MenuItemButton(
          style: itemStyle,
          onPressed: () => _manage(enabled ? 'disable' : 'enable', [id]),
          leadingIcon: const Icon(Icons.power_settings_new),
          child: Text(enabled ? _t('禁用', 'Disable') : _t('启用', 'Enable')),
        ),
        const SizedBox(height: 4),
        MenuItemButton(
          style: itemStyle,
          onPressed: () => _openBatch(entry),
          leadingIcon: const Icon(Icons.copy_outlined),
          child: Text(_t('批量处理', 'Batch actions')),
        ),
        Divider(height: 16, indent: 6, endIndent: 6, color: style.border),
        MenuItemButton(
          style: itemStyle,
          onPressed: () => _manage('delete', [id]),
          leadingIcon: Icon(
            Icons.delete_outline,
            color: style.isDark
                ? const Color(0xFFFF80AC)
                : const Color(0xFFFF4081),
          ),
          child: Text(_t('删除', 'Delete')),
        ),
      ],
      builder: (context, controller, child) => AFIconButton(
        tooltip: _t('条目操作', 'Entry actions'),
        icon: const Icon(Icons.more_horiz, size: 16),
        padding: EdgeInsets.zero,
        style: IconButton.styleFrom(minimumSize: const Size(28, 28)),
        onPressed: _busy || _savingEdit
            ? null
            : () => controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }

  Widget _card(Map<String, dynamic> entry, KnowledgeBaseStyle style) {
    final id = entry['id'] as int;
    final enabled = entry['is_enabled'] == true;
    final selected = _selected == id;
    final count = _faqEntryCount(context, entry);
    final updatedAt = _faqEntryUpdatedAt(entry);
    final updatedTime = updatedAt == null
        ? null
        : DateFormat('yyyy/MM/dd').format(updatedAt);
    final radius = BorderRadius.circular(10);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: selected
            ? style.isDark
                ? style.controlHighlight
                : style.surface
            : style.controlFill,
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
          onTap: _busy || _savingEdit || selected ? null : () => _select(id),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(9, 4, 6, 7),
            child: Row(
              children: [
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
                          if (_canWrite) _entryMenu(entry, style),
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
                            child: updatedTime == null
                                ? const SizedBox.shrink()
                                : Text(
                                    _t('更新时间 $updatedTime',
                                        'Updated $updatedTime'),
                                    style: style.caption,
                                  ),
                          ),
                          const SizedBox(width: 6),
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
              AFIconButton(
                tooltip: _t('返回条目列表', 'Back to entries'),
                onPressed: _savingEdit ? null : () => _select(null),
                icon: const Icon(Icons.arrow_back),
              ),
            _toolbarActions(style),
            if (widget.base.canManage)
              AFIconButton.filledTonal(
                tooltip: _t('知识库设置', 'Knowledge base settings'),
                onPressed: widget.base.ready
                    ? () => showKnowledgeBaseSettings(context, widget.base)
                    : null,
                icon: const Icon(Icons.settings_outlined, size: 18),
              ),
          ],
        ),
      );

  Widget _toolbarActions(KnowledgeBaseStyle style) => DecoratedBox(
        decoration: BoxDecoration(
          color: style.controlFill,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.base.canWrite) ...[
              AFPopupMenuButton<String>(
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
            ],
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
          onSave: _canWrite
              ? (values) => _write('update', {
                    'id': entry['id'] as int,
                    'entry': values,
                  })
              : null,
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

_FaqRequest _faqRequest(
  KnowledgeBaseService service,
  KnowledgeBase base,
  String action,
) =>
    (operation, [params = const {}]) => service.post(
          action,
          {...base.target, 'operation': operation, ...params},
        );

// MenuItemButton runs after the hover-only sidebar button may have disappeared.
// Use the host's context for the dialogs, not the menu anchor's.
Widget knowledgeBaseFaqAddMenu(
  BuildContext context,
  KnowledgeBase base, {
  Key? key,
  required ValueChanged<int?> onChanged,
  ValueChanged<bool>? onOpenChanged,
  FocusNode? focusNode,
  bool busy = false,
  bool compact = false,
}) {
  final enabled = base.canWrite && base.ready && !busy;
  final style = KnowledgeBaseStyle.of(context);
  final itemStyle = _menuItemStyle(context, style);

  Future<void> add() async {
    if (!context.mounted) return;
    final cubit = context.read<KnowledgeBaseCubit>();
    final write = _faqRequest(cubit.service, base, 'faq_write');
    final id = await showDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (context) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640, maxHeight: 740),
          child: _FaqEditor(
            read: _faqRequest(cubit.service, base, 'faq_read'),
            onSave: (entry) => write('create', {'entry': entry}),
            onSaved: (entry) => Navigator.pop(context, entry['id'] as int),
            onCancel: () => Navigator.pop(context),
          ),
        ),
      ),
    );
    if (id == null || cubit.isClosed) return;
    cubit.refreshDocuments(base.id);
    if (context.mounted) onChanged(id);
  }

  Future<void> importFaq() async {
    if (!context.mounted) return;
    final cubit = context.read<KnowledgeBaseCubit>();
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _FaqImport(
        write: _faqRequest(cubit.service, base, 'faq_write'),
      ),
    );
    if (changed != true || cubit.isClosed) return;
    cubit.refreshDocuments(base.id);
    if (context.mounted) onChanged(null);
  }

  return MenuAnchor(
    key: key,
    childFocusNode: focusNode,
    consumeOutsideTap: true,
    onOpen: () => onOpenChanged?.call(true),
    onClose: () => onOpenChanged?.call(false),
    style: _menuStyle(style, AlignmentDirectional.bottomEnd),
    menuChildren: [
      MenuItemButton(
        onPressed: enabled ? add : null,
        style: itemStyle,
        leadingIcon: const Icon(Icons.drive_file_rename_outline),
        child: Text(kbText(context, '新增 FAQ 条目', 'New FAQ entry')),
      ),
      const SizedBox(height: 4),
      MenuItemButton(
        onPressed: enabled ? importFaq : null,
        style: itemStyle,
        leadingIcon: const Icon(Icons.upload_outlined),
        child: Text(kbText(context, '导入 FAQ', 'Import FAQ')),
      ),
    ],
    builder: (context, controller, child) => AFIconButton(
      focusNode: focusNode,
      tooltip: base.ready
          ? kbText(context, '添加 FAQ', 'Add FAQ')
          : kbText(context, '知识库正在准备', 'Knowledge base is being prepared'),
      padding: compact ? EdgeInsets.zero : null,
      icon: Icon(Icons.add, size: compact ? 17 : 20),
      color: compact ? style.muted : null,
      onPressed: enabled
          ? () => controller.isOpen ? controller.close() : controller.open()
          : null,
    ),
  );
}

ButtonStyle _menuItemStyle(BuildContext context, KnowledgeBaseStyle style) {
  return MenuItemButton.styleFrom(
    minimumSize: const Size(172, 36),
    padding: const EdgeInsets.symmetric(horizontal: 10),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    visualDensity: VisualDensity.standard,
    foregroundColor: style.primary,
    iconColor: style.secondary,
    iconSize: 18,
    textStyle: Theme.of(context).textTheme.bodyLarge?.copyWith(
          fontSize: 16,
          height: 22 / 16,
          fontWeight: FontWeight.w500,
        ),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
  ).copyWith(
    overlayColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.hovered) ||
          states.contains(WidgetState.focused)) {
        return style.controlHighlight;
      }
      return Colors.transparent;
    }),
  );
}

MenuStyle _menuStyle(
  KnowledgeBaseStyle style,
  AlignmentDirectional alignment,
) =>
    MenuStyle(
      alignment: alignment,
      padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
      backgroundColor: WidgetStatePropertyAll(style.surface),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      shadowColor: WidgetStatePropertyAll(Colors.black.withValues(alpha: 0.16)),
      elevation: const WidgetStatePropertyAll(4),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: style.border),
        ),
      ),
    );

List<Map<String, dynamic>> _faqRows(Object? raw) =>
    raw is List ? raw.whereType<Map<String, dynamic>>().toList() : const [];

List<String> _faqTexts(Object? raw) =>
    raw is List ? raw.whereType<String>().toList() : [];
Color _faqGreen(KnowledgeBaseStyle style) =>
    style.isDark ? const Color(0xFF79C9A0) : const Color(0xFF327759);
