import 'package:appflowy/features/agent/application/agent_controller.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_contents.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_document_detail.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_style.dart';
import 'package:appflowy/workspace/presentation/home/page_stack_visibility.dart';
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../application/cloud_library_service.dart';
import 'library_file.dart';

class CloudLibraryPage extends StatefulWidget {
  const CloudLibraryPage({super.key, this.service});
  final CloudLibraryService? service;

  @override
  State<CloudLibraryPage> createState() => _CloudLibraryPageState();
}

enum _Sort { name, size, modified }

class _CloudLibraryPageState extends State<CloudLibraryPage> {
  final _clearance = AgentController.accountClearance.value;
  late final _service = widget.service ?? CloudLibraryService();
  late Future<CloudLibrary> _library = _service.load();
  final _scroll = ScrollController();
  final _date = DateFormat('yyyy-MM-dd HH:mm');
  final _shortDate = DateFormat('MM-dd');
  var _visible = true;
  var _query = '';
  var _kind = LibraryFileKind.all;
  var _sort = _Sort.modified;
  var _ascending = false;
  var _tasks = false;
  CloudFile? _selected;
  CloudFile? _saving;
  CloudFile? _deleting;

  bool get _active =>
      mounted && _clearance == AgentController.accountClearance.value;

  @override
  void initState() {
    super.initState();
    AgentController.accountClearance.addListener(_revoke);
  }

  void _revoke() {
    _service.close();
    setState(() => _selected = null);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = PageStackVisibility.of(context);
    if (_active && visible && !_visible) {
      _selected = null;
      _library = _service.load();
    }
    _visible = visible;
  }

  @override
  void dispose() {
    AgentController.accountClearance.removeListener(_revoke);
    _scroll.dispose();
    _service.close();
    super.dispose();
  }

  void _reload() {
    setState(() {
      _selected = null;
      _library = _service.load();
    });
  }

