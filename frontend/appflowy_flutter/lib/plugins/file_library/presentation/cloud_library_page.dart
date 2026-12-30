import 'package:appflowy/features/agent/application/agent_controller.dart';
import 'package:appflowy/generated/flowy_svgs.g.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_document_detail.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_style.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy/shared/af_user_profile_extension.dart';
import 'package:appflowy/shared/appflowy_network_image.dart';
import 'package:appflowy/workspace/presentation/home/home_stack.dart'
    show homeContentBackgroundColor;
import 'package:appflowy/workspace/presentation/home/page_stack_visibility.dart';
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
import 'package:appflowy_backend/protobuf/flowy-user/protobuf.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

import '../application/cloud_library_service.dart';
import 'cloud_file_delete_dialog.dart';
import 'library_file.dart';

class CloudLibraryPage extends StatefulWidget {
  const CloudLibraryPage({super.key, this.service, this.userProfile});
  final CloudLibraryService? service;
  final UserProfilePB? userProfile;

  @override
  State<CloudLibraryPage> createState() => _CloudLibraryPageState();
}

enum _Sort { name, size, created }

enum _Kind {
  all('全部文件'),
  document('文档'),
  image('图片'),
  media('音视频'),
  spreadsheet('表格'),
  pdf('PDF'),
  archive('压缩包');

  const _Kind(this.label);
  final String label;

  bool matches(String name) => switch (this) {
        all => true,
        document => switch (libraryFileKind(name)) {
            LibraryFileKind.document => !pdf.matches(name),
            LibraryFileKind.slides || LibraryFileKind.web => true,
            _ => false,
          },
        image => libraryFileKind(name) == LibraryFileKind.image,
        media => switch (libraryFileKind(name)) {
            LibraryFileKind.audio || LibraryFileKind.video => true,
            _ => false,
          },
        spreadsheet => libraryFileKind(name) == LibraryFileKind.spreadsheet,
        pdf => p.extension(name).toLowerCase() == '.pdf',
        archive => const {
            '.zip',
            '.7z',
            '.rar',
            '.tar',
            '.gz',
            '.bz2',
            '.xz',
            '.tgz',
            '.zst',
          }.contains(p.extension(name).toLowerCase()),
      };
}

