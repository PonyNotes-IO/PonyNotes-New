import 'package:appflowy/plugins/knowledge_base/knowledge_base_service.dart';
import 'package:appflowy/plugins/knowledge_base/knowledge_base_style.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:flowy_svg/flowy_svg.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:markdown_widget/markdown_widget.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

class KnowledgeBaseWikiDetail extends StatefulWidget {
  const KnowledgeBaseWikiDetail({
    super.key,
    required this.page,
    required this.pages,
    required this.previousTitle,
    required this.onBack,
    required this.onOpenPage,
    required this.onOpenSource,
    required this.onOpenGraph,
    required this.base,
    required this.service,
    required this.onSaved,
    required this.onHistory,
    required this.onDelete,
  });

  final Map<String, dynamic> page;
  final List<Map<String, dynamic>> pages;
  final String? previousTitle;
  final VoidCallback? onBack;
  final ValueChanged<Map<String, dynamic>> onOpenPage;
  final ValueChanged<String> onOpenSource;
  final VoidCallback onOpenGraph;
  final KnowledgeBase base;
  final KnowledgeBaseService service;
  final ValueChanged<String>? onSaved;
  final VoidCallback onHistory;
  final VoidCallback? onDelete;

  @override
  State<KnowledgeBaseWikiDetail> createState() =>
      _KnowledgeBaseWikiDetailState();
}

