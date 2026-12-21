import 'package:appflowy/core/helpers/url_launcher.dart';
import 'package:appflowy/plugins/file_library/presentation/library_file.dart';
import 'package:appflowy/workspace/presentation/widgets/dialogs.dart';
import 'package:flutter/material.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';
import 'package:markdown_widget/markdown_widget.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import '../application/agent_artifacts.dart';
import '../application/agent_artifact_preview.dart';
import 'agent_local_page_preview.dart';
import 'agent_office_preview.dart';

class ArtifactCloudButton extends StatefulWidget {
  const ArtifactCloudButton({
    super.key,
    required this.item,
    required this.onSync,
    this.enabled = true,
  });
  final AgentArtifact item;
  final Future<void> Function(AgentArtifact) onSync;
  final bool enabled;
  @override
  State<ArtifactCloudButton> createState() => _ArtifactCloudButtonState();
}

class _ArtifactCloudButtonState extends State<ArtifactCloudButton> {
  final _pending = <String>{};

  @override
  Widget build(BuildContext context) {
    final key = widget.item.key;
    final busy = _pending.contains(key);
    final synced = widget.item.cloudUrl != null;
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    return IconButton(
      style: !synced && !busy && !dark
          ? IconButton.styleFrom(
              backgroundColor: theme.colorScheme.inverseSurface)
          : null,
      tooltip: synced
          ? '已同步至云端'
          : widget.item.shared
              ? '重试同步至云空间'
              : '上传至云空间（占用工作区主人的订阅空间）',
      onPressed: synced || busy || !widget.enabled
          ? null
          : () async {
              setState(() => _pending.add(key));
              try {
                await widget.onSync(widget.item);
              } catch (e) {
                if (context.mounted) {
                  showToastNotification(
                    message: '同步失败：$e',
                    type: ToastificationType.error,
                  );
                }
              } finally {
                if (mounted) setState(() => _pending.remove(key));
              }
            },
      icon: busy
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(
              synced ? Icons.cloud_done_outlined : Icons.cloud_upload_outlined,
              size: 22,
              color: synced
                  ? dark
                      ? const Color(0xFF69D590)
                      : const Color(0xFF159448)
                  : Colors.white,
            ),
    );
  }
}

class AgentArtifactPanel extends StatefulWidget {
  const AgentArtifactPanel({
    super.key,
    required this.artifacts,
    this.onClose,
    this.onRefresh,
    this.initialKey,
    this.onSync,
  });
  final List<AgentArtifact> artifacts;
  final VoidCallback? onClose;
  final VoidCallback? onRefresh;
  final String? initialKey;
  final Future<void> Function(AgentArtifact)? onSync;
  @override
  State<AgentArtifactPanel> createState() => _AgentArtifactPanelState();
}

class _AgentArtifactPanelState extends State<AgentArtifactPanel> {
  String? selectedKey;
  @override
  void initState() {
    super.initState();
    selectedKey = widget.initialKey;
  }

