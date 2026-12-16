import 'dart:math' as math;

import 'package:appflowy/features/version_history/version_history_diff.dart';
import 'package:appflowy/mobile/application/page_style/document_page_style_bloc.dart';
import 'package:appflowy/plugins/document/application/document_appearance_cubit.dart';
import 'package:appflowy/plugins/document/application/document_bloc.dart';
import 'package:appflowy/plugins/document/application/document_data_pb_extension.dart';
import 'package:appflowy/plugins/document/presentation/editor_configuration.dart';
import 'package:appflowy/plugins/document/presentation/editor_plugins/backlinks/referenced_block.dart';
import 'package:appflowy/plugins/document/presentation/editor_style.dart';
import 'package:appflowy_backend/protobuf/flowy-document/protobuf.dart';
import 'package:appflowy_backend/protobuf/flowy-folder/view.pb.dart';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:provider/provider.dart';

typedef HistoryBlock = ({String id, bool previous});

const historyAccent = Color(0xFFFF3D00);

Color historyMark(BuildContext context, HistoryChange change) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return switch (change) {
    HistoryChange.added =>
      dark ? const Color(0xFF21483E) : const Color(0xFFD9F0E6),
    HistoryChange.removed =>
      dark ? const Color(0xFF592F34) : const Color(0xFFFFE0E0),
    HistoryChange.unchanged => Colors.transparent,
  };
}

/// The preview tree is disposable. A removed block can share its ID with the
/// replacement, so keep its snapshot identity separate from the render ID.
class HistoryPreview {
  HistoryPreview(this.data, {DocumentDataPB? previous, HistoryDiff? diff}) {
    final document = data.toDocument();
    if (document == null) throw StateError('Invalid document');
    void index(Node node) {
      nodes[(id: node.id, previous: false)] = node;
      for (final child in node.children) {
        index(child);
      }
    }

    index(document.root);
    if (previous != null && diff != null) {
      _markChanges(document, previous, diff);
    }
    editor = EditorState(document: document)..editable = false;
    scroll = EditorScrollController(editorState: editor);
  }

  final DocumentDataPB data;
  late final EditorState editor;
  late final EditorScrollController scroll;
  final nodes = <HistoryBlock, Node>{};
  final removed = <Node, String>{};
  final added = <Node>{};
  final focus = ValueNotifier<HistoryBlock?>(null);
  final hover = ValueNotifier<Node?>(null);

  void _markChanges(
    Document document,
    DocumentDataPB previous,
    HistoryDiff diff,
  ) {
    final anchors = <String, Node>{previous.pageId: document.root};
    for (final line in diff.lines) {
      final after = nodes[(id: line.afterId ?? '', previous: false)];
      if (line.change == HistoryChange.added && after != null) {
        added.add(after);
      }
      if (line.beforeId == null || line.beforeId == previous.pageId) continue;
      if (line.change == HistoryChange.removed) {
        final block = previous.blocks[line.beforeId]!;
        final node = block.toNode(meta: previous.meta).copyWith();
        removed[node] = block.id;
        nodes[(id: block.id, previous: true)] = node;
        anchors[block.id] = node;
      } else if (after != null) {
        anchors[line.beforeId!] = after;
      }
    }
    // Walk backwards so removed blocks stay beside their replacement, including in lists.
    final nextByParent = <Node, Node>{};
    for (final line in diff.lines.reversed) {
      if (line.change != HistoryChange.removed) {
        final node = nodes[(id: line.afterId!, previous: false)];
        // Keep a newly inserted document heading above deleted body paragraphs.
        if (node?.type == HeadingBlockKeys.type &&
            node == document.root.children.firstOrNull &&
            added.contains(node) &&
            !previous.blocks.containsKey(node!.id)) {
          continue;
        }
        if (node?.parent != null) nextByParent[node!.parent!] = node;
        continue;
      }
      final id = line.beforeId!;
      final node = anchors[id];
      final parent = anchors[previous.blocks[id]?.parentId];
      if (node == null || parent == null) continue;
      final next = nextByParent[parent];
      if (next == null) {
        parent.insert(node);
      } else {
        next.insertBefore(node);
      }
      nextByParent[parent] = node;
    }
  }

