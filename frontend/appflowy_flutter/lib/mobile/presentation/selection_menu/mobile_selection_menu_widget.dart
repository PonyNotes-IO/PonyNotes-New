import 'dart:math';

import 'package:appflowy/generated/locale_keys.g.dart';
import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:appflowy_ui/appflowy_ui.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:scroll_to_index/scroll_to_index.dart';

import 'mobile_selection_menu_item.dart';
import 'mobile_selection_menu_item_widget.dart';
import 'slash_keyboard_service_interceptor.dart';

class MobileSelectionMenuWidget extends StatefulWidget {
  const MobileSelectionMenuWidget({
    super.key,
    required this.items,
    required this.itemCountFilter,
    required this.maxItemInRow,
    required this.menuService,
    required this.editorState,
    required this.onExit,
    required this.selectionMenuStyle,
    required this.deleteSlashByDefault,
    required this.singleColumn,
    required this.startOffset,
    required this.showAtTop,
    this.groupTitles = const {},
    this.menuHeight = 192,
    this.nameBuilder,
  });

  final List<SelectionMenuItem> items;
  final Map<SelectionMenuItem, String> groupTitles;
  final double menuHeight;
  final int itemCountFilter;
  final int maxItemInRow;

  final SelectionMenuService menuService;
  final EditorState editorState;

  final VoidCallback onExit;

  final SelectionMenuStyle selectionMenuStyle;

  final bool deleteSlashByDefault;
  final bool singleColumn;
  final bool showAtTop;
  final int startOffset;

  final SelectionMenuItemNameBuilder? nameBuilder;

  static const desktopWidth = 300.0;
  static const desktopHeight = 300.0;

  @override
  State<MobileSelectionMenuWidget> createState() =>
      _MobileSelectionMenuWidgetState();
}

class _MobileSelectionMenuWidgetState extends State<MobileSelectionMenuWidget> {
  final _focusNode = FocusNode(debugLabel: 'popup_list_widget');
  final _scrollController = AutoScrollController();
  bool _editingKeyword = false;

  bool get _usesPhysicalKeyboard =>
      widget.selectionMenuStyle is! MobileSelectionMenuStyle;

  List<SelectionMenuItem> _showingItems = [];

  int _searchCounter = 0;

  EditorState get editorState => widget.editorState;

  SelectionMenuService get menuService => widget.menuService;

  String _keyword = '';

  String get keyword => _keyword;

  int selectedIndex = 0;

  late AppFlowyKeyboardServiceInterceptor keyboardInterceptor;

  List<SelectionMenuItem> get filterItems {
    final List<SelectionMenuItem> items = [];
    for (final item in widget.items) {
      if (item is MobileSelectionMenuItem) {
        for (final childItem in item.children) {
          items.add(childItem);
        }
      } else {
        items.add(item);
      }
    }
    return items;
  }

  set keyword(String newKeyword) {
    _keyword = newKeyword;

    // Search items according to the keyword, and calculate the length of
    //  the longest keyword, which is used to dismiss the selection_service.
    var maxKeywordLength = 0;

    final items = newKeyword.isEmpty
        ? widget.items
        : filterItems
            .where(
              (item) => item.allKeywords.any((keyword) {
                final value = keyword.contains(newKeyword.toLowerCase());
                if (value) {
                  maxKeywordLength = max(maxKeywordLength, keyword.length);
                }
                return value;
              }),
            )
            .toList(growable: false);

    AppFlowyEditorLog.ui.debug('$items');

    if (keyword.length >= maxKeywordLength + 2 &&
        !(widget.deleteSlashByDefault && _searchCounter < 2)) {
      return widget.onExit();
    }

    _showingItems = items;
    refreshSelectedIndex();

    if (_showingItems.isEmpty) {
      _searchCounter++;
    } else {
      _searchCounter = 0;
    }
  }