  @override
  void didUpdateWidget(AgentArtifactPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialKey != widget.initialKey) {
      selectedKey = widget.initialKey;
    }
  }

  @override
  Widget build(BuildContext context) {
    final entries = widget.artifacts;
    final selected = entries.where((a) => a.key == selectedKey).firstOrNull ??
        entries.firstOrNull;
    return Material(
      color: AppFlowyTheme.maybeOf(context)?.surfaceColorScheme.primary ??
          Theme.of(context).colorScheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '会话产物 · ${widget.artifacts.length}',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (widget.onRefresh != null)
                  IconButton(
                    tooltip: '刷新产物',
                    onPressed: widget.onRefresh,
                    icon: const Icon(Icons.refresh, size: 20),
                  ),
                if (widget.onClose != null)
                  IconButton(
                    tooltip: '关闭产物侧边栏',
                    onPressed: widget.onClose,
                    icon: const Icon(Icons.close, size: 20),
                  ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: entries.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.folder_open_outlined, size: 32),
                          const SizedBox(height: 12),
                          const Text(
                            '还没有文件产物',
                            style: TextStyle(fontSize: 16),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'AI 生成的文件保存后会出现在这里',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final list = ListView.builder(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        itemCount: entries.length,
                        itemBuilder: (context, i) {
                          final item = entries[i];
                          return ListTile(
                            key: ValueKey(item.key),
                            selected: item.key == selected?.key,
                            selectedTileColor: Theme.of(context)
                                .colorScheme
                                .primary
                                .withValues(alpha: .08),
                            leading: LibraryFileIcon(item.name),
                            title: Tooltip(
                              message: item.name,
                              child: Text(
                                item.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 14),
                              ),
                            ),
                            subtitle: Text(
                              '${libraryFileSize(item.size)} · ${item.cloudUrl != null ? '已同步至云端' : '本地已保存'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: widget.onSync == null
                                ? null
                                : ArtifactCloudButton(
                                    item: item,
                                    onSync: widget.onSync!,
                                  ),
                            onTap: () => setState(() => selectedKey = item.key),
                          );
                        },
                      );
                      final preview = AgentArtifactPreview(
                        key: ValueKey(selected!.key),
                        artifact: selected,
                      );
                      return Column(
                        children: [
                          SizedBox(
                            height: entries.length == 1
                                ? 80
                                : constraints.maxHeight * .27,
                            child: list,
                          ),
                          const Divider(height: 1),
                          Expanded(child: preview),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class AgentArtifactPreview extends StatefulWidget {
  const AgentArtifactPreview({
    super.key,
    required this.artifact,
    this.onSource,
    this.onClose,
  });
  final AgentArtifact artifact;
  final Future<void> Function(AgentArtifact)? onSource;
  final VoidCallback? onClose;
  @override
  State<AgentArtifactPreview> createState() => _AgentArtifactPreviewState();
}

class _AgentArtifactPreviewState extends State<AgentArtifactPreview> {
  String get _extension => p.extension(widget.artifact.name).toLowerCase();
  bool get _office => artifactOfficeExtensions.contains(_extension);
  bool get _rich => _office || artifactHtmlExtensions.contains(_extension);
  bool get _page => artifactPageExtensions.contains(_extension);

  late Future<bool> _exists = widget.artifact.file.exists();
  Future<String>? _text;
  Future<String>? _source;
  bool _showSource = false;
  String? error;
  bool saving = false;

  @override
  void didUpdateWidget(AgentArtifactPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.artifact;
    final current = widget.artifact;
    if (old.key != current.key ||
        old.file.path != current.file.path ||
        old.name != current.name ||
        old.size != current.size ||
        old.createdAt != current.createdAt) {
      _exists = current.file.exists();
      _text = null;
      _source = null;
      _showSource = false;
      error = null;
    }
  }

  Future<void> _action(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => error = '操作失败：$e');
    }
  }

  Future<void> _saveAs() async {
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final file = widget.artifact.file;
      final saved = await saveLibraryFileAs(
        widget.artifact.name,
        file.openRead(),
        localPath: file.path,
        canSave: () => mounted,
      );
      if (saved != null && mounted) {
        showToastNotification(message: '已保存：${widget.artifact.name}');
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => error = '保存失败，请检查目标文件夹是否可写后重试');
      showToastNotification(
        message: '保存失败，请检查目标文件夹是否可写后重试',
        type: ToastificationType.error,
      );
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final artifact = widget.artifact;
    final extension = _extension;
    final previewLabel = switch (extension) {
      '.docx' => 'Word',
      '.xlsx' => 'Excel',
      '.pptx' => 'PowerPoint',
      '.doc' || '.xls' || '.ppt' => '旧版 Office 文件',
      _ when artifactHtmlExtensions.contains(extension) => 'HTML · 离线预览',
      '.svg' => 'SVG · 矢量图',
      '.json' => 'JSON',
      _ => '本地文件',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 0),
          child: Row(
            children: [
              LibraryFileIcon(artifact.name, size: 24),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      artifact.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      '${libraryFileSize(artifact.size)} · $previewLabel',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (widget.onClose != null)
                IconButton(
                  tooltip: '关闭预览',
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.close),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Wrap(
            children: [
              TextButton.icon(
                onPressed: () => _action(() async {
                  if (!await afLaunchUri(
                    Uri.file(artifact.file.path),
                    context: context,
                  )) {
                    throw StateError('无法打开文件，请检查关联应用');
                  }
                }),
                icon: const Icon(Icons.open_in_new, size: 16),
                label: const Text('打开'),
              ),
              TextButton.icon(
                onPressed: saving ? null : () => _action(_saveAs),
                icon: const Icon(Icons.save_alt, size: 16),
                label: Text(saving ? '正在保存…' : '另存为'),
              ),
              if (_page)
                TextButton.icon(
                  onPressed: () => setState(() => _showSource = !_showSource),
                  icon: Icon(
                    _showSource ? Icons.visibility_outlined : Icons.code,
                    size: 16,
                  ),
                  label: Text(_showSource ? '返回预览' : '查看源码'),
                ),
              if (widget.onSource != null)
                TextButton.icon(
                  onPressed: () => _action(() => widget.onSource!(artifact)),
                  icon: const Icon(Icons.chat_bubble_outline, size: 16),
                  label: const Text('来源对话'),
                ),
            ],
          ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        const Divider(height: 1),
        Expanded(
          child: FutureBuilder<bool>(
            future: _exists,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.data != true) {
                return _notice('本地文件已移走或删除，请回到来源对话重新下载');
              }
              if (artifactImageExtensions.contains(extension)) {
                return InteractiveViewer(
                  minScale: .5,
                  maxScale: 5,
                  child: Center(
                    child: Image.file(
                      artifact.file,
                      cacheWidth: 1600,
                      errorBuilder: (_, __, ___) => _notice('图片无法预览，请使用外部应用打开'),
                    ),
                  ),
                );
              }
              if (extension == '.pdf') {
                return PdfViewer.file(
                  artifact.file.path,
                  params: PdfViewerParams(
                    errorBannerBuilder: (_, __, ___, ____) =>
                        _notice('PDF 无法预览，请打开原文件'),
                  ),
                );
              }
              if ({'.doc', '.xls', '.ppt'}.contains(extension)) {
                return _notice(
                  '请用 Office 或 WPS 打开旧版文件，另存为 DOCX、XLSX 或 PPTX 后可在这里预览。',
                );
              }
              if (_page ||
                  _office ||
                  artifactTextExtensions.contains(extension)) {
                Widget content({bool source = false, String? note}) =>
                    FutureBuilder<String>(
                      future: source
                          ? (_source ??= readArtifactText(artifact.file))
                          : (_text ??= _rich
                              ? readArtifactRich(artifact.file, extension)
                              : readArtifactText(
                                  artifact.file,
                                  formatJson: extension == '.json',
                                )),
                      builder: (context, data) {
                        if (data.connectionState != ConnectionState.done) {
                          return const Center(
                            child: CircularProgressIndicator(),
                          );
                        }
                        if (data.hasError) {
                          final failure = data.error;
                          return _notice(
                            failure is FormatException
                                ? failure.message
                                : '无法读取预览，请打开原文件',
                          );
                        }
                        if (!source && _rich) {
                          return data.data!.isEmpty
                              ? _notice('文件没有可预览的静态内容，请打开原文件')
                              : ArtifactRichPreview(
                                  html: data.data!,
                                  note: note,
                                );
                        }
                        if (extension == '.md' || extension == '.markdown') {
                          return MarkdownWidget(
                            data: data.data!,
                            padding: const EdgeInsets.all(20),
                            config:
                                (Theme.of(context).brightness == Brightness.dark
                                        ? MarkdownConfig.darkConfig
                                        : MarkdownConfig.defaultConfig)
                                    .copy(
                              configs: [
                                PConfig(
                                  textStyle: TextStyle(
                                    fontSize: 14,
                                    height: 1.65,
                                    color:
                                        Theme.of(context).colorScheme.onSurface,
                                  ),
                                ),
                                ImgConfig(
                                  builder: (_, attributes) =>
                                      Text(attributes['alt'] ?? '图片引用'),
                                ),
                                LinkConfig(
                                  onTap: (url) {
                                    final uri = Uri.tryParse(url);
                                    if (uri != null &&
                                        ['https', 'http']
                                            .contains(uri.scheme)) {
                                      _action(() async {
                                        await afLaunchUri(uri);
                                      });
                                    }
                                  },
                                ),
                              ],
                            ),
                          );
                        }
                        return SingleChildScrollView(
                          padding: const EdgeInsets.all(20),
                          child: SizedBox(
                            width: double.infinity,
                            child: SelectableText(
                              data.data!.isEmpty ? '文件内容为空' : data.data!,
                              style: const TextStyle(
                                fontSize: 14,
                                height: 1.65,
                              ),
                            ),
                          ),
                        );
                      },
                    );
                if (_showSource) return content(source: true);
                final previewKey = ValueKey(
                  (
                    artifact.key,
                    artifact.file.path,
                    artifact.size,
                    artifact.createdAt,
                    extension,
                  ),
                );
                if (_page) {
                  final fallback = Builder(
                    builder: (_) => extension == '.svg'
                        ? _notice('无法显示 SVG 图像，可查看源码或打开原文件')
                        : content(note: '当前为简版预览，部分网页样式可能不显示。'),
                  );
                  if (!AgentLocalPagePreview.available) return fallback;
                  return AgentLocalPagePreview(
                    key: previewKey,
                    file: artifact.file,
                    extension: extension,
                    fallback: fallback,
                  );
                }
                if (_office) {
                  return AgentOfficePreview(
                    key: previewKey,
                    file: artifact.file,
                    extension: extension,
                    fallback: Builder(
                      builder: (_) => content(
                        note: '当前仅显示内容。查看原始排版，请打开原文件。',
                      ),
                    ),
                  );
                }
                return content();
              }
              return _notice('此格式可用关联应用打开，原始文件已保存在本地');
            },
          ),
        ),
      ],
    );
  }

  Widget _notice(String message) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(message, textAlign: TextAlign.center),
        ),
      );
}