  HistoryBlock identity(Node node) =>
      (id: removed[node] ?? node.id, previous: removed.containsKey(node));

  void reveal(HistoryBlock block) {
    final node = nodes[block];
    if (node == null || node.path.isEmpty) return;
    final items = scroll.itemScrollController;
    if (node.key.currentContext == null && items.isAttached) {
      items.jumpTo(index: node.path.first + 1, alignment: .3);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = node.key.currentContext;
      if (target != null && target.mounted) {
        Scrollable.ensureVisible(
          target,
          alignment: .3,
          duration: const Duration(milliseconds: 160),
        );
      }
    });
  }

  void dispose() {
    hover.dispose();
    focus.dispose();
    scroll.dispose();
    editor.dispose();
  }
}

class HistoryDiffView extends StatelessWidget {
  const HistoryDiffView({
    super.key,
    required this.preview,
    required this.view,
    required this.onSelect,
  });

  final HistoryPreview preview;
  final ViewPB view;
  final ValueChanged<HistoryBlock> onSelect;

  @override
  Widget build(BuildContext context) {
    final live = DocumentBloc.findOpen(view.id);
    return MultiBlocProvider(
      providers: [
        if (live != null) BlocProvider<DocumentBloc>.value(value: live),
        BlocProvider(create: (_) => DocumentAppearanceCubit()),
        BlocProvider(create: (_) => DocumentPageStyleBloc(view: view)),
      ],
      child: Provider.value(
        value: preview,
        child: LayoutBuilder(builder: _buildEditor),
      ),
    );
  }

  Widget _buildEditor(BuildContext context, BoxConstraints size) {
    final editor = preview.editor;
    final inset = math.min(63.0, size.maxWidth * .074);
    final right = math.max(inset, size.maxWidth - inset - 614);
    final padding = EdgeInsets.only(left: inset, right: right);
    final style = EditorStyleCustomizer(
      context: context,
      padding: padding,
      editorState: editor,
    );
    final builders = buildBlockComponentBuilders(
      context: context,
      editorState: editor,
      styleCustomizer: style,
      editable: false,
      showParagraphPlaceholder: (_, __) => false,
      customPadding: (_) => EdgeInsets.zero,
    );
    for (final type in ['grid', 'board', 'calendar', 'sub_page', 'ai_writer']) {
      builders[type] = _HistoryReferenceBuilder();
    }
    builders.updateAll((type, builder) {
      if (type == PageBlockKeys.type) return builder;
      return _PreviewBuilder(
        builder is ReferencedBlockBuilder ? builder.delegate : builder,
      );
    });
    final base = style.style();
    final text = base.textStyleConfiguration;
    final first = editor.document.root.children
        .where((node) => !preview.removed.containsKey(node))
        .firstOrNull;
    final hasHeading = first?.type == HeadingBlockKeys.type &&
        first?.delta?.toPlainText().trim() == view.name.trim();
    return AppFlowyEditor(
      key: ObjectKey(editor),
      editorState: editor,
      editorScrollController: preview.scroll,
      editable: false,
      disableKeyboardService: true,
      disableSelectionService: true,
      editorStyle: base.copyWith(
        textStyleConfiguration: text.copyWith(
          text: text.text.copyWith(fontSize: 14.25),
          lineHeight: 1.65,
          applyHeightToFirstAscent: true,
        ),
      ),
      header: Padding(
        padding: padding.copyWith(top: 39, bottom: hasHeading ? 0 : 15),
        child: hasHeading
            ? null
            : Text(
                view.name.isEmpty ? 'versionHistory.untitled'.tr() : view.name,
                style: const TextStyle(
                  fontSize: 32,
                  height: 1.4,
                  fontWeight: FontWeight.w600,
                ),
              ),
      ),
      footer: const SizedBox(height: 64),
      blockComponentBuilders: builders,
      blockWrapper: (context, {required node, required child}) {
        Node? picked;
        return Padding(
          padding: EdgeInsets.only(
            bottom: node.type == HeadingBlockKeys.type ? 18 : 23,
          ),
          child: Semantics(
            button: true,
            label: 'versionHistory.selectBlock'.tr(),
            child: InkWell(
              key: ValueKey(
                'select-block-${preview.removed.containsKey(node)}-${preview.identity(node).id}',
              ),
              onTapDown: (details) =>
                  picked = _hit(node, details.globalPosition),
              onTapCancel: () => picked = null,
              onTap: () {
                onSelect(preview.identity(picked ?? node));
                picked = null;
              },
              onHover: (hovering) =>
                  preview.hover.value = hovering ? node : null,
              hoverColor: Colors.transparent,
              child: IgnorePointer(child: child),
            ),
          ),
        );
      },
    );
  }