  void _filter(VoidCallback update) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(update);
  }

  Future<void> _download(CloudFile file) async {
    if (!_active || _saving != null || _deleting != null) return;
    setState(() => _saving = file);
    try {
      final saved = await saveLibraryFileAs(
        file.name,
        _service.openRead(file),
        canSave: () => _active,
      );
      if (saved && mounted && _active) {
        showToastNotification(message: '下载成功：${file.name}');
      }
    } catch (_) {
      if (mounted && _active) {
        showToastNotification(
          message: '下载失败，请刷新资料库后重试',
          type: ToastificationType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = null);
    }
  }

  Future<void> _delete(CloudFile file) async {
    if (!_active || _saving != null || _deleting != null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除云端文件？'),
        scrollable: true,
        content: SizedBox(
          width: 360,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                file.name,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text('${file.location} · ${libraryFileSize(file.size)}'),
              const SizedBox(height: 16),
              Text(
                file.isAvatar
                    ? '将移除当前头像并释放云空间。删除后无法恢复。'
                    : '将永久删除云端原件并释放空间。所有引用此文件的地方都将无法再打开它。',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('永久删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !_active || !_visible || _deleting != null) return;
    setState(() => _deleting = file);
    try {
      final cleaned = await _service.delete(file);
      if (!_active) return;
      _reload();
      showToastNotification(
        message: cleaned ? '已删除：${file.name}' : '云端原件已删除，原位置的链接未能清理',
        type: cleaned ? ToastificationType.success : ToastificationType.warning,
      );
    } catch (_) {
      if (_active) {
        showToastNotification(
          message: '未能确认删除，请刷新资料库后重试',
          type: ToastificationType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _deleting = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    return Scaffold(
      backgroundColor: AppFlowyTheme.of(context).surfaceColorScheme.primary,
      body: SafeArea(
        child: !_active
            ? const Center(child: Text('账号已切换，请重新打开资料库'))
            : _selected != null
                ? _preview(_selected!, style)
                : FutureBuilder<CloudLibrary>(
                    future: _library,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      if (snapshot.hasError) {
                        return Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.cloud_off_outlined,
                                size: 36,
                                color: style.muted,
                              ),
                              const SizedBox(height: 12),
                              Text('无法加载资料库，请检查登录状态和网络', style: style.label),
                              TextButton(
                                onPressed: _reload,
                                child: const Text('重试'),
                              ),
                            ],
                          ),
                        );
                      }
                      return _list(snapshot.requireData, style);
                    },
                  ),
      ),
    );
  }

  Widget _section(bool tasks, KnowledgeBaseStyle style) {
    final selected = tasks == _tasks;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? style.fill : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            if (selected) return;
            _filter(() {
              _tasks = tasks;
              _sort = _Sort.modified;
              _ascending = false;
            });
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  tasks
                      ? Icons.folder_outlined
                      : Icons.insert_drive_file_outlined,
                  size: 19,
                  color: selected ? style.primary : style.secondary,
                ),
                const SizedBox(width: 10),
                Text(
                  tasks ? '来自任务' : '全部文件',
                  style: style.body.copyWith(
                    color: selected ? style.primary : style.secondary,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _list(CloudLibrary library, KnowledgeBaseStyle style) {
    final query = _query.trim().toLowerCase();
    final files = library.files
        .where(
          (file) =>
              (!_tasks || file.isArtifact) &&
              (_kind == LibraryFileKind.all ||
                  libraryFileKind(file.name) == _kind) &&
              '${file.name} ${file.location}'.toLowerCase().contains(query),
        )
        .toList()
      ..sort((a, b) {
        final order = switch (_sort) {
          _Sort.name => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          _Sort.size => a.size.compareTo(b.size),
          _Sort.modified => (a.modified?.millisecondsSinceEpoch ?? 0)
              .compareTo(b.modified?.millisecondsSinceEpoch ?? 0),
        };
        return order == 0
            ? a.name.compareTo(b.name)
            : (_ascending ? order : -order);
      });
    final bytes = files.fold<int>(0, (sum, f) => sum + f.size);
    return LayoutBuilder(
      builder: (context, bounds) {
        final sidebar = bounds.maxWidth >= 760;
        final used = library.usedBytes;
        final total = library.totalBytes;
        final usage = Tooltip(
          message: '云空间用量还包括笔记正文、历史版本等数据',
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  used == null
                      ? '云空间用量暂不可用'
                      : '已用 ${libraryFileSize(used)} / ${total == null ? '不限' : libraryFileSize(total)}',
                  style: style.label.copyWith(
                    color: style.primary,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                ),
              ),
              if (used != null && total != null && total > 0) ...[
                const SizedBox(height: 7),
                LinearProgressIndicator(
                  value: (used / total).clamp(0.0, 1.0),
                  minHeight: 4,
                  color: used >= total ? style.accent : const Color(0xff21a46b),
                  backgroundColor: style.border,
                  borderRadius: BorderRadius.circular(3),
                ),
              ],
            ],
          ),
        );
        final content = LayoutBuilder(
          builder: (context, box) {
            final wide = box.maxWidth >= 760;
            final compact = box.maxWidth < 530;
            final title = Row(
              children: [
                Text(
                  sidebar ? (_tasks ? '来自任务' : '全部文件') : '资料库',
                  style: style.title.copyWith(
                    fontSize: wide ? 26 : 22,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 14),
                Flexible(
                  child: Text(
                    '${files.length} 个文件 · ${libraryFileSize(bytes)}',
                    style: style.label,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            );
            return Padding(
              padding: EdgeInsets.fromLTRB(
                wide ? 32 : 16,
                wide ? 26 : 20,
                wide ? 32 : 16,
                0,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (sidebar)
                    title
                  else if (compact) ...[
                    title,
                    const SizedBox(height: 10),
                    usage,
                  ] else
                    Row(
                      children: [
                        Expanded(child: title),
                        const SizedBox(width: 12),
                        SizedBox(width: 240, child: usage),
                      ],
                    ),
                  if (!sidebar) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        _section(false, style),
                        _section(true, style),
                      ],
                    ),
                  ],
                  SizedBox(height: sidebar ? 24 : 12),
                  Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 320),
                            child: KnowledgeBaseSearchField(
                              hint: compact ? '搜索资料' : '搜索文件名或位置',
                              initialQuery: _query,
                              onChanged: (v) => _filter(() => _query = v),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      DropdownButtonHideUnderline(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            border: Border.all(color: style.border),
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: DropdownButton<LibraryFileKind>(
                            value: _kind,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            icon: Icon(
                              Icons.keyboard_arrow_down,
                              size: 18,
                              color: style.secondary,
                            ),
                            isDense: true,
                            style: style.label.copyWith(
                              color: style.primary,
                              fontFamily:
                                  DefaultTextStyle.of(context).style.fontFamily,
                            ),
                            borderRadius: BorderRadius.circular(10),
                            onChanged: (kind) => _filter(() => _kind = kind!),
                            items: [
                              for (final kind in LibraryFileKind.values)
                                DropdownMenuItem(
                                  value: kind,
                                  child: Text(
                                    kind == LibraryFileKind.all
                                        ? '全部类型'
                                        : kind.label,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: '刷新资料库',
                        onPressed: _deleting == null ? _reload : null,
                        icon: Icon(
                          Icons.refresh,
                          color: style.secondary,
                          size: 19,
                        ),
                      ),
                    ],
                  ),
                  if (library.incomplete)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: _deleting == null ? _reload : null,
                        icon: const Icon(Icons.cloud_off_outlined, size: 16),
                        label: const Text('部分资料未加载，点击重试'),
                      ),
                    ),
                  const SizedBox(height: 14),
                  _columns(
                    wide: wide,
                    compact: compact,
                    name: _heading('名称', _Sort.name, style),
                    location: Text('位置', style: style.label),
                    size: _heading('大小', _Sort.size, style),
                    modified: _heading('更新时间', _Sort.modified, style),
                    action: const SizedBox.shrink(),
                  ),
                  Divider(height: 1, color: style.border),
                  Expanded(
                    child: files.isEmpty
                        ? _empty(library, style)
                        : Scrollbar(
                            controller: _scroll,
                            child: ListView.separated(
                              key: const PageStorageKey('cloud-library-files'),
                              controller: _scroll,
                              itemCount: files.length,
                              separatorBuilder: (_, __) =>
                                  Divider(height: 1, color: style.border),
                              itemBuilder: (_, index) => Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 3),
                                child: _row(files[index], style, wide, compact),
                              ),
                            ),
                          ),
                  ),
                ],
              ),
            );
          },
        );
        if (!sidebar) return content;
        return Row(
          children: [
            SizedBox(
              width: 216,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 26, 12, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 12, bottom: 24),
                      child: Text(
                        '资料库',
                        style: style.title.copyWith(
                          fontSize: 22,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    _section(false, style),
                    const SizedBox(height: 4),
                    _section(true, style),
                    const Spacer(),
                    Divider(height: 32, color: style.border),
                    usage,
                  ],
                ),
              ),
            ),
            VerticalDivider(width: 1, color: style.border),
            Expanded(child: content),
          ],
        );
      },
    );
  }

  Widget _columns({
    required bool wide,
    required bool compact,
    required Widget name,
    required Widget location,
    required Widget size,
    required Widget modified,
    required Widget action,
  }) =>
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Row(
          children: [
            Expanded(flex: 6, child: name),
            if (wide) Expanded(flex: 4, child: location),
            SizedBox(width: compact ? 76 : 105, child: size),
            if (!compact) SizedBox(width: 154, child: modified),
            SizedBox(width: 84, child: action),
          ],
        ),
      );

  Widget _heading(String text, _Sort sort, KnowledgeBaseStyle style) => Align(
        alignment: Alignment.centerLeft,
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () => _filter(() {
            _ascending = _sort == sort ? !_ascending : sort == _Sort.name;
            _sort = sort;
          }),
          child: SizedBox(
            height: 42,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(text, style: style.label),
                if (_sort == sort)
                  Icon(
                    _ascending ? Icons.arrow_upward : Icons.arrow_downward,
                    size: 15,
                    color: style.secondary,
                  ),
              ],
            ),
          ),
        ),
      );

  Widget _row(
    CloudFile file,
    KnowledgeBaseStyle style,
    bool wide,
    bool compact,
  ) {
    final time =
        file.modified == null ? '—' : _date.format(file.modified!.toLocal());
    final detail = style.label.copyWith(color: style.secondary);
    final caption = style.caption.copyWith(color: style.secondary);
    Widget line(String text, TextStyle font) =>
        Text(text, style: font, maxLines: 1, overflow: TextOverflow.ellipsis);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      highlightColor: style.primary.withValues(alpha: .06),
      onTap: file.canOpen && _deleting == null
          ? () => setState(() => _selected = file)
          : null,
      child: SizedBox(
        height: wide ? 50 : 58,
        child: _columns(
          wide: wide,
          compact: compact,
          name: Row(
            children: [
              LibraryFileIcon(file.name, size: 24),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(right: 14),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Tooltip(
                        message: file.name,
                        child: line(file.name, style.body),
                      ),
                      if (!wide)
                        Row(
                          children: [
                            Flexible(child: line(file.location, caption)),
                            if (compact && file.modified != null)
                              Tooltip(
                                message: time,
                                child: Text(
                                  ' · ${_shortDate.format(file.modified!.toLocal())}',
                                  style: caption,
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          location: Tooltip(
            message: file.location,
            child: Padding(
              padding: const EdgeInsets.only(right: 14),
              child: line(file.location, detail),
            ),
          ),
          size: line(libraryFileSize(file.size), detail),
          modified: line(time, detail),
          action: _action(file, style),
        ),
      ),
    );
  }

  Widget _action(CloudFile file, KnowledgeBaseStyle style) {
    if (!file.canOpen) {
      return Tooltip(
        message: '云端未提供原文件地址',
        child: Icon(Icons.info_outline, size: 18, color: style.muted),
      );
    }
    if (file == _saving || file == _deleting) {
      return const Center(
        child: SizedBox.square(
          dimension: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    final enabled = _saving == null && _deleting == null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox.square(
          dimension: 42,
          child: IconButton(
            tooltip: '下载',
            onPressed: enabled ? () => _download(file) : null,
            color: style.secondary,
            icon: const Icon(Icons.download_outlined, size: 19),
          ),
        ),
        SizedBox.square(
          dimension: 42,
          child: IconButton(
            tooltip: file.locked ? '请先解锁原笔记' : '删除文件',
            onPressed: enabled && !file.locked ? () => _delete(file) : null,
            color: style.secondary,
            icon: const Icon(Icons.delete_outline, size: 19),
          ),
        ),
      ],
    );
  }

  Widget _empty(CloudLibrary library, KnowledgeBaseStyle style) {
    final filtered = _kind != LibraryFileKind.all || _query.isNotEmpty;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            filtered ? Icons.search_off : Icons.cloud_outlined,
            color: style.muted,
            size: 36,
          ),
          const SizedBox(height: 12),
          Text(
            filtered
                ? '没有匹配的资料'
                : library.incomplete
                    ? '资料暂时无法加载'
                    : _tasks
                        ? '还没有任务产物'
                        : '还没有云端文件',
            style: style.body,
          ),
          if (!filtered && !library.incomplete && !_tasks) ...[
            const SizedBox(height: 6),
            Text('上传的附件和已同步的产物会出现在这里', style: style.label),
          ],
        ],
      ),
    );
  }

  Widget _preview(CloudFile file, KnowledgeBaseStyle style) {
    void back() => setState(() => _selected = null);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): back},
      child: Focus(
        autofocus: true,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  BackButton(onPressed: back),
                  LibraryFileIcon(file.name, size: 28),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          file.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style:
                              style.title.copyWith(fontWeight: FontWeight.w600),
                        ),
                        Text(
                          '${file.location} · ${libraryFileSize(file.size)}',
                          style: style.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  _action(file, style),
                ],
              ),
            ),
            Divider(height: 1, color: style.border),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: SizedBox(
                  width: double.infinity,
                  child: KnowledgeFilePreview(
                    name: file.name,
                    extension: p
                        .extension(file.name)
                        .replaceFirst('.', '')
                        .toLowerCase(),
                    size: file.size,
                    load: () => _service.preview(file),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