  @override
  void initState() {
    super.initState();
    _showingItems = buildInitialItems();

    keepEditorFocusNotifier.increase();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });

    if (!_usesPhysicalKeyboard) {
      keyboardInterceptor = SlashKeyboardServiceInterceptor(
        onDelete: () async {
          if (!mounted) return false;
          final hasItemsChanged = !isInitialItems();
          if (keyword.isEmpty && hasItemsChanged) {
            _showingItems = buildInitialItems();
            refreshSelectedIndex();
            return true;
          }
          return false;
        },
        onEnter: _selectCurrentItem,
      );
      editorState.service.keyboardService
          ?.registerInterceptor(keyboardInterceptor);
    }
    editorState.selectionNotifier.addListener(onSelectionChanged);
  }

  @override
  void dispose() {
    if (!_usesPhysicalKeyboard) {
      editorState.service.keyboardService
          ?.unregisterInterceptor(keyboardInterceptor);
    }
    editorState.selectionNotifier.removeListener(onSelectionChanged);
    _focusNode.dispose();
    _scrollController.dispose();
    keepEditorFocusNotifier.decrease();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.menuHeight,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.showAtTop) Spacer(),
          Focus(
            focusNode: _focusNode,
            onKeyEvent: _usesPhysicalKeyboard ? _onKeyEvent : null,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: widget.selectionMenuStyle.selectionMenuBackgroundColor,
                border: Theme.of(context).brightness == Brightness.dark
                    ? Border.all(color: const Color(0x0DFFFFFF))
                    : null,
                boxShadow: [
                  BoxShadow(
                    blurRadius: 5,
                    spreadRadius: 1,
                    color: Colors.black.withValues(alpha: 0.1),
                  ),
                ],
                borderRadius: BorderRadius.circular(6.0),
              ),
              child: _showingItems.isEmpty
                  ? _buildNoResultsWidget(context)
                  : _buildResultsWidget(
                      context,
                      _showingItems,
                      widget.itemCountFilter,
                    ),
            ),
          ),
          if (!widget.showAtTop) Spacer(),
        ],
      ),
    );
  }

  void onSelectionChanged() {
    final selection = editorState.selection;
    if (selection == null ||
        !selection.isCollapsed ||
        (_usesPhysicalKeyboard && !_editingKeyword)) {
      widget.onExit();
      return;
    }
    final startOffset = widget.startOffset;
    final endOffset = selection.end.offset;
    final node = editorState.getNodeAtPath(selection.start.path);
    final text = node?.delta?.toPlainText() ?? '';
    if (endOffset < startOffset || endOffset > text.length) {
      widget.onExit();
      return;
    }
    final search = text.substring(startOffset, endOffset);
    keyword = search;
  }

  void _selectCurrentItem() {
    if (!mounted || _showingItems.isEmpty) return;
    final item = _showingItems[selectedIndex];
    if (item is MobileSelectionMenuItem) {
      selectedIndex = 0;
      item.onSelected?.call();
    } else {
      item.handler(editorState, menuService, context);
    }
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final step = switch (key) {
      LogicalKeyboardKey.arrowUp => -1,
      LogicalKeyboardKey.arrowDown || LogicalKeyboardKey.tab => 1,
      LogicalKeyboardKey.arrowLeft => -widget.maxItemInRow,
      LogicalKeyboardKey.arrowRight => widget.maxItemInRow,
      _ => 0,
    };
    if (step != 0) {
      if (_showingItems.isNotEmpty) {
        setState(() {
          selectedIndex = (selectedIndex + step) % _showingItems.length;
        });
        _scrollController.scrollToIndex(
          selectedIndex,
          preferPosition: AutoScrollPosition.middle,
        );
      }
    } else if (key == LogicalKeyboardKey.enter && _showingItems.isNotEmpty) {
      _selectCurrentItem();
    } else if (key == LogicalKeyboardKey.escape) {
      widget.onExit();
    } else if (key == LogicalKeyboardKey.backspace) {
      final wasEmpty = keyword.isEmpty;
      _editingKeyword = true;
      if (!wasEmpty || widget.deleteSlashByDefault) {
        editorState.deleteBackward();
      }
      _editingKeyword = false;
      if (wasEmpty) widget.onExit();
    } else if (event.character case final String character
        when key != LogicalKeyboardKey.enter) {
      _editingKeyword = true;
      editorState.insertTextAtCurrentSelection(character);
      _editingKeyword = false;
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Widget _buildResultsWidget(
    BuildContext buildContext,
    List<SelectionMenuItem> items,
    int itemCountFilter,
  ) {
    if (widget.singleColumn) {
      final List<Widget> itemWidgets = [];
      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        final groupTitle = widget.groupTitles[item];
        if (groupTitle != null &&
            (i == 0 || groupTitle != widget.groupTitles[items[i - 1]])) {
          itemWidgets.add(
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (i != 0) const Divider(height: 12),
                  Padding(
                    padding: const EdgeInsets.only(top: 6, bottom: 2),
                    child: Semantics(
                      header: true,
                      child: Text(
                        groupTitle,
                        style: TextStyle(
                          decoration: TextDecoration.none,
                          fontSize: 11,
                          color: widget
                              .selectionMenuStyle.selectionMenuItemTextColor
                              .withValues(alpha: 0.7),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        if (_usesPhysicalKeyboard) {
          itemWidgets.add(
            AutoScrollTag(
              key: ValueKey(item),
              index: i,
              controller: _scrollController,
              child: SelectionMenuItemWidget(
                item: item,
                isSelected: i == selectedIndex,
                editorState: editorState,
                menuService: menuService,
                selectionMenuStyle: widget.selectionMenuStyle,
              ),
            ),
          );
          continue;
        }
        itemWidgets.add(
          GestureDetector(
            onTapDown: (e) {
              setState(() {
                selectedIndex = i;
              });
            },
            child: MobileSelectionMenuItemWidget(
              item: item,
              isSelected: i == selectedIndex,
              editorState: editorState,
              menuService: menuService,
              selectionMenuStyle:
                  widget.selectionMenuStyle as MobileSelectionMenuStyle,
              onTap: () {
                if (item is MobileSelectionMenuItem) refreshSelectedIndex();
              },
            ),
          ),
        );
      }
      return SizedBox(
        width: _usesPhysicalKeyboard
            ? MobileSelectionMenuWidget.desktopWidth
            : 240,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: widget.menuHeight),
          child: ListView(
            controller: _usesPhysicalKeyboard ? _scrollController : null,
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            children: itemWidgets,
          ),
        ),
      );
    } else {
      final List<Widget> columns = [];
      List<Widget> itemWidgets = [];
      // apply item count filter
      if (itemCountFilter > 0) {
        items = items.take(itemCountFilter).toList();
      }

      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        if (i != 0 && i % (widget.maxItemInRow) == 0) {
          columns.add(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: itemWidgets,
            ),
          );
          itemWidgets = [];
        }
        itemWidgets.add(
          MobileSelectionMenuItemWidget(
            item: item,
            isSelected: false,
            editorState: editorState,
            menuService: menuService,
            selectionMenuStyle:
                widget.selectionMenuStyle as MobileSelectionMenuStyle,
            onTap: () {
              if (item is MobileSelectionMenuItem) refreshSelectedIndex();
            },
          ),
        );
      }
      if (itemWidgets.isNotEmpty) {
        columns.add(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: itemWidgets,
          ),
        );
        itemWidgets = [];
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: columns,
      );
    }
  }

  void refreshSelectedIndex() {
    if (!mounted) return;
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    setState(() {
      selectedIndex = 0;
    });
  }

  Widget _buildNoResultsWidget(BuildContext context) {
    final theme = AppFlowyTheme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        boxShadow: [
          BoxShadow(
            blurRadius: 5,
            spreadRadius: 1,
            color: Colors.black.withValues(alpha: 0.1),
          ),
        ],
        borderRadius: BorderRadius.circular(12.0),
      ),
      child: SizedBox(
        width: 240,
        height: 48,
        child: Padding(
          padding: const EdgeInsets.all(6.0),
          child: Material(
            color: Colors.transparent,
            child: Center(
              child: Text(
                LocaleKeys.inlineActions_noResults.tr(),
                style: TextStyle(
                  fontSize: 18.0,
                  color: theme.textColorScheme.primary,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<SelectionMenuItem> buildInitialItems() {
    final List<SelectionMenuItem> items = [];
    for (final item in widget.items) {
      if (item is MobileSelectionMenuItem) {
        item.onSelected = () {
          if (mounted) {
            setState(() {
              _showingItems = item.children
                  .map((e) => e..onSelected = widget.onExit)
                  .toList();
            });
          }
        };
      }
      items.add(item);
    }
    return items;
  }

  bool isInitialItems() {
    if (_showingItems.length != widget.items.length) return false;
    int i = 0;
    for (final item in _showingItems) {
      final widgetItem = widget.items[i];
      if (widgetItem.name != item.name) return false;
      i++;
    }
    return true;
  }
}