class _CloudLibraryPageState extends State<CloudLibraryPage> {
  static const _filterWidth = 134.0;
  static const _actionWidth = 90.0;
  static const _locationWidth = 208.0;
  final _clearance = AgentController.accountClearance.value;
  late final _service = widget.service ?? CloudLibraryService();
  late Future<CloudLibrary> _library = _service.load();
  final _scroll = ScrollController();
  final _search = TextEditingController();
  final _date = DateFormat('yyyy-MM-dd HH:mm');
  var _visible = true;
  String? _workspace;
  var _kind = _Kind.all;
  _Sort? _sort;
  _Sort get _sortBy => _sort ?? _Sort.created;
  var _ascending = false;
  var _artifacts = true;
  CloudFile? _selected;
  CloudFile? _saving;
  CloudFile? _deleting;
  bool _confirmingDelete = false;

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
    _search.dispose();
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
    if (!_active || _saving != null || _confirmingDelete) return;
    setState(() => _saving = file);
    try {
      final saved = await saveLibraryFileAs(
        file.name,
        _service.openForSave(file),
        canSave: () => _active,
      );
      if (saved != null && _active) {
        await _service.rememberLocalCopy(file, saved);
        if (_active) showToastNotification(message: '下载成功：${file.name}');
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
    if (!_active || _saving != null || _confirmingDelete) return;
    _confirmingDelete = true;
    CloudFileDeleteAction? action;
    try {
      final hasLocalCopy = await _service.hasLocalCopy(file);
      if (!mounted || !_active || !_visible) return;
      action = await showCloudFileDeleteDialog(
        context,
        fileName: file.name,
        location: file.location,
        size: file.size,
        hasLocalCopy: hasLocalCopy,
      );
      if (action == CloudFileDeleteAction.delete && _active && _visible) {
        setState(() => _deleting = file);
        final updated = await _service.delete(file);
        if (!_active) return;
        _reload();
        showToastNotification(
          message: updated ? '已删除云端文件：${file.name}' : '云端文件已删除，但未能更新此设备的任务同步状态',
          type:
              updated ? ToastificationType.success : ToastificationType.warning,
        );
      }
    } catch (_) {
      if (_active) {
        showToastNotification(
          message: '未能确认删除，请刷新资料库后重试',
          type: ToastificationType.error,
        );
      }
    } finally {
      _confirmingDelete = false;
      if (mounted && _deleting != null) setState(() => _deleting = null);
    }
    if (action == CloudFileDeleteAction.save && _visible) await _download(file);
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox.shrink();
    final style = KnowledgeBaseStyle.of(context);
    return Scaffold(
      backgroundColor: homeContentBackgroundColor(context),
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

  Widget _list(CloudLibrary library, KnowledgeBaseStyle style) {
    final workspace =
        library.workspaces.containsKey(_workspace) ? _workspace : null;
    final query = _search.text.trim().toLowerCase();
    final files = library.files.where((file) {
      return file.isArtifact == _artifacts &&
          (workspace == null || file.workspaceId == workspace) &&
          _kind.matches(file.name) &&
          (query.isEmpty ||
              file.name.toLowerCase().contains(query) ||
              file.location.toLowerCase().contains(query));
    }).toList()
      ..sort((a, b) {
        final order = switch (_sortBy) {
          _Sort.name => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
          _Sort.size => a.size.compareTo(b.size),
          _Sort.created => (a.createdAt?.millisecondsSinceEpoch ?? 0)
              .compareTo(b.createdAt?.millisecondsSinceEpoch ?? 0),
        };
        return order == 0
            ? a.name.compareTo(b.name)
            : (_ascending ? order : -order);
      });
    final divider = style.isDark ? style.border : const Color(0xFFF0F0F0);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.f5): () {
          if (_deleting == null) _reload();
        },
      },
      child: Focus(
        autofocus: true,
        skipTraversal: true,
        child: LayoutBuilder(
          builder: (context, bounds) {
            final wide = bounds.maxWidth >= 820 &&
                MediaQuery.textScalerOf(context).scale(14) <= 18;
            final inset = wide ? 46.0 : 16.0;
            final height = wide ? 34.0 : 44.0;
            final tabGap = wide ? 17.0 : 4.0;
            final tabWidth = wide ? 56.0 : 59.0;
            final used = library.usedBytes;
            final total = library.totalBytes;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: inset),
                  child: SizedBox(
                    height: 63,
                    child: Row(
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            '资料库',
                            style: style.title
                                .copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: Tooltip(
                              message: '刷新资料库（F5） · 云空间用量包含笔记正文和历史版本',
                              child: TextButton(
                                onPressed: _deleting == null ? _reload : null,
                                style: TextButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size(0, 44),
                                  foregroundColor: style.secondary,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: Text(
                                  used == null
                                      ? '云空间用量暂不可用'
                                      : '已用 ${libraryFileSize(used)} / ${total == null ? '不限' : libraryFileSize(total)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: _label(style).copyWith(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Divider(color: divider, height: 1, thickness: 1),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    wide ? inset - 15 : inset,
                    wide ? 26 : 16,
                    inset,
                    10,
                  ),
                  child: Row(
                    children: [
                      _tab(false, height, tabWidth, style),
                      SizedBox(width: tabGap),
                      _tab(true, height, tabWidth, style),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: SizedBox(
                            width: 220,
                            child: _searchField(style, height),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (library.incomplete)
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: inset),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: _deleting == null ? _reload : null,
                        icon: const Icon(Icons.cloud_off_outlined, size: 16),
                        label: const Text('部分资料未加载，点击重试'),
                      ),
                    ),
                  ),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: inset),
                    child: Column(
                      children: [
                        SizedBox(
                          height: 45,
                          child: _columns(
                            wide: wide,
                            name: _typeHeading(style),
                            user: Tooltip(
                              message: '会话产物显示产物成员，来源为笔记时显示笔记创建者',
                              child: _line('用户', _label(style)),
                            ),
                            size: _sortHeading('文件大小', _Sort.size, style),
                            created: _sortHeading('创建时间', _Sort.created, style),
                            workspace: _workspaceHeading(
                              library.workspaces,
                              workspace,
                              style,
                            ),
                            action: const SizedBox.shrink(),
                          ),
                        ),
                        Divider(color: divider, height: 1, thickness: 1),
                        Expanded(
                          child: files.isEmpty
                              ? _empty(
                                  library,
                                  workspace != null ||
                                      _kind != _Kind.all ||
                                      query.isNotEmpty,
                                  style,
                                )
                              : Scrollbar(
                                  controller: _scroll,
                                  child: ListView.builder(
                                    controller: _scroll,
                                    itemExtent: 73,
                                    itemCount: files.length,
                                    itemBuilder: (_, index) {
                                      final file = files[index];
                                      return _row(
                                        file,
                                        library.workspaces[file.workspaceId]!,
                                        style,
                                        divider,
                                        wide: wide,
                                      );
                                    },
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _tab(
    bool artifacts,
    double height,
    double width,
    KnowledgeBaseStyle style,
  ) {
    final selected = artifacts == _artifacts;
    return Semantics(
      selected: selected,
      child: TextButton(
        onPressed: () {
          if (selected) return;
          _filter(() {
            _artifacts = artifacts;
            _sort = null;
            _ascending = false;
          });
        },
        style: TextButton.styleFrom(
          minimumSize: Size(width, height),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.standard,
          foregroundColor: selected ? style.primary : style.secondary,
          backgroundColor: selected
              ? (style.isDark ? style.controlFill : const Color(0xFFF5F5F5))
              : Colors.transparent,
          textStyle: _label(style).copyWith(
            fontSize: 16,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        child: Text(artifacts ? '产物' : '笔记'),
      ),
    );
  }

  Widget _searchField(KnowledgeBaseStyle style, double height) {
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: BorderSide.none,
    );
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: height),
      child: TextField(
        controller: _search,
        onChanged: (_) => _filter(() {}),
        style: _label(style).copyWith(color: style.primary),
        decoration: InputDecoration(
          hintText: '搜索',
          hintStyle:
              _label(style).copyWith(fontSize: 13, color: style.secondary),
          isDense: true,
          contentPadding: EdgeInsets.symmetric(vertical: (height - 20) / 2),
          prefixIcon: Center(
            widthFactor: 1,
            child: FlowySvg(
              FlowySvgs.search_icon_m,
              size: const Size.square(17),
              color: style.secondary,
            ),
          ),
          prefixIconConstraints: const BoxConstraints(minWidth: 32),
          filled: true,
          fillColor: style.isDark ? style.controlFill : const Color(0xFFF7F7F7),
          border: border,
          enabledBorder: border,
          focusedBorder:
              border.copyWith(borderSide: BorderSide(color: style.secondary)),
          suffixIconConstraints:
              BoxConstraints.tightFor(height: height, width: height),
          suffixIcon: ValueListenableBuilder<TextEditingValue>(
            valueListenable: _search,
            builder: (_, value, __) => value.text.isEmpty
                ? const SizedBox.shrink()
                : AFIconButton(
                    tooltip: '清除搜索',
                    padding: EdgeInsets.zero,
                    onPressed: () => _filter(_search.clear),
                    icon: const Icon(Icons.close, size: 16),
                  ),
          ),
        ),
      ),
    );
  }

  TextStyle _label(KnowledgeBaseStyle style) => style.label.copyWith(
        fontWeight: FontWeight.w500,
        fontFamily: Theme.of(context).textTheme.bodyMedium?.fontFamily,
        fontFamilyFallback:
            Theme.of(context).textTheme.bodyMedium?.fontFamilyFallback,
      );

  static Widget _line(String text, TextStyle style) =>
      Text(text, style: style, maxLines: 1, overflow: TextOverflow.ellipsis);

  Widget _columns({
    required bool wide,
    required Widget name,
    required Widget user,
    required Widget size,
    required Widget created,
    required Widget workspace,
    required Widget action,
  }) =>
      Row(
        children: [
          Expanded(flex: 364, child: name),
          if (wide) ...[
            Expanded(flex: 164, child: user),
            Expanded(flex: 123, child: size),
            Expanded(flex: 191, child: created),
            Expanded(flex: 135, child: workspace),
          ] else ...[
            SizedBox(width: 72, child: size),
            SizedBox(width: 98, child: workspace),
          ],
          SizedBox(width: wide ? 26 : 36, child: action),
        ],
      );

  Widget _sortHeading(String label, _Sort by, KnowledgeBaseStyle style) =>
      Align(
        alignment: Alignment.centerLeft,
        widthFactor: 1,
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () => _filter(() {
            _ascending = by == _sortBy ? !_ascending : by == _Sort.name;
            _sort = by;
          }),
          child: SizedBox(
            height: 36,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: _line(label, _label(style))),
                if (by == _sort)
                  Icon(
                    _ascending ? Icons.arrow_upward : Icons.arrow_downward,
                    size: 12,
                    color: style.secondary,
                  ),
              ],
            ),
          ),
        ),
      );

  Widget _iconButton({
    required String tooltip,
    required Widget icon,
    required VoidCallback? onPressed,
    required double width,
    double height = 36,
  }) =>
      Tooltip(
        message: tooltip,
        child: SizedBox(
          width: width,
          height: height,
          child: TextButton(
            onPressed: onPressed,
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(6),
              ),
              foregroundColor: Theme.of(context).colorScheme.onSurface,
              splashFactory: NoSplash.splashFactory,
            ),
            child: icon,
          ),
        ),
      );

  Widget _typeHeading(KnowledgeBaseStyle style) => MenuAnchor(
        crossAxisUnconstrained: false,
        style: _menuStyle(style, _filterWidth),
        alignmentOffset: const Offset(-4, -2),
        menuChildren: [
          for (final kind in _Kind.values)
            _filterItem(kind.label, _kind == kind, style, () => _kind = kind),
        ],
        builder: (_, menu, __) => Row(
          children: [
            Flexible(child: _sortHeading('标题', _Sort.name, style)),
            _iconButton(
              tooltip: '按文件类型筛选',
              width: 32,
              onPressed: () => _toggle(menu),
              icon: _filterIcon(_kind != _Kind.all, style),
            ),
          ],
        ),
      );

  Widget _workspaceHeading(
    Map<String, String> workspaces,
    String? selected,
    KnowledgeBaseStyle style,
  ) =>
      Align(
        alignment: Alignment.centerLeft,
        child: MenuAnchor(
          crossAxisUnconstrained: false,
          style: _menuStyle(
            style,
            _filterWidth,
            alignment: AlignmentDirectional.bottomEnd,
          ),
          alignmentOffset: const Offset(-_filterWidth - 16, 1),
          menuChildren: [
            _filterItem(
              '全部工作区',
              selected == null,
              style,
              () => _workspace = null,
            ),
            for (final entry in workspaces.entries)
              _filterItem(
                entry.value,
                selected == entry.key,
                style,
                () => _workspace = entry.key,
              ),
          ],
          builder: (_, menu, __) => SizedBox(
            height: 36,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: _line('所属工作区', _label(style))),
                _iconButton(
                  tooltip: '按工作区筛选',
                  width: 36,
                  onPressed: () => _toggle(menu),
                  icon: _filterIcon(selected != null, style),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _filterItem(
    String label,
    bool selected,
    KnowledgeBaseStyle style,
    VoidCallback update,
  ) =>
      SizedBox(
        width: _filterWidth - 12,
        child: MenuItemButton(
          autofocus: selected,
          style: _menuItemStyle(style, selected: selected, height: 42),
          onPressed: () => _filter(update),
          child: Semantics(
            selected: selected,
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ),
      );

  static Widget _filterIcon(bool selected, KnowledgeBaseStyle style) =>
      FlowySvg(
        FlowySvgs.filter_s,
        size: const Size.square(16),
        color: selected ? style.primary : style.secondary,
      );

  static void _toggle(MenuController menu) =>
      menu.isOpen ? menu.close() : menu.open();

  static MenuStyle _menuStyle(
    KnowledgeBaseStyle style,
    double width, {
    AlignmentGeometry alignment = AlignmentDirectional.bottomStart,
  }) =>
      MenuStyle(
        alignment: alignment,
        fixedSize: WidgetStatePropertyAll(Size.fromWidth(width)),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
        visualDensity: VisualDensity.standard,
        backgroundColor: WidgetStatePropertyAll(style.surface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shadowColor: WidgetStatePropertyAll(
          Colors.black.withValues(alpha: style.isDark ? .52 : .16),
        ),
        elevation: const WidgetStatePropertyAll(6),
        side: WidgetStatePropertyAll(
          BorderSide(color: style.border.withValues(alpha: .35)),
        ),
        shape: const WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(9)),
          ),
        ),
      );

  ButtonStyle _menuItemStyle(
    KnowledgeBaseStyle style, {
    bool selected = false,
    Color? color,
    required double height,
  }) =>
      MenuItemButton.styleFrom(
        foregroundColor: color ?? style.primary,
        disabledForegroundColor: style.muted,
        backgroundColor: selected ? style.controlHighlight : Colors.transparent,
        minimumSize: Size(0, height),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.standard,
        textStyle: _label(style).copyWith(
          fontSize: 15,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ).copyWith(
        overlayColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.hovered) ||
                  states.contains(WidgetState.focused)
              ? style.controlHighlight
              : null,
        ),
      );

  Widget _row(
    CloudFile file,
    String workspace,
    KnowledgeBaseStyle style,
    Color divider, {
    required bool wide,
  }) {
    final date = file.createdAt;
    final time = date == null ? '—' : _date.format(date.toLocal());
    final body = style.body
        .copyWith(fontSize: 15, height: 20 / 15, fontWeight: FontWeight.w500);
    final user = file.user;
    final details = user == null ? time : '${user.name} · $time';
    return Material(
      key: ObjectKey(file),
      type: MaterialType.transparency,
      child: InkWell(
        onTap:
            _deleting == null ? () => setState(() => _selected = file) : null,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: divider)),
          ),
          child: _columns(
            wide: wide,
            name: Padding(
              padding: EdgeInsets.only(right: wide ? 50 : 8),
              child: Row(
                children: [
                  _fileIcon(file.name, style),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Tooltip(
                      message: file.name,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _line(file.name, body),
                          if (!wide)
                            Tooltip(
                              message: details,
                              child: _line(
                                details,
                                style.caption.copyWith(color: style.secondary),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            user: user == null
                ? _line('—', body)
                : Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Row(
                      children: [
                        ExcludeSemantics(child: _avatar(user)),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Tooltip(
                            message: user.name,
                            child: _line(user.name, body),
                          ),
                        ),
                      ],
                    ),
                  ),
            size: _line(libraryFileSize(file.size), body),
            created: _line(time, body),
            workspace:
                Tooltip(message: workspace, child: _line(workspace, body)),
            action: _action(file, style),
          ),
        ),
      ),
    );
  }

  Widget _avatar(({String name, String avatarUrl, bool cloudAvatar}) user) {
    const size = AFAvatarSize.s;
    final fallback = AFAvatar(name: user.name, size: size);
    final profile = widget.userProfile;
    if (user.avatarUrl.isEmpty ||
        user.cloudAvatar &&
            profile?.authorizationAccessToken?.isNotEmpty != true) {
      return fallback;
    }
    return ClipOval(
      child: user.cloudAvatar
          ? FlowyNetworkImage(
              url: user.avatarUrl,
              userProfilePB: profile,
              width: size.size,
              height: size.size,
              maxRetries: 0,
              errorWidgetBuilder: (_, __, ___) => fallback,
            )
          : Image.network(
              user.avatarUrl,
              width: size.size,
              height: size.size,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => fallback,
            ),
    );
  }

  Widget _action(CloudFile file, KnowledgeBaseStyle style) {
    if (file == _saving || file == _deleting) {
      return const Center(
        child: SizedBox.square(
          dimension: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    final enabled = _saving == null && _deleting == null;
    final itemStyle = _menuItemStyle(style, height: 42);
    final locationStyle = _menuItemStyle(style, height: 40).copyWith(
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      ),
      textStyle: WidgetStatePropertyAll(_label(style).copyWith(fontSize: 13)),
    );
    final location = MenuItemButton(
      style: locationStyle,
      onPressed: () async {
        await Clipboard.setData(ClipboardData(text: file.location));
        if (_active) showToastNotification(message: '已复制位置');
      },
      child: Text(file.location),
    );
    final delete = MenuItemButton(
      style: _menuItemStyle(
        style,
        height: 42,
        color: style.isDark
            ? Theme.of(context).colorScheme.error
            : const Color(0xFFCE205B),
      ),
      onPressed: enabled && !file.locked ? () => _delete(file) : null,
      child: const Text('删除'),
    );
    return MenuAnchor(
      crossAxisUnconstrained: false,
      style: _menuStyle(
        style,
        _actionWidth,
        alignment: AlignmentDirectional.bottomEnd,
      ),
      alignmentOffset: const Offset(-_actionWidth, -4),
      menuChildren: [
        SizedBox(
          width: _actionWidth - 12,
          child: SubmenuButton(
            style: itemStyle,
            submenuIcon: WidgetStatePropertyAll(
              Icon(Icons.chevron_right, size: 16, color: style.secondary),
            ),
            menuStyle: _menuStyle(
              style,
              _locationWidth,
              alignment: AlignmentDirectional.topStart,
            ),
            alignmentOffset: const Offset(-_locationWidth - 22, 0),
            menuChildren: [
              SizedBox(
                width: _locationWidth - 12,
                child: Tooltip(message: '复制位置', child: location),
              ),
            ],
            child: const Text('位置'),
          ),
        ),
        SizedBox(
          width: _actionWidth - 12,
          child: MenuItemButton(
            autofocus: true,
            style: itemStyle,
            onPressed: enabled ? () => _download(file) : null,
            child: const Text('下载'),
          ),
        ),
        SizedBox(
          width: _actionWidth - 12,
          child:
              file.locked ? Tooltip(message: '请先解锁原笔记', child: delete) : delete,
        ),
      ],
      builder: (_, menu, __) => _iconButton(
        tooltip: '更多操作：${file.name}',
        width: 36,
        height: 40,
        icon: FlowySvg(
          FlowySvgs.three_dots_s,
          size: const Size.square(20),
          color: style.secondary,
        ),
        onPressed: enabled ? () => _toggle(menu) : null,
      ),
    );
  }

  Widget _empty(CloudLibrary library, bool filtered, KnowledgeBaseStyle style) {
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
                    : _artifacts
                        ? '还没有任务产物'
                        : '还没有云端文件',
            style: style.body,
          ),
          if (filtered)
            TextButton(
              onPressed: () => _filter(() {
                _search.clear();
                _kind = _Kind.all;
                _workspace = null;
              }),
              child: const Text('清除筛选'),
            ),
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
                  AFBackButton(onPressed: back),
                  _fileIcon(file.name, style),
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
                  SizedBox(width: 36, child: _action(file, style)),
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

Widget _fileIcon(String name, KnowledgeBaseStyle style) {
  final extension = p.extension(name).toUpperCase();
  return ExcludeSemantics(
    child: SizedBox(
      width: 28,
      height: 34,
      child: Stack(
        fit: StackFit.expand,
        children: [
          SvgPicture.string(
            '''<svg viewBox="0 0 28 34" xmlns="http://www.w3.org/2000/svg">
  <path d="M5 1.5h12l8.5 8.5v19.5a3 3 0 0 1-3 3H5a3 3 0 0 1-3-3v-25a3 3 0 0 1 3-3Z M17 1.5V8a2 2 0 0 0 2 2h6.5 M7 13h12 m-12 4h12" fill="none" stroke="#000" stroke-width="1.25" stroke-linejoin="round" stroke-linecap="round"/>
</svg>''',
            colorFilter: ColorFilter.mode(
              style.isDark ? style.secondary : const Color(0xFFD5DBE2),
              BlendMode.srcIn,
            ),
          ),
          if (extension.length > 1)
            Positioned(
              bottom: 4,
              left: 4,
              right: 3,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xFF657795),
                  borderRadius: BorderRadius.circular(2),
                ),
                child: Text(
                  extension == '.MARKDOWN' ? 'MD' : extension.substring(1),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textScaler: TextScaler.noScaling,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 7,
                    height: 1.4,
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