class _KnowledgeBaseWikiDetailState extends State<KnowledgeBaseWikiDetail> {
  bool _editing = false;

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    final page = widget.page;
    final pages = widget.pages;
    final title = page['title'] as String;
    final type = switch (page['page_type']) {
      'concept' => kbText(context, '概念', 'Concept'),
      'entity' => kbText(context, '实体', 'Entity'),
      'summary' => kbText(context, '摘要', 'Summary'),
      'synthesis' => kbText(context, '综合', 'Synthesis'),
      'comparison' => kbText(context, '对比', 'Comparison'),
      _ => null,
    };
    final version = page['version'];
    final aliases = (page['aliases'] as List? ?? const []).whereType<String>();
    final metadata = Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (_editing && widget.onSaved != null)
          _badge(style, kbText(context, '编辑中', 'Editing'), editing: true),
        if (type != null) _badge(style, type, icon: Icons.lightbulb_outline),
        if (version is int && version > 0) _badge(style, 'V$version'),
        for (final alias in aliases)
          if (alias.trim().isNotEmpty) _badge(style, alias, icon: Icons.link),
      ],
    );
    final onSaved = widget.onSaved;
    if (_editing && onSaved != null) {
      return KnowledgeBaseWikiEditor(
        base: widget.base,
        service: widget.service,
        page: page,
        metadata: metadata,
        onCancel: () => setState(() => _editing = false),
        onSaved: onSaved,
      );
    }
    final updated = DateTime.tryParse(page['updated_at'] as String? ?? '');
    final summary = (page['summary'] as String? ?? '').trim();
    var content = page['content'] as String? ?? '';
    final heading =
        RegExp(r'^(?:[ \t]*\r?\n)* {0,3}#[ \t]+([^\r\n]+)(?:\r?\n|$)')
            .firstMatch(content);
    if (heading
            ?.group(1)
            ?.replaceFirst(RegExp(r'[ \t]+#+[ \t]*$'), '')
            .trim() ==
        title.trim()) {
      content = content.substring(heading!.end);
    }

    final bySlug = {for (final page in pages) page['id'] as String: page};
    final backlinks = [
      for (final candidate in pages)
        if (candidate['id'] != page['id'] &&
            (candidate['out_links'] as List? ?? const []).contains(page['id']))
          (candidate['title'] as String, () => widget.onOpenPage(candidate)),
    ];
    final sources = [
      for (final source in (page['sources'] as List? ?? const [])
          .cast<Map<String, dynamic>>())
        (
          source['title'] as String? ?? source['id'] as String,
          () => widget.onOpenSource(source['id'] as String)
        ),
    ];
    final linkStyle = TextStyle(
      color: style.accent,
      decoration: TextDecoration.underline,
      decorationStyle: TextDecorationStyle.dotted,
      decorationColor: style.accent,
    );
    final markdown = (style.isDark
            ? MarkdownConfig.darkConfig
            : MarkdownConfig.defaultConfig)
        .copy(
      configs: [
        PConfig(textStyle: style.body.copyWith(height: 1.65)),
        _WikiH2Config(
          style: style.title.copyWith(
            fontSize: 23,
            height: 1.3,
            fontWeight: FontWeight.w700,
          ),
        ),
        ImgConfig(builder: (_, attributes) => Text(attributes['alt'] ?? '')),
        LinkConfig(
          style: linkStyle,
          onTap: (value) async {
            final uri = Uri.tryParse(value);
            if (uri == null) return;
            if (uri.scheme == 'wiki') {
              final target = bySlug[uri.queryParameters['page']];
              if (target != null) widget.onOpenPage(target);
            } else if ((uri.scheme == 'https' || uri.scheme == 'http') &&
                uri.host.isNotEmpty) {
              await launchUrl(uri);
            }
          },
        ),
      ],
    );
    final generator = MarkdownGenerator(inlineSyntaxList: [_WikiLink(bySlug)]);

    return ListView(
      padding: const EdgeInsets.fromLTRB(28, 20, 28, 32),
      children: [
        if (widget.onBack != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: widget.onBack,
              icon: const Icon(Icons.arrow_back, size: 16),
              label:
                  Text(widget.previousTitle ?? kbText(context, '返回', 'Back')),
              style: TextButton.styleFrom(foregroundColor: style.secondary),
            ),
          ),
        LayoutBuilder(
          builder: (context, constraints) {
            final heading = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: style.title.copyWith(
                    fontSize: 28,
                    height: 1.25,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                metadata,
              ],
            );
            final tools = Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 4,
                  children: [
                    for (final (name, label, press) in [
                      if (widget.onDelete != null)
                        (
                          'edit',
                          page['editable_content'] == false
                              ? kbText(
                                  context,
                                  '此手动页面暂不支持编辑',
                                  'Editing is unavailable for this manual page',
                                )
                              : page['truncated'] == true
                                  ? kbText(
                                      context,
                                      '正文过长，无法在预览中编辑',
                                      'The full page is too long to edit here',
                                    )
                                  : kbText(context, '编辑页面', 'Edit page'),
                          onSaved == null
                              ? null
                              : () => setState(() => _editing = true)
                        ),
                      (
                        'history',
                        kbText(context, '版本历史', 'Version history'),
                        widget.onHistory
                      ),
                      (
                        'graph',
                        kbText(context, '在图谱中查看', 'View in graph'),
                        widget.onOpenGraph
                      ),
                      if (widget.onDelete != null)
                        (
                          'delete',
                          kbText(context, '删除页面', 'Delete page'),
                          widget.onDelete
                        ),
                    ])
                      AFIconButton(
                        tooltip: label,
                        onPressed: press,
                        style: IconButton.styleFrom(
                          fixedSize: const Size.square(34),
                          minimumSize: Size.zero,
                          padding: EdgeInsets.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: SvgPicture.asset(
                          'assets/images/icons/wiki-$name.svg',
                          width: 18,
                          height: 18,
                          colorFilter: ColorFilter.mode(
                            press == null
                                ? Theme.of(context).disabledColor
                                : style.muted,
                            BlendMode.srcIn,
                          ),
                        ),
                      ),
                  ],
                ),
                if (updated != null)
                  Text(
                    DateFormat('yyyy/MM/dd HH:mm:ss').format(updated.toLocal()),
                    style: style.caption,
                  ),
              ],
            );
            if (constraints.maxWidth < 340) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [heading, const SizedBox(height: 6), tools],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: heading),
                const SizedBox(width: 12),
                tools,
              ],
            );
          },
        ),
        if (summary.isNotEmpty) ...[
          const SizedBox(height: 12),
          MarkdownBlock(
            data: summary,
            generator: generator,
            config: markdown.copy(
              configs: [
                PConfig(textStyle: style.body.copyWith(color: style.secondary)),
              ],
            ),
          ),
        ],
        const SizedBox(height: 20),
        if (content.trim().isEmpty)
          Text(
            kbText(context, '此页面暂无正文。', 'This page has no content yet.'),
            style: style.label,
          )
        else
          MarkdownBlock(data: content, config: markdown, generator: generator),
        if (page['truncated'] == true)
          Text(
            kbText(
              context,
              '预览内容较长，已截取前半部分。',
              'This preview has been shortened.',
            ),
            style: style.label,
          ),
        if (backlinks.isNotEmpty || sources.isNotEmpty) ...[
          const SizedBox(height: 20),
          Divider(color: style.border),
          const SizedBox(height: 12),
          if (backlinks.isNotEmpty)
            _linkRow(
              style,
              linkStyle,
              kbText(context, '被链接', 'Linked from'),
              backlinks,
            ),
          if (sources.isNotEmpty)
            _linkRow(
              style,
              linkStyle,
              kbText(context, '来源文档', 'Sources'),
              sources,
            ),
        ],
      ],
    );
  }

  Widget _badge(
    KnowledgeBaseStyle style,
    String label, {
    IconData? icon,
    bool editing = false,
  }) =>
      DecoratedBox(
        decoration: BoxDecoration(
          color: editing ? Colors.green.withAlpha(36) : style.fill,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: style.border),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 14, color: style.secondary),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  label,
                  style: editing
                      ? style.label.copyWith(
                          color: style.isDark
                              ? Colors.green.shade200
                              : Colors.green.shade900,
                          fontWeight: FontWeight.w600,
                        )
                      : style.label,
                ),
              ),
            ],
          ),
        ),
      );

  Widget _linkRow(
    KnowledgeBaseStyle style,
    TextStyle linkStyle,
    String label,
    List<(String, VoidCallback)> links,
  ) =>
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 84,
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(label, style: style.label),
            ),
          ),
          Expanded(
            child: Wrap(
              spacing: 14,
              children: [
                for (final (title, open) in links)
                  TextButton(
                    onPressed: open,
                    style: TextButton.styleFrom(
                      foregroundColor: style.accent,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(title, style: linkStyle),
                  ),
              ],
            ),
          ),
        ],
      );
}

