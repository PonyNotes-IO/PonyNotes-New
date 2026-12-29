import 'dart:math' as math;

import 'package:appflowy/shared/af_icon_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Shared presentation only. Image loading and editor actions stay with the host.
class PhotoGalleryBrowser extends StatefulWidget {
  const PhotoGalleryBrowser({
    super.key,
    required this.count,
    required this.buildPhoto,
    required this.buildThumbnail,
    this.selectedIndex,
    this.onIndexChanged,
    this.onOverflow,
    this.buildOverflow,
  })  : assert(count > 0),
        assert((onOverflow == null) == (buildOverflow == null));

  static const height = 520.0;
  final int count;
  final Widget Function(int) buildPhoto;
  final Widget Function(int) buildThumbnail;
  final int? selectedIndex;
  final ValueChanged<int>? onIndexChanged;

  /// The editor opens its full viewer from the last visible slot.
  final ValueChanged<int>? onOverflow;
  final Widget Function(int, int)? buildOverflow;

  @override
  State<PhotoGalleryBrowser> createState() => _PhotoGalleryBrowserState();
}

class _PhotoGalleryBrowserState extends State<PhotoGalleryBrowser> {
  final _scroll = ScrollController(keepScrollOffset: false);
  final _focus = FocusNode();
  int _current = 0;
  double _drag = 0;
  int get _index => widget.selectedIndex ?? _current;

  @override
  void dispose() {
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _select(int index, double extent) {
    if (index < 0 || index >= widget.count) return;
    if (widget.selectedIndex == null) setState(() => _current = index);
    widget.onIndexChanged?.call(index);
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final target = ((index + 0.5) * extent - position.viewportDimension / 2)
        .clamp(0.0, position.maxScrollExtent)
        .toDouble();
    if (MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(target);
    } else {
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        height: PhotoGalleryBrowser.height,
        child: LayoutBuilder(builder: _layout),
      );

  Widget _layout(BuildContext context, BoxConstraints constraints) {
    final width = constraints.maxWidth;
    final extent = math.min(104.0, math.min(constraints.maxHeight / 4, width));
    final direction = Directionality.of(context) == TextDirection.rtl ? -1 : 1;
    final navigate = widget.onOverflow == null && widget.count > 1;
    void select(int index) => _select(index, extent);

    final photo = widget.buildPhoto(_index);
    final gallery = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: !navigate
              ? photo
              : GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: (_) => _drag = 0,
                  onHorizontalDragUpdate: (event) => _drag += event.delta.dx,
                  onHorizontalDragEnd: (event) {
                    final velocity = event.primaryVelocity ?? 0;
                    if (velocity == 0 && _drag.abs() < width / 5) return;
                    final movement = velocity == 0 ? _drag : velocity;
                    select(_index + (movement < 0 ? direction : -direction));
                  },
                  child: photo,
                ),
        ),
        if (extent >= 44) _strip(width, extent, select),
      ],
    );
    if (!navigate) return gallery;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            select(_index - direction),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            select(_index + direction),
      },
      child: Focus(
        focusNode: _focus,
        child: Listener(
          onPointerDown: (_) => _focus.requestFocus(),
          child: gallery,
        ),
      ),
    );
  }

  Widget _strip(double width, double extent, ValueChanged<int> select) {
    final count = widget.onOverflow == null
        ? widget.count
        : math.min(widget.count, (width / extent).floor());
    final arrows = count * extent > width && width >= extent + 96;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (arrows)
            AFIconButton(
              tooltip: MaterialLocalizations.of(context).previousPageTooltip,
              onPressed: _index == 0 ? null : () => select(_index - 1),
              icon: const Icon(Icons.chevron_left),
            ),
          Flexible(
            child: SizedBox(
              height: extent,
              width: extent * count,
              child: ListView.builder(
                controller: _scroll,
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.zero,
                itemExtent: extent,
                itemCount: count,
                itemBuilder: (context, index) => _thumbnail(index, count, select),
              ),
            ),
          ),
          if (arrows)
            AFIconButton(
              tooltip: MaterialLocalizations.of(context).nextPageTooltip,
              onPressed: _index == widget.count - 1
                  ? null
                  : () => select(_index + 1),
              icon: const Icon(Icons.chevron_right),
            ),
        ],
      ),
    );
  }

  Widget _thumbnail(int index, int count, ValueChanged<int> select) {
    final more = index == count - 1 && count < widget.count;
    final selected = index == _index && !more;
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: '${index + 1} / ${widget.count}',
      child: InkWell(
        onTap: () => more ? widget.onOverflow!(index) : select(index),
        child: Container(
          padding: const EdgeInsets.all(2),
          margin: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              width: 2,
              color: selected ? theme.colorScheme.primary : theme.dividerColor,
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: more
                ? widget.buildOverflow!(index, widget.count - count)
                : widget.buildThumbnail(index),
          ),
        ),
      ),
    );
  }
}
