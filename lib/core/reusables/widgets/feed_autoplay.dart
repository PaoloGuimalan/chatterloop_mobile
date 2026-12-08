import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:visibility_detector/visibility_detector.dart';

/// Gives the first fully visible video card in the feed the autoplay slot.
class FeedAutoplay extends StatefulWidget {
  const FeedAutoplay({super.key, required this.eligible, required this.child});

  final bool eligible;
  final Widget child;

  static bool? allowedOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_FeedAutoplayScope>()?.allowed;

  @override
  State<FeedAutoplay> createState() => _FeedAutoplayState();
}

class _FeedAutoplayState extends State<FeedAutoplay> {
  static final _visible = <Object>{};
  static final _active = ValueNotifier<Object?>(null);
  final _key = UniqueKey();
  bool _fullyVisible = false;
  bool _routeCurrent = false;

  void _updateCandidate() {
    final added = widget.eligible && _fullyVisible && _routeCurrent;
    if (added ? !_visible.add(this) : !_visible.remove(this)) return;
    // Visibility callbacks arrive in batches. Pick from the final set for
    // this frame before notifying any of the players.
    scheduleMicrotask(() => _active.value = _visible.firstOrNull);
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
    if (oldWidget.eligible != widget.eligible) {
      _fullyVisible = false;
      _updateCandidate();
    }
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
    if (!widget.eligible) {
      return _FeedAutoplayScope(allowed: false, child: widget.child);
    }
    return VisibilityDetector(
      key: _key,
      onVisibilityChanged: (info) {
        if (!mounted) return;
        _fullyVisible = info.visibleFraction == 1;
        _updateCandidate();
      },
      child: ValueListenableBuilder<Object?>(
        valueListenable: _active,
        child: widget.child,
        builder: (_, active, child) =>
            _FeedAutoplayScope(allowed: active == this, child: child!),
      ),
    );
  }
}

class _FeedAutoplayScope extends InheritedWidget {
  const _FeedAutoplayScope({required this.allowed, required super.child});

  final bool allowed;

  @override
  bool updateShouldNotify(_FeedAutoplayScope oldWidget) =>
      allowed != oldWidget.allowed;
}