class _WikiH2Config extends H2Config {
  const _WikiH2Config({required super.style});

  @override
  HeadingDivider? get divider => null;
}

class _WikiLink extends md.InlineSyntax {
  _WikiLink(this.pages)
      : super(r'\[\[([^|\]\r\n]+)(?:\|([^\]\r\n]*))?\]\]', startCharacter: 91);

  final Map<String, Map<String, dynamic>> pages;

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final slug = match[1]!.trim();
    final page = pages[slug];
    final alias = match[2]?.trim();
    final label = alias != null && alias.isNotEmpty
        ? alias
        : page?['title'] as String? ?? slug;
    parser.addNode(
      page == null
          ? md.Text(label)
          : (md.Element.text('a', label)
            ..attributes['href'] = Uri(
              scheme: 'wiki',
              queryParameters: {'page': slug},
            ).toString()),
    );
    return true;
  }
}

class _WikiDirectory {
  final folders = <String, _WikiDirectory>{};
  final pages = <Map<String, dynamic>>[];
  int count = 0;
}

class KnowledgeBaseWikiTree extends StatefulWidget {
  const KnowledgeBaseWikiTree({
    super.key,
    required this.pages,
    required this.emptyFolders,
    required this.collapsed,
    required this.searching,
    required this.selectedId,
    required this.onOpen,
  });

  final List<Map<String, dynamic>> pages;
  final Iterable<String> emptyFolders;
  final Set<String> collapsed;
  final bool searching;
  final String? selectedId;
  final ValueChanged<Map<String, dynamic>> onOpen;

  @override
  State<KnowledgeBaseWikiTree> createState() => _KnowledgeBaseWikiTreeState();
}

