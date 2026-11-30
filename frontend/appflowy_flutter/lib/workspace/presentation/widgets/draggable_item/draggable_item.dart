import 'dart:math' as math;

import 'package:flowy_infra/platform_extension.dart';
import 'package:flutter/material.dart';

/// This value is used to disable the auto scroll when dragging.
///
/// It is used to prevent the auto scroll when dragging a view item to a document.
bool disableAutoScrollWhenDragging = false;

class DraggableItem<T extends Object> extends StatefulWidget {
  const DraggableItem({
    super.key,
    required this.child,
    required this.data,
    this.feedback,
    this.childWhenDragging,
    this.onAcceptWithDetails,
    this.onWillAcceptWithDetails,
    this.onMove,
    this.onLeave,
    this.enableAutoScroll = true,
    this.hitTestSize = const Size(100, 100),
    this.onDragging,
  });

  final T data;

  final Widget child;
  final Widget? feedback;
  final Widget? childWhenDragging;

  final DragTargetAcceptWithDetails<T>? onAcceptWithDetails;
  final DragTargetWillAcceptWithDetails<T>? onWillAcceptWithDetails;
  final DragTargetMove<T>? onMove;
  final DragTargetLeave<T>? onLeave;

  /// Whether to enable auto scroll when dragging.
  ///
  /// If true, scrolls the enclosing [Scrollable] when one is present.
  final bool enableAutoScroll;
  final Size hitTestSize;

  final void Function(bool isDragging)? onDragging;

  @override
  State<DraggableItem<T>> createState() => _DraggableItemState<T>();
}

class _DraggableItemState<T extends Object> extends State<DraggableItem<T>> {
  EdgeDraggingAutoScroller? autoScroller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scrollable = Scrollable.maybeOf(context);
    autoScroller?.stopAutoScroll();
    autoScroller = scrollable == null
        ? null
        : EdgeDraggingAutoScroller(scrollable, velocityScalar: 20);
  }

  @override
  void dispose() {
    autoScroller?.stopAutoScroll();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DragTarget<T>(
      onAcceptWithDetails: widget.onAcceptWithDetails,
      onWillAcceptWithDetails: widget.onWillAcceptWithDetails,
      onMove: widget.onMove,
      onLeave: widget.onLeave,
      builder: (_, __, ___) => _Draggable<T>(
        data: widget.data,
        feedback: widget.feedback ?? widget.child,
        childWhenDragging: widget.childWhenDragging ?? widget.child,
        child: widget.child,
        onDragUpdate: (details) {
          final scroller = autoScroller;
          final viewport = scroller?.scrollable.context.size;
          if (widget.enableAutoScroll &&
              !disableAutoScrollWhenDragging &&
              scroller != null &&
              viewport != null) {
            scroller.startAutoScrollIfNecessary(
              Rect.fromCenter(
                center: details.globalPosition,
                width: math.min(widget.hitTestSize.width, viewport.width),
                height: math.min(widget.hitTestSize.height, viewport.height),
              ),
            );
          } else {
            autoScroller?.stopAutoScroll();
          }
          widget.onDragging?.call(true);
        },
        onDragEnd: (details) {
          autoScroller?.stopAutoScroll();
          widget.onDragging?.call(false);
        },
        onDraggableCanceled: (_, __) {
          autoScroller?.stopAutoScroll();
          widget.onDragging?.call(false);
        },
      ),
    );
  }
}

class _Draggable<T extends Object> extends StatelessWidget {
  const _Draggable({
    required this.child,
    required this.feedback,
    this.data,
    this.childWhenDragging,
    this.onDragStarted,
    this.onDragUpdate,
    this.onDraggableCanceled,
    this.onDragEnd,
    this.onDragCompleted,
  });

  /// The data that will be dropped by this draggable.
  final T? data;

  final Widget child;

  final Widget? childWhenDragging;
  final Widget feedback;

  /// Called when the draggable starts being dragged.
  final VoidCallback? onDragStarted;

  final DragUpdateCallback? onDragUpdate;

  final DraggableCanceledCallback? onDraggableCanceled;

  final VoidCallback? onDragCompleted;
  final DragEndCallback? onDragEnd;

  @override
  Widget build(BuildContext context) {
    final isMobileOrTablet = PlatformInfo.isMobile || PlatformInfo.isTablet;
    // DragTargetDetails.offset follows the feedback origin.
    return isMobileOrTablet
        ? LongPressDraggable<T>(
            data: data,
            dragAnchorStrategy: pointerDragAnchorStrategy,
            feedback: feedback,
            childWhenDragging: childWhenDragging,
            onDragUpdate: onDragUpdate,
            onDragEnd: onDragEnd,
            onDraggableCanceled: onDraggableCanceled,
            child: child,
          )
        : Draggable<T>(
            data: data,
            dragAnchorStrategy: pointerDragAnchorStrategy,
            feedback: feedback,
            childWhenDragging: childWhenDragging,
            onDragUpdate: onDragUpdate,
            onDragEnd: onDragEnd,
            onDraggableCanceled: onDraggableCanceled,
            child: child,
          );
  }
}
