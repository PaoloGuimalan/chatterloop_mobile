import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:visibility_detector/visibility_detector.dart';

/// Gives the autoplay slot to the topmost fully visible card when available.
class FeedAutoplay extends StatefulWidget {
  const FeedAutoplay({
    super.key,
    required this.eligible,
    this.acceptsSharedSource = false,
    required this.child,
  });

  final bool eligible;
  final bool acceptsSharedSource;
  final Widget child;

  static bool? allowedOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_FeedAutoplayScope>()?.allowed;

  @override
  State<FeedAutoplay> createState() => _FeedAutoplayState();
}

class _FeedAutoplayState extends State<FeedAutoplay> {
  static final _visible = <_FeedAutoplayState>{};
  static final _active = ValueNotifier<_FeedAutoplayState?>(null);
  static bool _choosing = false;
  final _key = UniqueKey();
  final _sharedSources = <_FeedAutoplaySourceState>{};
  bool _fullyVisible = false;
  bool _routeCurrent = false;

  bool get _observesCard => widget.eligible || widget.acceptsSharedSource;

  void _addSharedSource(_FeedAutoplaySourceState source) {
    _sharedSources.add(source);
    _updateCandidate();
  }

  void _removeSharedSource(_FeedAutoplaySourceState source) {
    _sharedSources.remove(source);
    _updateCandidate();
  }

  void _updateCandidate() {
    final eligible = widget.eligible ||
        (widget.acceptsSharedSource && _sharedSources.isNotEmpty);
    final added = eligible && _fullyVisible && _routeCurrent;
    if (added ? !_visible.add(this) : !_visible.remove(this)) return;
    if (_choosing) return;
    // Visibility callbacks arrive in batches. Pick from the final set for
    // this frame before notifying any of the players.
    _choosing = true;
    scheduleMicrotask(_choose);
  }

  static void _choose() {
    _choosing = false;
    if (_visible.contains(_active.value)) return;
    _FeedAutoplayState? next;
    var top = double.infinity;
    var left = double.infinity;
    for (final candidate in _visible) {
      final render = candidate.context.findRenderObject();
      if (render is! RenderBox || !render.attached || !render.hasSize) continue;
      final offset = render.localToGlobal(Offset.zero);
      if (offset.dy < top || (offset.dy == top && offset.dx < left)) {
        next = candidate;
        top = offset.dy;
        left = offset.dx;
      }
    }
    _active.value = next;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeCurrent = (ModalRoute.isCurrentOf(context) ?? true) &&
        TickerMode.valuesOf(context).enabled;
    _updateCandidate();
  }

  @override
  void didUpdateWidget(covariant FeedAutoplay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_observesCard) _fullyVisible = false;
    _updateCandidate();
  }

  @override
  void dispose() {
    VisibilityDetectorController.instance.forget(_key);
    _fullyVisible = false;
    _updateCandidate();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_observesCard) {
      return _FeedAutoplayScope(allowed: false, child: widget.child);
    }
    return VisibilityDetector(
      key: _key,
      onVisibilityChanged: (info) {
        if (!mounted) return;
        // visibleFraction rounds up when less than 1% of the card is clipped.
        _fullyVisible = !info.size.isEmpty &&
            info.visibleBounds == (Offset.zero & info.size);
        _updateCandidate();
      },
      child: ValueListenableBuilder<_FeedAutoplayState?>(
        valueListenable: _active,
        child: widget.child,
        builder: (_, active, child) => _FeedAutoplayScope(
          allowed: active == this,
          sharedSourceOwner: widget.acceptsSharedSource ? this : null,
          child: child!,
        ),
      ),
    );
  }
}

/// Registers eligible media once a shared post resolves to its source.
class FeedAutoplaySource extends StatefulWidget {
  const FeedAutoplaySource({super.key, required this.child});

  final Widget child;

  @override
  State<FeedAutoplaySource> createState() => _FeedAutoplaySourceState();
}

class _FeedAutoplaySourceState extends State<FeedAutoplaySource> {
  _FeedAutoplayState? _owner;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final owner = context
        .dependOnInheritedWidgetOfExactType<_FeedAutoplayScope>()
        ?.sharedSourceOwner;
    if (_owner == owner) return;
    _owner?._removeSharedSource(this);
    _owner = owner;
    _owner?._addSharedSource(this);
  }

  @override
  void dispose() {
    _owner?._removeSharedSource(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _FeedAutoplayScope extends InheritedWidget {
  const _FeedAutoplayScope({
    required this.allowed,
    this.sharedSourceOwner,
    required super.child,
  });

  final bool allowed;
  final _FeedAutoplayState? sharedSourceOwner;

  @override
  bool updateShouldNotify(_FeedAutoplayScope oldWidget) =>
      allowed != oldWidget.allowed ||
      sharedSourceOwner != oldWidget.sharedSourceOwner;
}