class _KnowledgeBaseWikiTreeState extends State<KnowledgeBaseWikiTree> {
  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    final root = _WikiDirectory();
    for (final page in widget.pages) {
      var directory = root;
      final path =
          (page['category_path'] as List? ?? const []).whereType<String>();
      for (final segment in path) {
        directory = directory.folders.putIfAbsent(segment, _WikiDirectory.new);
        directory.count++;
      }
      directory.pages.add(page);
    }
    for (final name in widget.emptyFolders) {
      root.folders.putIfAbsent(name, _WikiDirectory.new);
    }
    final rows = <(int, String, _WikiDirectory?, Map<String, dynamic>?)>[];
    void addChildren(_WikiDirectory directory, int depth, String parent) {
      for (final entry in directory.folders.entries) {
        final path = '$parent/${entry.key}';
        rows.add((depth, path, entry.value, null));
        if (widget.searching || !widget.collapsed.contains(path)) {
          addChildren(entry.value, depth + 1, path);
        }
      }
      for (final page in directory.pages) {
        rows.add((depth, '', null, page));
      }
    }

    addChildren(root, 0, '');
    return ListView.builder(
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final (depth, path, folder, page) = rows[index];
        final expanded = widget.searching || !widget.collapsed.contains(path);
        final selected = page != null && page['id'] == widget.selectedId;
        final active = selected ? style.accent : style.primary;
        final label = page?['title'] as String? ?? path.split('/').last;
        return Semantics(
          button: true,
          expanded: folder != null ? expanded : null,
          selected: page != null ? selected : null,
          child: Material(
            borderRadius: BorderRadius.circular(6),
            color: selected ? style.fill : Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: page != null
                  ? () => widget.onOpen(page)
                  : widget.searching
                      ? null
                      : () => setState(() {
                            if (!widget.collapsed.remove(path)) {
                              widget.collapsed.add(path);
                            }
                          }),
              child: Padding(
                padding: EdgeInsetsDirectional.fromSTEB(
                  3 + depth.clamp(0, 8) * 12.0,
                  7,
                  6,
                  7,
                ),
                child: Row(
                  children: [
                    Icon(
                      folder == null
                          ? Icons.lightbulb_outline
                          : expanded
                              ? Icons.expand_more
                              : Icons.chevron_right,
                      size: 16,
                      color: selected ? style.accent : style.muted,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style.label.copyWith(
                          color: active,
                          fontWeight: folder != null || selected
                              ? FontWeight.w600
                              : null,
                        ),
                      ),
                    ),
                    if (folder != null)
                      Text('${folder.count}', style: style.caption),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class KnowledgeBaseWikiEditor extends StatefulWidget {
  const KnowledgeBaseWikiEditor({
    super.key,
    required this.base,
    required this.service,
    required this.onSaved,
    required this.onCancel,
    this.folder = false,
    this.summary = false,
    this.page,
    this.metadata,
  });

  final KnowledgeBase base;
  final KnowledgeBaseService service;
  final ValueChanged<String> onSaved;
  final VoidCallback onCancel;
  final bool folder;
  final bool summary;
  final Map<String, dynamic>? page;
  final Widget? metadata;

  @override
  State<KnowledgeBaseWikiEditor> createState() =>
      _KnowledgeBaseWikiEditorState();
}

class _KnowledgeBaseWikiEditorState extends State<KnowledgeBaseWikiEditor> {
  final _form = GlobalKey<FormState>();
  late final _title =
      TextEditingController(text: widget.page?['title'] as String?);
  late final _summary =
      TextEditingController(text: widget.page?['summary'] as String?);
  late final _content =
      TextEditingController(text: widget.page?['content'] as String?);
  late final _requestId = const Uuid().v4();
  bool _saving = false;
  Object? _error;

  @override
  void dispose() {
    _title.dispose();
    _summary.dispose();
    _content.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final result = await widget.service.post(
        widget.page != null
            ? 'wiki_update_page'
            : widget.folder
                ? 'wiki_create_folder'
                : 'wiki_create_page',
        {
          ...widget.base.target,
          'title': _title.text.trim(),
          if (!widget.folder) ...{
            if (widget.page case final page?) ...{
              'slug': page['id'],
              'version': page['version'],
              'summary': _summary.text,
            } else ...{
              'request_id': _requestId,
              'page_type': widget.summary ? 'summary' : 'concept',
            },
            'content': _content.text,
          },
        },
      );
      if (mounted) widget.onSaved(result['id'] as String);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = KnowledgeBaseStyle.of(context);
    final editing = widget.page != null;
    InputDecoration field(String label) => editing
        ? InputDecoration(
            labelText: label,
            floatingLabelBehavior: FloatingLabelBehavior.never,
            filled: true,
            fillColor: style.surface,
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: style.border),
            ),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            counterText: '',
          )
        : InputDecoration(labelText: label);
    final buttonShape =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(8));
    final cancelLabel = Text(kbText(context, '取消', 'Cancel'));
    final cancel = editing
        ? OutlinedButton(
            onPressed: _saving ? null : widget.onCancel,
            style: OutlinedButton.styleFrom(
              shape: buttonShape,
              foregroundColor: style.primary,
            ),
            child: cancelLabel,
          )
        : TextButton(
            onPressed: _saving ? null : widget.onCancel,
            child: cancelLabel,
          );
    final submit = FilledButton(
      onPressed: _saving ? null : _submit,
      style: editing
          ? FilledButton.styleFrom(
              shape: buttonShape,
              backgroundColor: style.accent,
              foregroundColor: style.isDark ? Colors.black : Colors.white,
            )
          : null,
      child: Text(
        editing
            ? (_saving
                ? kbText(context, '保存中…', 'Saving…')
                : kbText(context, '保存', 'Save'))
            : (_saving
                ? kbText(context, '正在创建…', 'Creating…')
                : kbText(context, '创建', 'Create')),
      ),
    );
    final error = _error == null
        ? null
        : Text(
            kbError(context, _error),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          );
    final form = Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          TextFormField(
            controller: _title,
            enabled: !_saving,
            autofocus: true,
            maxLength: editing ? 512 : 100,
            style: editing
                ? style.title
                    .copyWith(fontSize: 28, fontWeight: FontWeight.w700)
                : null,
            decoration: field(
              widget.folder
                  ? kbText(context, '目录名称', 'Folder name')
                  : kbText(context, '标题', 'Title'),
            ),
            validator: (value) {
              final name = value?.trim() ?? '';
              if (name.isEmpty) {
                return kbText(context, '请输入名称。', 'Enter a name.');
              }
              if (widget.folder &&
                  (RegExp(r'[/\\｜|／]').hasMatch(name) ||
                      name == '.' ||
                      name == '..')) {
                return kbText(
                  context,
                  '目录名称不能包含路径分隔符。',
                  'Use a single folder name.',
                );
              }
              return null;
            },
            onFieldSubmitted: widget.folder ? (_) => _submit() : null,
          ),
          if (editing) ...[
            const SizedBox(height: 12),
            OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              overflowSpacing: 8,
              children: [
                if (widget.metadata case final metadata?) metadata,
                Wrap(spacing: 8, children: [submit, cancel]),
              ],
            ),
            if (error != null) error,
            const SizedBox(height: 12),
            TextFormField(
              controller: _summary,
              enabled: !_saving,
              maxLines: null,
              decoration: field(kbText(context, '摘要', 'Summary')),
            ),
            const SizedBox(height: 16),
          ],
          if (!widget.folder)
            TextFormField(
              controller: _content,
              enabled: !_saving,
              minLines: 5,
              maxLines: editing ? null : 12,
              decoration: field('Markdown'),
              validator: (value) => (value?.runes.length ?? 0) > 200000
                  ? kbText(
                      context,
                      '正文超过 20 万字符。',
                      'The content exceeds 200,000 characters.',
                    )
                  : null,
            ),
          if (!editing && error != null) error,
        ],
      ),
    );
    if (editing) {
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(28, 20, 28, 32),
        child: form,
      );
    }
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        scrollable: true,
        title: Text(
          widget.folder
              ? kbText(context, '新建目录', 'New folder')
              : kbText(context, '新建页面', 'New page'),
        ),
        content: SizedBox(width: widget.folder ? 320 : 520, child: form),
        actions: [cancel, submit],
      ),
    );
  }
}
