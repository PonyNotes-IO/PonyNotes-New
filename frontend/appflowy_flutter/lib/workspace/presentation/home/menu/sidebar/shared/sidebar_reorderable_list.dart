import 'package:appflowy/workspace/presentation/widgets/draggable_item/draggable_item.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef _SidebarDrag = ({Object list, String id});

class SidebarReorderableList extends StatefulWidget {
  SidebarReorderableList({required this.storageKey, required this.items})
      : super(key: ValueKey(storageKey));

  final String storageKey;
  final Map<String, ({String label, Widget child})> items;

  @override
  State<SidebarReorderableList> createState() => _SidebarReorderableListState();
}

class _SidebarReorderableListState extends State<SidebarReorderableList> {
  // The Windows preferences store writes the whole file on each update.
  static Future<void>? _pendingSave;
  late final Future<void> _orderLoaded;
  List<String> _savedOrder = [];

  @override
  void initState() {
    super.initState();
    _orderLoaded = _loadOrder();
  }

  Future<void> _loadOrder() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      await _pendingSave;
      if (!mounted) return;
      final order = preferences.getStringList(widget.storageKey) ?? <String>[];
      setState(() => _savedOrder = order);
    } catch (error) {
      debugPrint('Could not read sidebar order: $error');
    }
  }

  List<String> get _orderedIds => {
        ..._savedOrder.where(widget.items.containsKey),
        ...widget.items.keys,
      }.toList();

  Future<void> _reorder(String from, String target, {required bool after}) async {
    await _orderLoaded;
    if (!mounted || from == target) return;

    final order = _orderedIds;
    final oldIndex = order.indexOf(from);
    if (oldIndex < 0) return;
    order.removeAt(oldIndex);
    final index = order.indexOf(target);
    if (index < 0) return;
    final newIndex = after ? index + 1 : index;
    if (newIndex == oldIndex) return;
    order.insert(newIndex, from);
    setState(() => _savedOrder = order);

    final key = widget.storageKey;
    final save = (_pendingSave ?? Future<void>.value()).then((_) async {
      try {
        final preferences = await SharedPreferences.getInstance();
        if (!await preferences.setStringList(key, order)) {
          debugPrint('Could not save sidebar order');
        }
      } catch (error) {
        debugPrint('Could not save sidebar order: $error');
      }
    });
    _pendingSave = save;
    await save;
    if (identical(_pendingSave, save)) _pendingSave = null;
  }

  @override
  Widget build(BuildContext context) {
    final ids = _orderedIds;
    final strings = WidgetsLocalizations.of(context);
    return Column(
      children: [
        for (var index = 0; index < ids.length; index++)
          _buildRow(ids, index, strings),
      ],
    );
  }

  Widget _buildRow(List<String> ids, int index, WidgetsLocalizations strings) {
    final id = ids[index];
    final item = widget.items[id]!;
    final key = ValueKey(id);
    if (ids.length < 2) {
      return KeyedSubtree(key: key, child: item.child);
    }

    return Semantics(
      key: key,
      customSemanticsActions: {
        if (index > 0)
          CustomSemanticsAction(label: strings.reorderItemUp): () =>
              _reorder(id, ids[index - 1], after: false),
        if (index < ids.length - 1)
          CustomSemanticsAction(label: strings.reorderItemDown): () =>
              _reorder(id, ids[index + 1], after: true),
      },
      child: _SidebarReorderableRow(
        data: (list: this, id: id),
        label: item.label,
        onDrop: (from, after) => _reorder(from, id, after: after),
        child: item.child,
      ),
    );
  }
}

class _SidebarReorderableRow extends StatefulWidget {
  const _SidebarReorderableRow({
    required this.data,
    required this.label,
    required this.onDrop,
    required this.child,
  });

  final _SidebarDrag data;
  final String label;
  final void Function(String from, bool after) onDrop;
  final Widget child;

  @override
  State<_SidebarReorderableRow> createState() => _SidebarReorderableRowState();
}

class _SidebarReorderableRowState extends State<_SidebarReorderableRow> {
  bool? _dropAfter;

  bool? _dropPosition(Offset position) {
    final row = context.findRenderObject()! as RenderBox;
    final offset = row.globalToLocal(position);
    if (!(Offset.zero & row.size).contains(offset)) return null;
    return offset.dy >= row.size.height / 2;
  }

  void _updateIndicator(bool? after) {
    if (_dropAfter != after) setState(() => _dropAfter = after);
  }

  bool _canDrop(_SidebarDrag data) =>
      identical(data.list, widget.data.list) && data.id != widget.data.id;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DraggableItem<_SidebarDrag>(
      data: widget.data,
      hitTestSize: const Size(1, 40),
      onWillAcceptWithDetails: (details) => _canDrop(details.data),
      onMove: (details) => _updateIndicator(
        _canDrop(details.data) ? _dropPosition(details.offset) : null,
      ),
      onLeave: (_) => _updateIndicator(null),
      onAcceptWithDetails: (details) {
        _updateIndicator(null);
        final after = _dropPosition(details.offset);
        if (after != null) widget.onDrop(details.data.id, after);
      },
      feedback: Material(
        color: theme.colorScheme.surface,
        elevation: 2,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 240),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Text(widget.label, overflow: TextOverflow.ellipsis),
        ),
      ),
      child: MouseRegion(
        cursor: SystemMouseCursors.grab,
        child: Stack(
          children: [
            widget.child,
            if (_dropAfter != null)
              Positioned(
                left: 0,
                right: 0,
                top: _dropAfter == false ? 0 : null,
                bottom: _dropAfter == true ? 0 : null,
                height: 2,
                child: IgnorePointer(
                  child: ColoredBox(color: theme.colorScheme.primary),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
