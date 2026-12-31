import 'dart:io';
import 'dart:typed_data';
import 'package:appflowy/plugins/file_library/presentation/library_file.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:appflowy/plugins/knowledge_base/knowledge_base_contents.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_document_detail.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_style.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy/shared/settings/rounded_dropdown.dart';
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
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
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

class AgentArtifactLibrary extends StatefulWidget {
  const AgentArtifactLibrary({
    super.key,
    this.load,
    this.delete,
    this.embedded = false,
    this.members = false,
    this.sync,
  });
  final Future<List<AgentArtifact>> Function()? load;
  final Future<void> Function(AgentArtifact)? delete;
  final bool embedded;
  final bool members;
  final Future<void> Function(AgentArtifact)? sync;
  @override
  State<AgentArtifactLibrary> createState() => _AgentArtifactLibraryState();
}

class _AgentArtifactLibraryState extends State<AgentArtifactLibrary> {
  final clearance = AgentController.accountClearance.value;
  final service = AgentService();
  final storage = AgentArtifacts();
  late Future<List<AgentArtifact>> entries = _load();
  late bool members = widget.members;
  String? selected;
  bool showDetail = false;
  bool _expanded = false;
  final _previewKey = GlobalKey();
  final _cloudButtonKey = GlobalKey();
  final _pendingFiles = <String, Future<File>>{};
  final _syncing = <String>{};
  bool cloudUnavailable = false;

  Future<List<AgentArtifact>> _load() async {
    if (widget.load != null) return widget.load!();
    final workspace = await AIChatViewService.getCurrentWorkspaceId();
    if (workspace == null) throw StateError('请先打开工作区');
    final identity = await service.identity(workspace);
    final local = await storage.list(identity);
    List<dynamic>? remote;
    try {
      remote = await service.cloudArtifacts(workspace, identity);
      cloudUnavailable = false;
    } catch (_) {
      cloudUnavailable = true;
    }
    final result = await storage.merge(identity, local, remote);
    if (await service.identity(workspace) != identity ||
        await AIChatViewService.getCurrentWorkspaceId() != workspace) {
      throw StateError('账号或工作区已切换，请重新打开全部产物');
    }
    return result;
  }

  Future<String> _workspace(AgentArtifact item) async {
    final workspace = await AIChatViewService.getCurrentWorkspaceId();
    if (workspace == null ||
        item.identity != await service.identity(workspace) ||
        !_active) {
      throw StateError('账号或工作区已切换，请重新打开产物');
    }
    return workspace;
  }

  Future<void> _sync(AgentArtifact item) async {
    if (_deleting || _syncing.contains(item.key)) return;
    setState(() => _syncing.add(item.key));
    try {
      if (widget.sync != null) {
        await widget.sync!(item);
      } else {
        final workspace = await _workspace(item);
        final url = await service.syncArtifact(
            workspace, item.identity!, item, storage);
        await _workspace(item);
        AgentController.forWorkspaceConversation(workspace, item.document)
            ?.updateArtifactCloudLink(item, url);
      }
      if (_active) _refresh();
    } finally {
      if (mounted) setState(() => _syncing.remove(item.key));
    }
  }

  // Preview and Save As can start before the same remote copy has finished.
  Future<File> _file(AgentArtifact item) => _pendingFiles.putIfAbsent(
        item.key,
        () => _loadFile(item).whenComplete(() {
          _pendingFiles.remove(item.key);
        }),
      );

  Future<File> _loadFile(AgentArtifact item) async {
    if (item.cached && (item.cloudUrl == null || await item.file.exists())) {
      if (widget.load == null) await _workspace(item);
      return item.file;
    }
    final workspace = await _workspace(item);
    final result = await storage.save(
      identity: item.identity!,
      document: item.document,
      message: item.message,
      artifact: item.metadata,
      documentName: item.documentName,
      independent: item.independent,
      download: (file) => service.downloadCloudArtifact(
        item.identity!,
        workspace,
        item.cloudUrl!,
        file,
      ),
    );
    await _workspace(item);
    return result!;
  }

  Future<Uint8List> _bytes(AgentArtifact item) async =>
      (await _file(item)).readAsBytes();

