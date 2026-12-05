import 'package:appflowy/workspace/application/view/ai_chat_view_service.dart';
import 'package:appflowy/workspace/application/view/view_service.dart';
import 'package:appflowy/workspace/application/tabs/tabs_bloc.dart';
import 'package:appflowy/startup/startup.dart';
import 'package:flutter/material.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:flowy_infra/platform_extension.dart';
import 'package:appflowy/startup/plugin/plugin.dart';
import 'package:appflowy/workspace/presentation/home/page_stack_visibility.dart';
import '../application/agent_artifacts.dart';
import '../application/agent_service.dart';
import '../application/agent_controller.dart';
import 'agent_artifact_panel.dart';
import 'ai_mode_button.dart';

class AllAgentArtifactsButton extends StatelessWidget {
  const AllAgentArtifactsButton({super.key});
  @override
  Widget build(BuildContext context) => TextButton.icon(
        onPressed: () {
          if (PlatformInfo.isDesktopOrTablet) {
            getIt<TabsBloc>().add(
              TabsEvent.openPlugin(
                plugin: makePlugin(pluginType: PluginType.agentArtifacts),
              ),
            );
            return;
          }
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const AgentArtifactLibrary(),
            ),
          );
        },
        icon: const Icon(Icons.folder_open_outlined, size: 18),
        label: const Text('全部产物'),
      );
}

Future<List<AgentArtifact>> loadLocalAgentArtifacts() async {
  final workspace = await AIChatViewService.getCurrentWorkspaceId();
  if (workspace == null) throw StateError('请先打开工作区');
  final service = AgentService();
  final identity = await service.identity(workspace);
  final entries = await AgentArtifacts().list(identity);
  if (await service.identity(workspace) != identity ||
      await AIChatViewService.getCurrentWorkspaceId() != workspace) {
    throw StateError('账号或工作区已切换，请重新打开全部产物');
  }
  return entries;
}

class AgentArtifactLibrary extends StatefulWidget {
  const AgentArtifactLibrary({
    super.key,
    this.load,
    this.delete,
    this.embedded = false,
  });
  final Future<List<AgentArtifact>> Function()? load;
  final Future<void> Function(AgentArtifact)? delete;
  final bool embedded;
  @override
  State<AgentArtifactLibrary> createState() => _AgentArtifactLibraryState();
}

class _AgentArtifactLibraryState extends State<AgentArtifactLibrary> {
  final clearance = AgentController.accountClearance.value;
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  late Future<List<AgentArtifact>> entries =
      (widget.load ?? loadLocalAgentArtifacts)();
  bool? _wasActive;
  _ArtifactKind _kind = _ArtifactKind.all;
  String _query = '';
  String? _saving;
  bool _deleting = false;
  AgentArtifact? _previewed;

