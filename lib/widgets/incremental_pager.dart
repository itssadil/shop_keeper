import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:shopkeeper/theme/app_theme.dart';

/// Shows a long list a page at a time: the first [pageSize] items, then
/// [pageSize] more each time the end of what's shown comes within
/// [loadAhead] pixels of the bottom of the scroll view it sits in (the
/// Products list, the Sell catalogue pane, a search sheet). Large
/// catalogues (1,000+ products) then build and scroll quickly.
///
/// The list itself is drawn by [builder] with how many items to show.
/// Change [resetKey] (the search text, category, filter or sort) to go
/// back to the first page. A "Show more" button under the list does the
/// same as scrolling, for when there's nothing left to scroll.
///
/// Keys: `[keyPrefix]-footer`, `[keyPrefix]-status` ("Showing 25 of 80")
/// and `[keyPrefix]-more`.
class IncrementalPager extends StatefulWidget {
  const IncrementalPager({
    super.key,
    required this.total,
    required this.builder,
    this.resetKey,
    this.pageSize = defaultPageSize,
    this.loadAhead = 600,
    this.keyPrefix = 'pager',
  });

  static const int defaultPageSize = 25;

  /// How many items there are in all (after search / filters).
  final int total;

  /// Draws the first `shown` items.
  final Widget Function(BuildContext context, int shown) builder;

  /// Back to the first page when this changes.
  final Object? resetKey;

  final int pageSize;
  final double loadAhead;
  final String keyPrefix;

  @override
  State<IncrementalPager> createState() => IncrementalPagerState();
}

class IncrementalPagerState extends State<IncrementalPager> {
  late int _limit = widget.pageSize;
  ScrollPosition? _position;
  bool _checkQueued = false;

  /// Set by a reset: no loading until the user scrolls.
  bool _waitForUser = false;

  /// How many items are shown now.
  int get shown => math.min(_limit, widget.total);

  bool get hasMore => shown < widget.total;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ScrollPosition? position = Scrollable.maybeOf(context)?.position;
    if (!identical(position, _position)) {
      _position?.removeListener(_onScroll);
      _position = position?..addListener(_onScroll);
    }
  }

  @override
  void didUpdateWidget(IncrementalPager oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.resetKey != widget.resetKey) {
      _limit = widget.pageSize;
      // Stay at the first page until the user scrolls again.
      _waitForUser = true;
    }
  }

  @override
  void dispose() {
    _position?.removeListener(_onScroll);
    super.dispose();
  }

  /// Shows the next page.
  void loadMore() {
    if (!mounted || !hasMore) return;
    setState(() => _limit = shown + widget.pageSize);
  }

  void _onScroll() {
    if (_waitForUser) {
      // The list moving by itself (it got shorter) is not the user.
      if (_position?.userScrollDirection == ScrollDirection.idle) return;
      _waitForUser = false;
    }
    if (_nearEnd()) loadMore();
  }

  /// Whether the bottom of the list is within [IncrementalPager.loadAhead]
  /// of the bottom of the scroll view's window.
  bool _nearEnd() {
    if (!mounted || !hasMore) return false;
    final ScrollableState? scrollable = Scrollable.maybeOf(context);
    final RenderObject? box = context.findRenderObject();
    final RenderObject? viewport = scrollable?.context.findRenderObject();
    if (box is! RenderBox ||
        viewport is! RenderBox ||
        !box.attached ||
        !box.hasSize ||
        !viewport.hasSize) {
      return false;
    }
    final double bottom = box
        .localToGlobal(Offset(0, box.size.height), ancestor: viewport)
        .dy;
    return bottom - viewport.size.height < widget.loadAhead;
  }

  /// After a frame, keep loading while the list doesn't reach far enough
  /// down (a tall window, or a page that didn't fill it).
  void _queueCheck() {
    if (_checkQueued || !hasMore) return;
    _checkQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkQueued = false;
      if (!_waitForUser && _nearEnd()) loadMore();
    });
  }

  @override
  Widget build(BuildContext context) {
    final int n = shown;
    _queueCheck();
    final Widget list = widget.builder(context, n);
    if (n >= widget.total) return list;
    final AppPalette p = context.pal;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        list,
        Padding(
          key: Key('${widget.keyPrefix}-footer'),
          padding: const EdgeInsets.only(top: 12),
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text(
                'Showing $n of ${widget.total}',
                key: Key('${widget.keyPrefix}-status'),
                style: TextStyle(fontSize: 12, color: p.textMuted),
              ),
              TextButton(
                key: Key('${widget.keyPrefix}-more'),
                onPressed: loadMore,
                child: const Text('Show more'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