  bool? _wasActive;
  LibraryFileKind _kind = LibraryFileKind.all;
  String _query = '';
  String? _saving;
  bool _deleting = false;

  bool get _active =>
      mounted && clearance == AgentController.accountClearance.value;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = PageStackVisibility.of(context);
    if (_wasActive == false && active) {
      entries = _load();
    }
    _wasActive = active;
  }

  void _refresh() {
    setState(() {
      entries = _load();
    });
  }

  Future<void> _source(AgentArtifact artifact) async {
    if (widget.load == null) await _workspace(artifact);
    if (!mounted || !_active) return;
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
      _showMessage('操作失败：$error', error: true);
    }
  }

  void _showMessage(String message, {bool error = false}) {
    if (!mounted) return;
    showToastNotification(
      message: message,
      type: error ? ToastificationType.error : ToastificationType.success,
    );
  }

  String _downloadErrorMessage(Object error) {
    final text = '$error'
        .replaceFirst(RegExp(r'^(Bad state|Exception|FormatException):\s*'), '')
        .trim();
    if (text.isEmpty ||
        text.contains('SocketException') ||
        text.contains('Failed host lookup') ||
        text.contains('TimeoutException') ||
        text.contains('timed out')) {
      return '下载失败，请检查网络连接后重试';
    }
    return '下载失败：$text';
  }

  Future<void> _save(AgentArtifact item) async {
    if (_saving != null) return;
    setState(() => _saving = item.key);
    try {
      final File file;
      try {
        file = await _file(item);
      } catch (error) {
        if (_active) _showMessage(_downloadErrorMessage(error), error: true);
        return;
      }
      if (!_active) return;
      final saved = await saveLibraryFileAs(
        item.name,
        file.openRead(),
        localPath: file.path,
        canSave: () => _active,
      );
      if (saved != null && _active) _showMessage('下载成功：${item.name}');
    } catch (_) {
      if (_active) {
        _showMessage('保存失败，请检查目标文件夹是否可写后重试', error: true);
      }
    } finally {
      if (mounted) setState(() => _saving = null);
    }
  }

  Future<void> _delete(AgentArtifact item) async {
    if (_deleting || _syncing.contains(item.key)) return;
    final fromCloud = item.cloudUrl != null;
    setState(() => _deleting = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => ValueListenableBuilder<int>(
          valueListenable: AgentController.accountClearance,
          builder: (context, value, _) => AlertDialog(
            title: Text(fromCloud ? '删除云端产物？' : '删除本地产物？'),
            content: Text(
              value == clearance
                  ? item.shared
                      ? '将从工作区云空间删除「${item.name}」并释放占用空间。所有成员都将无法再从产物列表打开此文件。'
                      : fromCloud
                          ? '将从云空间删除「${item.name}」并释放占用空间。已有的本地副本会保留。'
                          : '将删除「${item.name}」的本地副本。来源对话和云端文件会保留。'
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
          final workspace = await _workspace(item);
          final controller = AgentController.forWorkspaceConversation(
              workspace, item.document);
          if (fromCloud) {
            if (!item.shared) {
              try {
                await _pendingFiles[item.key];
              } catch (_) {
                // A failed preview never created a local copy to retain.
              }
            }
            await _workspace(item);
            await service.deleteCloudArtifact(workspace, item);
            if (!item.shared)
              await storage.clearCloudLink(item.identity!, item);
            controller?.updateArtifactCloudLink(item, null);
          } else {
            await storage.delete(item.identity!, item);
            controller?.forgetLocalArtifact(item);
          }
        }
        if (!_active) return;
        if (!fromCloud || item.shared) {
          showDetail = false;
          _expanded = false;
        }
        _refresh();
      });
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AppFlowyTheme.maybeOf(context) ??
        (Theme.of(context).brightness == Brightness.dark
            ? AppFlowyDefaultTheme().dark()
            : AppFlowyDefaultTheme().light());
    return AppFlowyTheme(
      data: tokens,
      child: Scaffold(
        backgroundColor: Theme.of(context).brightness == Brightness.dark
            ? tokens.backgroundColorScheme.primary
            : tokens.surfaceColorScheme.primary,
        body: SafeArea(
          child: ValueListenableBuilder<int>(
            valueListenable: AgentController.accountClearance,
            builder: (context, value, _) => value != clearance
                ? const Center(child: Text('账号已切换，请重新打开全部产物'))
                : FutureBuilder<List<AgentArtifact>>(
                    future: entries,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      if (snapshot.hasError) {
                        return Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Text('无法加载本地产物'),
                              TextButton(
                                onPressed: _refresh,
                                child: const Text('重试'),
                              ),
                            ],
                          ),
                        );
                      }
                      return _browser(snapshot.requireData, tokens);
                    },
                  ),
          ),
        ),
      ),
    );
  }

  Widget _browser(List<AgentArtifact> files, AppFlowyThemeData tokens) {
    final all = files
        .where((f) => f.shared == members && (!f.shared || f.cloudUrl != null))
        .toList();
    final kinds = {
      LibraryFileKind.all,
      LibraryFileKind.document,
      LibraryFileKind.spreadsheet,
      LibraryFileKind.slides,
      LibraryFileKind.image,
      LibraryFileKind.web,
      LibraryFileKind.data,
      ...all.map((f) => libraryFileKind(f.name)),
      _kind,
    };
    final query = _query.trim().toLowerCase();
    final items = all
        .where(
          (f) =>
              (_kind == LibraryFileKind.all ||
                  libraryFileKind(f.name) == _kind) &&
              '${f.name} ${f.documentName} ${f.member}'
                  .toLowerCase()
                  .contains(query),
        )
        .toList();
    final current =
        items.where((f) => f.key == selected).firstOrNull ?? items.firstOrNull;
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 680;
        final style = KnowledgeBaseStyle.of(context);
        if (_expanded && current != null) {
          void exit() => setState(() => _expanded = false);
          return CallbackShortcuts(
            bindings: {const SingleActivator(LogicalKeyboardKey.escape): exit},
            child: Focus(
              autofocus: true,
              child: _detail(context, current, style, wide),
            ),
          );
        }
        final filters = SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          child: _filters(context, tokens, wide, kinds),
        );
        final empty = Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                all.isEmpty ? Icons.folder_open_outlined : Icons.search_off,
                size: 34,
                color: style.muted,
              ),
              const SizedBox(height: 10),
              Text(
                all.isNotEmpty
                    ? '没有匹配的产物'
                    : cloudUnavailable
                        ? '云端产物未加载'
                        : '还没有文件产物',
                style: style.body,
              ),
              if (all.isEmpty && !cloudUnavailable) ...[
                const SizedBox(height: 6),
                Text(
                  members ? '协作对话中生成的文件会出现在这里' : '私有对话中生成的文件会出现在这里',
                  textAlign: TextAlign.center,
                  style: style.label,
                ),
              ],
            ],
          ),
        );
        final list = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 4, 4),
              child: Row(
                children: [
                  if (!widget.embedded) const AFBackButton(),
                  Expanded(
                    child: widget.embedded
                        ? Text(
                            members ? '成员的产物' : '我的产物',
                            style: style.body
                                .copyWith(fontWeight: FontWeight.w600),
                          )
                        : DropdownButtonHideUnderline(
                            child: roundedDropdownButton<bool>(
                              context: context,
                              value: members,
                              dropdownColor:
                                  style.isDark ? style.surface : null,
                              items: const [
                                DropdownMenuItem(
                                  value: false,
                                  child: Text('我的产物'),
                                ),
                                DropdownMenuItem(
                                  value: true,
                                  child: Text('成员的产物'),
                                ),
                              ],
                              onChanged: (v) => setState(() {
                                members = v!;
                                selected = null;
                                _kind = LibraryFileKind.all;
                              }),
                            ),
                          ),
                  ),
                  AFIconButton(
                    tooltip: '刷新产物',
                    onPressed: _refresh,
                    icon: Icon(Icons.refresh, size: 18, color: style.secondary),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: KnowledgeBaseSearchField(
                hint: members ? '搜索文件、成员或会话' : '搜索文件名或会话',
                initialQuery: _query,
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            if (!wide) filters,
            if (cloudUnavailable)
              TextButton.icon(
                onPressed: _refresh,
                icon: const Icon(Icons.cloud_off_outlined, size: 16),
                label: const Text('云端列表加载失败，重试'),
              ),
            const SizedBox(height: 8),
            Expanded(
              child: items.isEmpty
                  ? wide
                      ? const SizedBox.shrink()
                      : empty
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      itemCount: items.length,
                      itemBuilder: (context, i) {
                        final item = items[i];
                        return ListTile(
                          key: ValueKey(item.key),
                          dense: true,
                          minTileHeight: members ? 52 : 40,
                          horizontalTitleGap: 8,
                          minLeadingWidth: 18,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(6),
                          ),
                          contentPadding:
                              const EdgeInsets.symmetric(horizontal: 8),
                          selected: wide && item == current,
                          selectedTileColor: style.controlFill,
                          leading: LibraryFileIcon(item.name),
                          subtitle: members && item.member.isNotEmpty
                              ? Text(
                                  '${item.member} · ${libraryFileSize(item.size)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: style.caption,
                                )
                              : null,
                          trailing: item.cloudUrl == null
                              ? null
                              : Tooltip(
                                  message: '云端已保存',
                                  child: Icon(
                                    Icons.cloud_done_outlined,
                                    size: 15,
                                    color: style.isDark
                                        ? const Color(0xFF69D590)
                                        : const Color(0xFF159448),
                                  ),
                                ),
                          title: Tooltip(
                            message: item.name,
                            child: Text(
                              item.name,
                              style: style.label.copyWith(color: style.primary),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          onTap: () => setState(() {
                            selected = item.key;
                            showDetail = true;
                          }),
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text('共 ${items.length} 个文件', style: style.caption),
            ),
          ],
        );
        if (!wide && (!showDetail || current == null)) return list;
        final detail =
            current == null ? empty : _detail(context, current, style, wide);
        if (!wide) {
          return PopScope(
            canPop: false,
            onPopInvokedWithResult: (popped, _) {
              if (!popped) setState(() => showDetail = false);
            },
            child: detail,
          );
        }
        return Row(
          children: [
            SizedBox(width: (box.maxWidth * .25).clamp(220, 300), child: list),
            VerticalDivider(width: 1, color: style.border),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(child: filters),
                      if (current != null)
                        AFIconButton(
                          tooltip: '放大预览',
                          onPressed: () => setState(() => _expanded = true),
                          icon: Icon(
                            Icons.fullscreen,
                            size: 22,
                            color: style.secondary,
                          ),
                        ),
                      const SizedBox(width: 12),
                    ],
                  ),
                  Divider(height: 1, color: style.border),
                  Expanded(child: detail),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _detail(
    BuildContext context,
    AgentArtifact item,
    KnowledgeBaseStyle style,
    bool wide,
  ) {
    final extension =
        p.extension(item.name).replaceFirst('.', '').toLowerCase();
    Widget property(String name, Widget value) => ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Row(
            children: [
              SizedBox(
                width: wide ? 112 : 80,
                child: Text(name, style: style.label),
              ),
              Expanded(
                child: DefaultTextStyle.merge(
                  style: style.label.copyWith(
                    color: style.primary,
                    fontWeight: FontWeight.w500,
                  ),
                  child: value,
                ),
              ),
            ],
          ),
        );

    final member = item.member.isNotEmpty
        ? item.member
        : item.mine
            ? '我'
            : '工作区成员';
    final facts = [
      property(
        '存储位置',
        Text(item.cloudUrl == null ? '本地' : '已同步至云端'),
      ),
      property(
        '生成',
        Text(
          DateFormat('yyyy-MM-dd HH:mm:ss').format(item.createdAt.toLocal()),
        ),
      ),
      property('大小', Text(libraryFileSize(item.size))),
      property(
        '类型',
        Align(
          alignment: Alignment.centerLeft,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: style.controlFill,
              borderRadius: BorderRadius.circular(5),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              child: Text(extension.isEmpty ? '文件' : extension.toUpperCase()),
            ),
          ),
        ),
      ),
      property(
        '成员',
        Row(
          children: [
            CircleAvatar(
              radius: 11,
              backgroundColor: style.controlFill,
              child: item.mine
                  ? Icon(Icons.person_rounded, size: 16, color: style.secondary)
                  : Text(
                      member.characters.first,
                      style: style.caption.copyWith(color: style.secondary),
                    ),
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(member, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
      ),
    ];
    final title = Row(
      children: [
        LibraryFileIcon(item.name, size: wide ? 34 : 26),
        const SizedBox(width: 10),
        Expanded(
          child: Tooltip(
            message: item.name,
            child: SelectionArea(
              child: Text(
                item.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: style.title.copyWith(
                  fontSize: wide ? 22 : 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ],
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!wide && !_expanded)
          AFBackButton(onPressed: () => setState(() => showDetail = false)),
        if (!wide) const Spacer(),
        ArtifactCloudButton(
          key: _cloudButtonKey,
          item: item,
          onSync: _sync,
          enabled: !_deleting,
        ),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: style.accent,
            side: BorderSide(color: style.border),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            padding: const EdgeInsets.symmetric(horizontal: 12),
          ),
          onPressed: _saving == null && !_deleting ? () => _save(item) : null,
          icon: const Icon(Icons.download_outlined, size: 18),
          label: Text(_saving == item.key ? '正在保存…' : '下载'),
        ),
        if (_expanded)
          AFIconButton(
            tooltip: '退出放大预览',
            onPressed: () => setState(() => _expanded = false),
            icon: Icon(Icons.fullscreen_exit, color: style.secondary),
          )
        else if (item.shared
            ? item.cloudUrl != null
            : item.mine && (item.cached || item.cloudUrl != null))
          AFIconButton(
            tooltip: item.cloudUrl != null ? '删除云端产物' : '删除本地产物',
            onPressed:
                _deleting || _saving == item.key || _syncing.contains(item.key)
                    ? null
                    : () => _delete(item),
            icon: Icon(Icons.delete_outline, size: 18, color: style.secondary),
          ),
      ],
    );
    final preview = KeyedSubtree(
      key: _previewKey,
      child: KnowledgeFilePreview(
        key: ValueKey((item.key, item.name, item.size, item.createdAt)),
        name: item.name,
        extension: extension,
        size: item.size,
        load: () => _bytes(item),
      ),
    );
    final inset = wide ? 24.0 : 16.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(inset, wide ? 12 : 4, inset - 6, 12),
          child: wide
              ? Row(children: [Expanded(child: title), actions])
              : Column(children: [actions, title]),
        ),
        Expanded(
          child: SingleChildScrollView(
            key: ValueKey((item.key, _expanded)),
            padding: EdgeInsets.symmetric(horizontal: inset),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_expanded)
                  preview
                else ...[
                  knowledgeDocumentSection(
                    context,
                    '基本信息',
                    Column(children: facts),
                    dense: true,
                  ),
                  knowledgeDocumentSection(
                    context,
                    '来源会话',
                    ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                        side: BorderSide(color: style.border),
                      ),
                      leading: Icon(
                        Icons.auto_awesome_outlined,
                        color: style.accent,
                      ),
                      minLeadingWidth: 22,
                      horizontalTitleGap: 12,
                      minTileHeight: 62,
                      title: Text(
                        item.documentName.isEmpty ? '未命名会话' : item.documentName,
                        style: style.body,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text('返回会话查看上下文', style: style.caption),
                      trailing: Icon(
                        Icons.keyboard_return,
                        size: 18,
                        color: style.secondary,
                      ),
                      onTap: () => _run(() => _source(item)),
                    ),
                    dense: true,
                  ),
                  knowledgeDocumentSection(
                    context,
                    '文件预览',
                    preview,
                    dense: true,
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _filters(
    BuildContext context,
    AppFlowyThemeData tokens,
    bool wide,
    Set<LibraryFileKind> kinds,
  ) {
    final ink = tokens.textColorScheme.primary;
    final muted = tokens.textColorScheme.secondary;
    return DecoratedBox(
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
            for (final kind in kinds)
              Semantics(
                selected: _kind == kind,
                child: TextButton(
                  onPressed: () => setState(() => _kind = kind),
                  style: TextButton.styleFrom(
                    foregroundColor: _kind == kind
                        ? KnowledgeBaseStyle.of(context).accent
                        : muted,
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
  }
}
