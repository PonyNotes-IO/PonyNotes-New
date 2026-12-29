import 'package:appflowy/plugins/database/grid/presentation/layout/published_grid.dart';
import 'package:appflowy/plugins/database/widgets/published_board_calendar.dart';
import 'package:appflowy/plugins/database/widgets/published_table_gallery.dart';
import 'package:appflowy/shared/af_icon_button.dart';
import 'package:appflowy/workspace/application/settings/appearance/base_appearance.dart';
import 'package:appflowy_editor/appflowy_editor.dart'
    hide QuoteBlockComponentBuilder, QuoteBlockKeys;
import 'package:appflowy_editor_plugins/appflowy_editor_plugins.dart';
import 'package:flowy_infra/theme_extension.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'editor_plugins/bulleted_list/bulleted_list_icon.dart';
import 'editor_plugins/quote/quote_block_component.dart';
import 'editor_plugins/todo_list/todo_list_icon.dart';

const _embed = 'published_embed';

/// A single scrollable editor for an already projected public page node.
class PublishedEditor extends StatefulWidget {
  const PublishedEditor({
    super.key,
    required this.document,
    required this.onOpenAsset,
    this.mediaPreview,
  });

  final Map<String, dynamic> document;
  final void Function(String url, bool image) onOpenAsset;
  final Widget Function(String url, bool video)? mediaPreview;

  @override
  State<PublishedEditor> createState() => _PublishedEditorState();
}

class _PublishedEditorState extends State<PublishedEditor> {
  final _links = <Uri, TapGestureRecognizer>{};
  final _focus = FocusNode();
  double _endSpace = 0;
  final _collapsed = <Node, bool>{};
  late EditorState _editor = _createEditor();

  EditorState _createEditor() {
    final document = Document.fromJson({'document': widget.document});
    // Expose text embeds to the editor's own selection and copy services.
    void prepare(Node node) {
      if (node.type == _embed) {
        final snapshot = node.attributes['snapshot'] as Map;
        if (snapshot['layout'] == 'code') {
          final language = (snapshot['language'] as String?)?.toLowerCase();
          node.updateAttributes({
            'delta': snapshot['delta'],
            'language': language != 'auto' &&
                    defaultCodeBlockSupportedLanguages.contains(language)
                ? language
                : 'plaintext',
          });
        } else if (snapshot['layout'] == 'callout') {
          node.updateAttributes({'delta': snapshot['delta']});
        }
      }
      node.children.forEach(prepare);
    }

    prepare(document.root);
    final editor = EditorState(document: document);
    editor.selectionNotifier.addListener(() {
      if (editor.selection != null && !_focus.hasFocus) _focus.requestFocus();
    });
    return editor;
  }