class ArtifactRichPreview extends StatelessWidget {
  const ArtifactRichPreview({super.key, required this.html, this.note});
  final String html;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    String css(Color color) =>
        '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}';
    return SelectionArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (note case final String message)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child:
                    Text(message, style: Theme.of(context).textTheme.bodySmall),
              ),
            HtmlWidget(
              html,
              textStyle: TextStyle(
                color: scheme.onSurface,
                fontSize: 16,
                height: 1.65,
              ),
              factoryBuilder: _OfflineArtifactFactory.new,
              onTapUrl: (_) => true,
              customStylesBuilder: (element) => switch (element.localName) {
                'section' => {
                    'padding': '12px',
                    'margin': '0 0 12px',
                    'border': '1px solid ${css(scheme.outlineVariant)}',
                    'border-radius': '8px',
                  },
                'article' => {'margin': '0 0 24px'},
                'img' => {'max-width': '100%', 'height': 'auto'},
                'table' => {'border-spacing': '0'},
                'p' when element.parent?.localName == 'td' => {'margin': '0'},
                'td' || 'th' => {
                    'border': '1px solid ${css(scheme.outlineVariant)}',
                    'padding': '6px 10px',
                    if (element.localName == 'th')
                      'background-color': css(scheme.surfaceContainerHighest),
                  },
                _ => null,
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _OfflineArtifactFactory extends WidgetFactory {
  @override
  Widget? buildImageWidget(BuildTree tree, ImageSource src) {
    final image = super.buildImageWidget(tree, src);
    if (image is! Image) return image;
    return Image(
      image: image.image,
      fit: BoxFit.contain,
      semanticLabel: image.semanticLabel,
      excludeFromSemantics: image.excludeFromSemantics,
      errorBuilder: image.errorBuilder,
      loadingBuilder: image.loadingBuilder,
    );
  }

  @override
  ImageProvider? imageProviderFromAsset(String url) => null;

  @override
  ImageProvider? imageProviderFromFileUri(String url) => null;

  @override
  ImageProvider? imageProviderFromNetwork(String url) => null;

  @override
  ImageProvider? imageProviderFromDataUri(String dataUri) =>
      isEmbeddedArtifactImage(dataUri)
          ? super.imageProviderFromDataUri(dataUri)
          : null;
}