  bool get _active =>
      mounted && clearance == AgentController.accountClearance.value;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = PageStackVisibility.of(context);
    if (_wasActive == false && active) {
      entries = (widget.load ?? loadLocalAgentArtifacts)();
    }
    _wasActive = active;
  }

  void _refresh() {
    setState(() {
      entries = (widget.load ?? loadLocalAgentArtifacts)();
    });
  }

  Future<void> _source(AgentArtifact artifact) async {
    if (artifact.independent) {
      if (!widget.embedded) Navigator.of(context).pop();
      openIndependentAiConversation(context, artifact.document);
      return;
    }
    final result = await ViewBackendService.getView(artifact.document);
    final view =
        result.fold((view) => view, (error) => throw StateError(error.msg));
    if (!mounted || clearance != AgentController.accountClearance.value) return;
    if (PlatformInfo.isMobile && !PlatformInfo.isTablet) {
      openCreatedAiDocument(context, view.id, view.name);
    } else {
      if (!widget.embedded) Navigator.of(context).pop();
      getIt<TabsBloc>().openTab(view);
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (!_active) return;
    try {
      await action();
    } catch (error) {
      if (!mounted || clearance != AgentController.accountClearance.value) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('操作失败：$error')),
      );
    }
  }

  Future<void> _save(AgentArtifact item) async {
    setState(() => _saving = item.key);
    try {
      await _run(() => saveAgentArtifactAs(item, canSave: () => _active));
    } finally {
      if (mounted) setState(() => _saving = null);
    }
  }

  Future<void> _delete(AgentArtifact item) async {
    setState(() => _deleting = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => ValueListenableBuilder<int>(
          valueListenable: AgentController.accountClearance,
          builder: (context, value, _) => AlertDialog(
            title: const Text('删除本地产物？'),
            content: Text(
              value == clearance
                  ? '将删除「${item.name}」的本地副本，不会删除来源对话或云端文件。'
                  : '账号已切换，请重新打开产物页。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('取消'),
              ),
              if (value == clearance)
                TextButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  child: const Text('删除'),
                ),
            ],
          ),
        ),
      );
      if (confirmed != true || !_active) return;
      await _run(() async {
        final delete = widget.delete;
        if (delete != null) {
          await delete(item);
        } else {
          final workspace = await AIChatViewService.getCurrentWorkspaceId();
          if (workspace == null) throw StateError('请先打开工作区');
          final identity = await AgentService().identity(workspace);
          if (await AIChatViewService.getCurrentWorkspaceId() != workspace ||
              !_active) {
            throw StateError('账号或工作区已切换，请重新打开全部产物');
          }
          await AgentArtifacts().delete(identity, item);
        }
      });
      if (_active) _refresh();
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  void _preview(AgentArtifact item) {
    if (!_active) return;
    FocusScope.of(context).unfocus();
    setState(() => _previewed = item);
    _scaffoldKey.currentState?.openEndDrawer();
  }

  void _closePreview() => _scaffoldKey.currentState?.closeEndDrawer();

  Widget _previewDrawer(Color surface) => LayoutBuilder(
        builder: (context, constraints) {
          final item = _previewed;
          if (item == null) return const SizedBox.shrink();
          final width = constraints.maxWidth;
          return Drawer(
            semanticLabel: '产物预览',
            width: (width * .72).clamp(600.0, 1020.0),
            shape: width <= 600 ? const RoundedRectangleBorder() : null,
            backgroundColor: surface,
            surfaceTintColor: Colors.transparent,
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              child: ValueListenableBuilder<int>(
                valueListenable: AgentController.accountClearance,
                builder: (_, value, __) => value != clearance
                    ? Stack(
                        children: [
                          const Center(child: Text('账号已切换，请关闭预览')),
                          Align(
                            alignment: AlignmentDirectional.topEnd,
                            child: IconButton(
                              tooltip: '关闭预览',
                              onPressed: _closePreview,
                              icon: const Icon(Icons.close),
                            ),
                          ),
                        ],
                      )
                    : AgentArtifactPreview(
                        key: ValueKey(item.key),
                        artifact: item,
                        onClose: _closePreview,
                        onSource: (_) async {
                          _closePreview();
                          await _run(() => _source(item));
                        },
                      ),
              ),
            ),
          );
        },
      );

  @override
  Widget build(BuildContext context) {
    final material = Theme.of(context);
    final tokens = AppFlowyTheme.maybeOf(context) ??
        (material.brightness == Brightness.dark
            ? AppFlowyDefaultTheme().dark()
            : AppFlowyDefaultTheme().light());
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: tokens.surfaceColorScheme.primary,
      endDrawer: _previewDrawer(tokens.surfaceColorScheme.primary),
      endDrawerEnableOpenDragGesture: false,
      drawerScrimColor: const Color(0x52000000),
      body: SafeArea(
        child: ValueListenableBuilder<int>(
          valueListenable: AgentController.accountClearance,
          builder: (context, value, _) => LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 800;
              final gutter = wide ? 28.0 : 16.0;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding:
                        EdgeInsets.fromLTRB(gutter, wide ? 8 : 12, gutter, 0),
                    child: Row(
                      children: [
                        if (!widget.embedded) const BackButton(),
                        Icon(
                          Icons.note_add_outlined,
                          size: 24,
                          color: tokens.textColorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '产物',
                            style: TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w700,
                              color: tokens.textColorScheme.primary,
                            ),
                          ),
                        ),
                        if (value == clearance)
                          IconButton(
                            tooltip: '刷新产物',
                            color: tokens.textColorScheme.secondary,
                            icon: const Icon(Icons.refresh, size: 18),
                            onPressed: _refresh,
                          ),
                      ],
                    ),
                  ),
                  if (value != clearance)
                    const Expanded(
                      child: Center(child: Text('账号已切换，请重新打开全部产物')),
                    )
                  else ...[
                    Padding(
                      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 12),
                      child: Text(
                        '智能体在各个会话中生成的文件，都会汇总在这里',
                        style: TextStyle(
                          color: tokens.textColorScheme.secondary,
                          fontSize: 14,
                        ),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 12),
                      child: _toolbar(tokens, wide),
                    ),
                    Divider(height: 1, color: tokens.borderColorScheme.primary),
                    Expanded(
                      child: FutureBuilder<List<AgentArtifact>>(
                        future: entries,
                        builder: (context, snapshot) {
                          if (snapshot.hasData) {
                            return _results(
                              snapshot.data!,
                              tokens,
                              wide,
                              gutter,
                            );
                          }
                          return Center(
                            child: snapshot.hasError
                                ? Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Text('无法加载本地产物'),
                                      TextButton(
                                        onPressed: _refresh,
                                        child: const Text('重试'),
                                      ),
                                    ],
                                  )
                                : const CircularProgressIndicator(),
                          );
                        },
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _toolbar(AppFlowyThemeData tokens, bool wide) {
    final ink = tokens.textColorScheme.primary;
    final muted = tokens.textColorScheme.secondary;
    final selectedInk = Theme.of(context).brightness == Brightness.dark
        ? tokens.textColorScheme.successHover
        : tokens.textColorScheme.success;
    final filters = DecoratedBox(
      decoration: BoxDecoration(
        color: ink.withValues(alpha: .055),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Wrap(
          spacing: wide ? 2 : 0,
          runSpacing: 2,
          children: [
            for (final kind in _ArtifactKind.values)
              Semantics(
                selected: _kind == kind,
                child: TextButton(
                  onPressed: () => setState(() => _kind = kind),
                  style: TextButton.styleFrom(
                    foregroundColor: _kind == kind ? selectedInk : muted,
                    overlayColor: ink,
                    backgroundColor: _kind == kind
                        ? tokens.surfaceColorScheme.primary
                        : null,
                    padding: EdgeInsets.symmetric(
                      horizontal: wide ? 12 : 5,
                      vertical: 5,
                    ),
                    minimumSize: const Size(0, 30),
                    tapTargetSize: wide
                        ? MaterialTapTargetSize.shrinkWrap
                        : MaterialTapTargetSize.padded,
                    visualDensity: VisualDensity.standard,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(7),
                    ),
                  ),
                  child: Text(kind.label),
                ),
              ),
          ],
        ),
      ),
    );
    final search = TextField(
      onChanged: (value) => setState(() => _query = value.trim().toLowerCase()),
      style: TextStyle(color: ink, fontSize: 14),
      decoration: InputDecoration(
        hintText: '搜索文件名或对话',
        hintStyle: TextStyle(color: muted),
        prefixIcon: Icon(Icons.search, size: 18, color: muted),
        prefixIconConstraints: const BoxConstraints(minWidth: 36),
        isDense: true,
        filled: true,
        fillColor: tokens.surfaceColorScheme.primary,
        contentPadding: const EdgeInsets.symmetric(vertical: 6, horizontal: 10),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(7),
          borderSide: BorderSide(color: ink.withValues(alpha: .17)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(7),
          borderSide: BorderSide(color: muted),
        ),
      ),
    );
    return wide
        ? Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(child: filters),
              const SizedBox(width: 20),
              SizedBox(width: 260, child: search),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: filters,
              ),
              const SizedBox(height: 8),
              search,
            ],
          );
  }

  Widget _results(
    List<AgentArtifact> artifacts,
    AppFlowyThemeData tokens,
    bool wide,
    double gutter,
  ) {
    final filtered = artifacts.where((item) {
      return (_kind == _ArtifactKind.all ||
              _artifactKind(item.name) == _kind) &&
          '${item.name} ${item.documentName}'.toLowerCase().contains(_query);
    }).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final cutoff = DateTime.now().subtract(const Duration(days: 30));
    final olderIndex =
        filtered.indexWhere((item) => item.createdAt.isBefore(cutoff));
    final recentCount = olderIndex < 0 ? filtered.length : olderIndex;
    final dateFormat = DateFormat('yyyy-MM-dd HH:mm');
    final muted = tokens.textColorScheme.secondary;
    final sectionStyle = TextStyle(color: muted, fontSize: 12);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(gutter + 8, 12, gutter + 8, 8),
          child: Text('共 ${filtered.length} 个文件', style: sectionStyle),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.folder_open_outlined,
                          size: 30,
                          color: muted,
                        ),
                        const SizedBox(height: 10),
                        Text(artifacts.isEmpty ? '还没有文件产物' : '没有匹配的产物'),
                        const SizedBox(height: 4),
                        Text(
                          artifacts.isEmpty
                              ? 'AI 生成的文件保存后会出现在这里'
                              : '试试其他关键词或切换分类',
                          textAlign: TextAlign.center,
                          style: sectionStyle,
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 16),
                  itemCount: filtered.length,
                  itemBuilder: (context, index) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (index == 0 || index == recentCount)
                        Padding(
                          padding:
                              EdgeInsets.fromLTRB(8, index == 0 ? 4 : 16, 8, 6),
                          child: Text(
                            index < recentCount ? '最近 30 天' : '更早',
                            style: sectionStyle.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      _fileRow(filtered[index], dateFormat, tokens, wide),
                    ],
                  ),
                ),
        ),
      ],
    );
  }

  Widget _fileRow(
    AgentArtifact item,
    DateFormat dateFormat,
    AppFlowyThemeData tokens,
    bool wide,
  ) {
    final ink = tokens.textColorScheme.primary;
    final muted = tokens.textColorScheme.secondary;
    final source = item.documentName.isEmpty ? '来源对话' : item.documentName;
    final conversation = Tooltip(
      message: source,
      child: TextButton(
        onPressed: () => _run(() => _source(item)),
        style: TextButton.styleFrom(
          foregroundColor: muted,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          minimumSize: const Size(0, 36),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.chat_bubble_outline, size: 14),
            const SizedBox(width: 5),
            Flexible(
              child: Text(source, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
      ),
    );
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                hoverColor: ink.withValues(alpha: .05),
                focusColor: ink.withValues(alpha: .12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                dense: true,
                minLeadingWidth: 32,
                leading: Icon(
                  _artifactKind(item.name) == _ArtifactKind.web
                      ? Icons.integration_instructions_outlined
                      : artifactIcon(item.name),
                  color: tokens.textColorScheme.info,
                  size: 30,
                ),
                title: Tooltip(
                  message: item.name,
                  child: Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                subtitle: Text(
                  '${artifactSize(item.size)} · ${dateFormat.format(item.createdAt.toLocal())}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: muted, fontSize: 12),
                ),
                onTap: () => _preview(item),
              ),
              if (!wide)
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 50),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: conversation,
                  ),
                ),
            ],
          ),
        ),
        if (wide)
          SizedBox(
            width: 224,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: conversation,
            ),
          ),
        IconButton(
          tooltip: _saving == item.key ? '正在保存…' : '下载（另存为）',
          color: muted,
          onPressed: _saving == null ? () => _save(item) : null,
          icon: _saving == item.key
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.download_outlined, size: 18),
        ),
        IconButton(
          tooltip: '删除本地产物',
          color: muted,
          onPressed: _deleting ? null : () => _delete(item),
          icon: const Icon(Icons.delete_outline, size: 18),
        ),
      ],
    );
  }
}