  @override
  void didUpdateWidget(PublishedEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.document != widget.document) {
      _disposeEditor();
      _editor = _createEditor();
    }
  }

  void _disposeEditor() {
    _editor.dispose();
    _collapsed.clear();
    for (final recognizer in _links.values) {
      recognizer.dispose();
    }
    _links.clear();
  }

  @override
  void dispose() {
    _disposeEditor();
    _focus.dispose();
    super.dispose();
  }

  void _copy(EditorState editor) {
    final selection = editor.selection?.normalized;
    if (selection == null || selection.isCollapsed) return;
    final text = editor.getTextInSelection(selection).join('\n');
    if (text.isNotEmpty) Clipboard.setData(ClipboardData(text: text));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AFThemeExtension.of(context);
    final text = TextStyle(
      fontFamily: theme.textTheme.bodyMedium?.fontFamily,
      fontFamilyFallback: theme.textTheme.bodyMedium?.fontFamilyFallback,
      fontSize: 16,
      color: colors.onBackground,
    );
    final configuration = BlockComponentConfiguration(
      padding: (_) => const EdgeInsets.symmetric(vertical: 5),
      indentPadding: (_, direction) =>
          const EdgeInsetsDirectional.only(start: 26).resolve(direction),
    );
    // Match the share header without constraining the scroll viewport.
    final width = MediaQuery.sizeOf(context).width;
    final gutter = (width * .03).clamp(12.0, 24.0).toDouble();
    // The editor keyboard service attaches a text input even when read-only.
    final reader = AppFlowyEditor(
      key: ObjectKey(_editor),
      editorState: _editor,
      editable: false,
      disableKeyboardService: true,
      footer: SizedBox(height: _endSpace),
      contextMenuItems: [
        [ContextMenuItem(getName: () => '复制', onPressed: _copy)],
      ],
      editorStyle: EditorStyle.desktop(
        maxWidth:
            width >= 1024 ? (width * .8).clamp(0.0, 1152.0).toDouble() : width,
        padding: EdgeInsets.symmetric(horizontal: gutter),
        cursorColor: Colors.transparent,
        textStyleConfiguration: TextStyleConfiguration(
          lineHeight: 1.4,
          applyHeightToFirstAscent: true,
          applyHeightToLastDescent: true,
          text: text,
          bold: const TextStyle(fontWeight: FontWeight.w600),
          href: TextStyle(
            color: theme.colorScheme.primary,
            decoration: TextDecoration.underline,
          ),
          code: text.copyWith(
            fontFamily: builtInCodeFontFamily,
            color: Colors.red,
            backgroundColor:
                theme.colorScheme.inverseSurface.withValues(alpha: 0.8),
          ),
        ),
        textSpanDecorator: (_, node, index, run, before, after) {
          final link =
              approvedPublishedLink(run.attributes?[AppFlowyRichTextKeys.href]);
          if (link == null) return before;
          return TextSpan(
            text: run.text,
            style: before.style,
            mouseCursor: SystemMouseCursors.click,
            recognizer: _links.putIfAbsent(
              link,
              () => TapGestureRecognizer()..onTap = () => launchUrl(link),
            ),
          );
        },
      ),
      blockComponentBuilders: {
        PageBlockKeys.type: PageBlockComponentBuilder(),
        ParagraphBlockKeys.type:
            ParagraphBlockComponentBuilder(configuration: configuration),
        HeadingBlockKeys.type: HeadingBlockComponentBuilder(
          configuration: configuration.copyWith(
            padding: (_) => const EdgeInsets.only(top: 12, bottom: 4),
          ),
          textStyleBuilder: _headingStyle,
        ),
        'toggle_list': _ToggleBuilder(
          configuration: configuration,
          collapsed: _collapsed,
        ),
        BulletedListBlockKeys.type: BulletedListBlockComponentBuilder(
          configuration: configuration,
          iconBuilder: (_, node) => BulletedListIcon(node: node),
        ),
        NumberedListBlockKeys.type:
            NumberedListBlockComponentBuilder(configuration: configuration),
        TodoListBlockKeys.type: TodoListBlockComponentBuilder(
          configuration: configuration,
          iconBuilder: (_, node, onCheck) => Semantics(
            checked: node.attributes[TodoListBlockKeys.checked] == true,
            enabled: false,
            child: IgnorePointer(
              child: TodoListIcon(node: node, onCheck: onCheck),
            ),
          ),
        ),
        QuoteBlockKeys.type: QuoteBlockComponentBuilder(
          configuration: configuration.copyWith(
            indentPadding: (_, __) => EdgeInsets.zero,
          ),
        ),
        DividerBlockKeys.type: DividerBlockComponentBuilder(
          configuration: configuration,
          height: 28,
        ),
        _embed: _EmbedBuilder(
          onOpenAsset: (url, image) => widget.onOpenAsset(url, image),
          mediaPreview: widget.mediaPreview,
          code: CodeBlockComponentBuilder(
            configuration: configuration,
            styleBuilder: () => CodeBlockStyle(
              textStyle: text.copyWith(
                fontFamily: builtInCodeFontFamily,
                height: 1.5,
              ),
              backgroundColor: colors.calloutBGColor,
              foregroundColor: colors.textColor.withAlpha(155),
            ),
            padding: const EdgeInsets.only(left: 20, right: 30, bottom: 34),
            languagePickerBuilder: (
              _,
              __,
              ___, {
              selectedLanguage,
              onMenuOpen,
              onMenuClose,
            }) =>
                Padding(
              padding: const EdgeInsets.only(left: 20),
              child: Text(selectedLanguage ?? ''),
            ),
            localizations: const CodeBlockLocalizations(copyTooltip: '复制代码'),
            actions: CodeBlockActions(
              onCopy: (value) => Clipboard.setData(ClipboardData(text: value)),
            ),
          ),
        ),
      },
    );
    return Focus(
      focusNode: _focus,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (selectAllCommand.canRespondToRawKeyEvent(event)) {
          return selectAllCommand.execute(_editor);
        }
        if (copyCommand.canRespondToRawKeyEvent(event)) {
          _copy(_editor);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (notification) {
          final metrics = notification.metrics;
          if (notification.depth != 0 || metrics.axis != Axis.vertical) {
            return false;
          }
          // Exclude the footer itself when deciding whether the article fits.
          final overflow = metrics.maxScrollExtent - metrics.minScrollExtent;
          final space =
              overflow > _endSpace + 0.5 ? metrics.viewportDimension * .2 : 0.0;
          if (space != _endSpace) setState(() => _endSpace = space);
          return false;
        },
        child: reader,
      ),
    );
  }
}