  // Read-only embeds cannot handle input; still allow picking a nested paragraph.
  Node _hit(Node parent, Offset point) {
    for (final child in parent.children) {
      final box = child.key.currentContext?.findRenderObject();
      if (box is RenderBox &&
          box.hasSize &&
          box.paintBounds.contains(box.globalToLocal(point))) {
        return _hit(child, point);
      }
    }
    return parent;
  }
}

class _PreviewBuilder extends ReferencedBlockBuilder {
  _PreviewBuilder(super.delegate);

  @override
  BlockComponentWidget build(BlockComponentContext context) => _PreviewBlock(
        node: context.node,
        configuration: configuration,
        child: delegate.build(context) as Widget,
      );
}

class _PreviewBlock extends BlockComponentStatelessWidget {
  const _PreviewBlock({
    required super.node,
    required super.configuration,
    required this.child,
  });

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final preview = context.read<HistoryPreview>();
    final block = preview.identity(node);
    final change = block.previous
        ? HistoryChange.removed
        : preview.added.contains(node)
            ? HistoryChange.added
            : HistoryChange.unchanged;
    final heading = node.type == HeadingBlockKeys.type;
    final delta = node.delta;
    // Let short plain paragraphs hug their text; formatted and embedded blocks use the editor.
    final plain = (heading || node.type == ParagraphBlockKeys.type) &&
        node.children.isEmpty &&
        delta != null &&
        delta.every((op) => op.attributes?.isEmpty ?? true) &&
        node.attributes.keys.every((key) => key == 'delta' || key == 'level');
    final style = preview.editor.editorStyle;
    final base = style.textStyleConfiguration.text;
    final level = heading
        ? (node.attributes['level'] as num? ?? 1).toInt().clamp(1, 6)
        : 1;
    final face = heading
        ? base.copyWith(
            fontSize: [32.0, 28.0, 24.0, 20.0, 18.0, 16.0][level - 1],
            height: 1.4,
            fontWeight: FontWeight.w700,
          )
        : base.copyWith(height: 1.63);
    return ListenableBuilder(
      listenable: Listenable.merge([preview.focus, preview.hover]),
      child: plain
          ? Text(
              delta.toPlainText(),
              key: node.key,
              style: face,
              textScaler: TextScaler.linear(style.textScaleFactor),
            )
          : child,
      builder: (context, child) {
        final selected = preview.focus.value;
        final outlined = selected == block ||
            (selected == null && node == preview.hover.value);
        final content = Semantics(
          selected: selected == block,
          label: switch (change) {
            HistoryChange.added => 'versionHistory.added'.tr(),
            HistoryChange.removed => 'versionHistory.removed'.tr(),
            HistoryChange.unchanged => null,
          },
          child: Container(
            key: ValueKey('history-block-${block.previous}-${block.id}'),
            color: historyMark(context, change),
            foregroundDecoration: outlined
                ? BoxDecoration(
                    border: Border.all(
                      color: historyAccent,
                      width: 1.5,
                      strokeAlign: BorderSide.strokeAlignOutside,
                    ),
                  )
                : null,
            child: child,
          ),
        );
        return plain
            ? Align(alignment: AlignmentDirectional.centerStart, child: content)
            : content;
      },
    );
  }
}

class _HistoryReferenceBuilder extends BlockComponentBuilder {
  @override
  BlockComponentWidget build(BlockComponentContext context) =>
      _HistoryReference(node: context.node);
}

class _HistoryReference extends BlockComponentStatelessWidget {
  const _HistoryReference({required super.node})
      : super(configuration: const BlockComponentConfiguration());
  @override
  Widget build(BuildContext context) => Padding(
        key: node.key,
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text('versionHistory.reference'.tr()),
      );
}