enum _ArtifactKind {
  all('全部'),
  document('文档'),
  spreadsheet('表格'),
  slides('演示文稿'),
  image('图片'),
  web('网页'),
  data('数据');

  const _ArtifactKind(this.label);
  final String label;
}

_ArtifactKind _artifactKind(String name) =>
    switch (p.extension(name).toLowerCase()) {
      '.doc' ||
      '.docx' ||
      '.odt' ||
      '.pdf' ||
      '.txt' ||
      '.md' ||
      '.markdown' ||
      '.rtf' =>
        _ArtifactKind.document,
      '.xls' ||
      '.xlsx' ||
      '.xlsm' ||
      '.ods' ||
      '.csv' ||
      '.tsv' =>
        _ArtifactKind.spreadsheet,
      '.ppt' || '.pptx' || '.odp' || '.key' => _ArtifactKind.slides,
      '.png' ||
      '.jpg' ||
      '.jpeg' ||
      '.gif' ||
      '.webp' ||
      '.svg' ||
      '.bmp' ||
      '.ico' ||
      '.avif' ||
      '.heic' ||
      '.tif' ||
      '.tiff' =>
        _ArtifactKind.image,
      '.html' || '.htm' || '.xhtml' => _ArtifactKind.web,
      '.json' ||
      '.jsonl' ||
      '.xml' ||
      '.yaml' ||
      '.yml' ||
      '.toml' ||
      '.sql' ||
      '.parquet' =>
        _ArtifactKind.data,
      _ => _ArtifactKind.all,
    };