TextStyle _headingStyle(int level) => TextStyle(
      fontWeight: FontWeight.w600,
      fontSize:
          const <double>[32, 28, 24, 20, 18, 16].elementAtOrNull(level - 1) ??
              16,
    );

class _ToggleBuilder extends BlockComponentBuilder {
  _ToggleBuilder({required super.configuration, required this.collapsed});

  final Map<Node, bool> collapsed;

  @override
  BlockComponentValidate get validate => (node) => node.delta != null;

  @override
  BlockComponentWidget build(BlockComponentContext context) => _Toggle(
        key: context.node.key,
        node: context.node,
        configuration: configuration,
        collapsed: collapsed,
      );
}

class _Toggle extends BlockComponentStatefulWidget {
  const _Toggle({
    super.key,
    required super.node,
    required super.configuration,
    required this.collapsed,
  });

  final Map<Node, bool> collapsed;

  @override
  State<_Toggle> createState() => _ToggleState();
}

class _ToggleState extends State<_Toggle>
    with
        SelectableMixin,
        DefaultSelectableMixin,
        BlockComponentConfigurable,
        BlockComponentBackgroundColorMixin,
        NestedBlockComponentStatefulWidgetMixin,
        BlockComponentTextDirectionMixin,
        BlockComponentAlignMixin {
  @override
  final forwardKey = GlobalKey();
  @override
  GlobalKey get containerKey => node.key;
  @override
  GlobalKey blockComponentKey = GlobalKey();
  @override
  Node get node => widget.node;
  @override
  BlockComponentConfiguration get configuration => widget.configuration;

  bool get collapsed =>
      widget.collapsed[node] ?? (node.attributes['collapsed'] == true);

  @override
  Widget build(BuildContext context) =>
      collapsed ? buildComponent(context) : buildComponentWithChildren(context);

  @override
  Widget buildComponent(BuildContext context,
      {bool withBackgroundColor = false}) {
    final level = node.attributes['level'];
    final style = level is int ? _headingStyle(level) : null;
    final direction =
        calculateTextDirection(layoutDirection: Directionality.of(context));
    return Padding(
      key: blockComponentKey,
      padding: padding,
      child: Row(
        textDirection: direction,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 26,
            height: (style?.fontSize ?? 16) * 1.5,
            child: node.children.isEmpty
                ? null
                : Semantics(
                    expanded: !collapsed,
                    child: AFIconButton(
                      padding: EdgeInsets.zero,
                      tooltip: collapsed ? '展开' : '收起',
                      icon: Icon(
                          collapsed ? Icons.arrow_right : Icons.arrow_drop_down,
                          size: 20),
                      onPressed: () =>
                          setState(() => widget.collapsed[node] = !collapsed),
                    ),
                  ),
          ),
          Expanded(
            child: AppFlowyRichText(
              key: forwardKey,
              delegate: this,
              node: node,
              editorState: editorState,
              textDirection: direction,
              textAlign: alignment?.toTextAlign ?? textAlign,
              textSpanDecorator: (span) => span.updateTextStyle(
                textStyleWithTextSpan(textSpan: span).merge(style),
              ),
              cursorColor: editorState.editorStyle.cursorColor,
              selectionColor: editorState.editorStyle.selectionColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmbedBuilder extends BlockComponentBuilder {
  _EmbedBuilder({
    required this.onOpenAsset,
    required this.mediaPreview,
    required this.code,
  });

  final void Function(String url, bool image) onOpenAsset;
  final Widget Function(String url, bool video)? mediaPreview;
  final CodeBlockComponentBuilder code;

  @override
  BlockComponentWidget build(BlockComponentContext context) {
    final node = context.node;
    final snapshot = node.attributes['snapshot'] as Map<String, dynamic>;
    if (snapshot['layout'] == 'code') return code.build(context);
    return _Embed(
      key: snapshot['layout'] == 'callout' ? null : node.key,
      node: node,
      configuration: configuration,
      child: _content(context.buildContext, node, snapshot),
    );
  }

  Widget _content(
      BuildContext context, Node node, Map<String, dynamic> snapshot) {
    final layout = snapshot['layout'];
    switch (layout) {
      case 'callout':
        return Container(
          decoration: BoxDecoration(
            color: AFThemeExtension.of(context).calloutBGColor,
            borderRadius: BorderRadius.circular(6),
          ),
          padding: const EdgeInsets.all(8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (snapshot['icon'] case final String icon when icon.isNotEmpty)
                SizedBox(
                  width: 34,
                  child: Text(
                    icon,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 20),
                  ),
                ),
              Expanded(
                child: ParagraphBlockComponentWidget(key: node.key, node: node),
              ),
            ],
          ),
        );
      case 'simple_table':
        return ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 520),
          child: PublishedSimpleTable(snapshot: snapshot, asset: _asset),
        );
      case 'photos':
        return ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 520),
          child: PublishedPhotoGallery(
            snapshot: snapshot,
            asset: _photo,
            thumbnail: _thumbnail,
          ),
        );
      case 'image':
        return _photo(snapshot['asset']) ?? const Text('图片不可用');
      case 'attachment':
        return _asset(snapshot['asset']) ?? const Text('附件不可用');
    }
    final Widget database;
    if (layout == 3) {
      database = SizedBox(
        height: MediaQuery.sizeOf(context).height.clamp(600, 900).toDouble(),
        child: PublishedCalendar(snapshot: snapshot, asset: _asset),
      );
    } else if (layout == 2 || snapshot['gallery'] == true) {
      database = PublishedBoard(snapshot: snapshot, asset: _asset);
    } else if (layout == 1) {
      final rows = snapshot['rows'] as List;
      final media = rows.whereType<Map>().any(
            (row) =>
                (row['media'] as Map?)
                    ?.values
                    .whereType<List>()
                    .any((list) => list.isNotEmpty) ??
                false,
          );
      final height = 38 + 34 * rows.length + (media ? 168 : 0);
      database = SizedBox(
        height: height.clamp(38, 480).toDouble(),
        child: PublishedGrid(snapshot: snapshot, asset: _asset),
      );
    } else {
      return const Text('暂不支持此内容');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (snapshot['name'] case final String name when name.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(name, style: Theme.of(context).textTheme.titleMedium),
          ),
        database,
        if (layout == 1 &&
            snapshot['gallery'] != true &&
            (snapshot['rows'] as List).isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('此视图暂无记录'),
          ),
      ],
    );
  }

  Widget? _thumbnail(Object? raw) => switch (raw) {
        {'url': final String url} => Image.network(
            url,
            fit: BoxFit.cover,
            excludeFromSemantics: true,
            errorBuilder: (_, __, ___) =>
                const Icon(Icons.broken_image_outlined),
          ),
        _ => null,
      };

  Widget? _photo(Object? raw) => switch (raw) {
        {'url': final String url, 'name': final String name} =>
          _image(url, name, BoxFit.contain),
        _ => null,
      };

  Widget? _asset(Object? raw) {
    if (raw is List) {
      final children = raw.map(_asset).whereType<Widget>().toList();
      return children.isEmpty
          ? null
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: children,
            );
    }
    if (raw
        case {
          'url': final String url,
          'kind': final String kind,
          'name': final String name,
        }) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (kind == 'image')
            SizedBox(
              height: 88,
              width: double.infinity,
              child: _image(url, name, BoxFit.cover, enlarge: false),
            ),
          if ((kind == 'audio' || kind == 'video') && mediaPreview != null)
            mediaPreview!(url, kind == 'video'),
          TextButton(
            onPressed: () => onOpenAsset(url, false),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 4),
            ),
            child: Text(
              '下载 $name',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (kind == 'other')
            Text('文件风险未知，请谨慎下载。', style: const TextStyle(fontSize: 12)),
        ],
      );
    }
    return null;
  }

  Widget _image(String url, String name, BoxFit fit, {bool enlarge = true}) =>
      Semantics(
        label: enlarge ? '放大查看：$name' : '下载：$name',
        button: true,
        child: InkWell(
          onTap: () => onOpenAsset(url, enlarge),
          child: Image.network(
            url,
            fit: fit,
            excludeFromSemantics: true,
            errorBuilder: (_, __, ___) => const Center(child: Text('图片不可用')),
          ),
        ),
      );
}

class _Embed extends BlockComponentStatelessWidget {
  const _Embed({
    super.key,
    required super.node,
    required super.configuration,
    required this.child,
  });
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: child,
      );
}
