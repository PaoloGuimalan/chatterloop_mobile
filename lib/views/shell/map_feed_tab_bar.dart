import 'dart:math' as math;

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:flutter/material.dart';

typedef MapFeedPanelLayout = ({double height, bool landscape, bool searching});

const _emptyPanelLayout = (height: 0.0, landscape: false, searching: false);

/// Reveals the existing tab bar over Map Feed without changing its layout.
class MapFeedTabBar extends StatefulWidget {
  const MapFeedTabBar({
    super.key,
    required this.content,
    required this.bar,
    this.enabled = true,
  });

  static const tabSize = 46.0;
  static const verticalPadding = 8.0;
  static const barHeight = tabSize + 2 * verticalPadding + 1;

  final Widget content;
  final Widget bar;
  final bool enabled;

  static Animation<double> progressOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_TabBarProgress>()?.progress ??
      const AlwaysStoppedAnimation(1);

  static ValueNotifier<MapFeedPanelLayout>? panelLayoutOf(
          BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_TabBarProgress>()?.panel;

  @override
  State<MapFeedTabBar> createState() => _MapFeedTabBarState();
}

class _MapFeedTabBarState extends State<MapFeedTabBar>
    with SingleTickerProviderStateMixin {
  bool _expanded = true;
  late final _controller = AnimationController(
    vsync: this,
    value: 1,
    duration: const Duration(milliseconds: 200),
  );
  late final _progress = _controller.drive(CurveTween(curve: Curves.easeInOut));
  final _panel = ValueNotifier<MapFeedPanelLayout>(_emptyPanelLayout);

  @override
  void didUpdateWidget(covariant MapFeedTabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled) {
      _expanded = true;
      _controller.value = 1;
      _panel.value = _emptyPanelLayout;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _panel.dispose();
    super.dispose();
  }

  void _toggleTabs() {
    setState(() => _expanded = !_expanded);
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = _expanded ? 1 : 0;
    } else if (_expanded) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  Widget build(BuildContext context) => Stack(
        fit: StackFit.expand,
        children: [
          _TabBarProgress(
              progress: _progress, panel: _panel, child: widget.content),
          if (widget.enabled)
            Positioned(left: 0, right: 0, bottom: 0, child: _buildBar(context)),
        ],
      );

  Widget _buildBar(BuildContext context) {
    final palette = cl(context);
    final safeInsets = MediaQuery.paddingOf(context);
    return AnimatedBuilder(
      animation: Listenable.merge([_progress, _panel]),
      child: ExcludeFocus(
        excluding: !_expanded,
        child: ExcludeSemantics(
          excluding: !_expanded,
          child: IgnorePointer(ignoring: !_expanded, child: widget.bar),
        ),
      ),
      builder: (context, bar) {
        final layout = _panel.value;
        if (layout.searching && View.of(context).viewInsets.bottom > 0) {
          return const SizedBox.shrink();
        }
        return Padding(
          // The overlay replaces the system inset with the bar's own SafeArea.
          padding: EdgeInsets.only(
              bottom: safeInsets.bottom * (1 - _progress.value)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: EdgeInsets.only(
                    left: safeInsets.left, right: safeInsets.right),
                child: SizedBox(
                  width: double.infinity,
                  height: 48 +
                      (layout.landscape ? 0 : layout.height) -
                      (layout.landscape ? 0 : 1 - _progress.value) *
                          math.min(layout.height, safeInsets.bottom),
                  child: Align(
                    alignment: layout.landscape
                        ? Alignment.topRight
                        : Alignment.topCenter,
                    child: Tooltip(
                      message: _expanded ? 'Hide tabs' : 'Show tabs',
                      child: Material(
                        type: MaterialType.transparency,
                        child: InkWell(
                          onTap: _toggleTabs,
                          borderRadius: BorderRadius.circular(24),
                          child: SizedBox.square(
                            dimension: 48,
                            child: Center(
                              child: Material(
                                color: palette.surface,
                                elevation: 2,
                                borderRadius: BorderRadius.circular(14),
                                child: SizedBox(
                                  width: 34,
                                  height: 28,
                                  child: Center(
                                    child: Transform.rotate(
                                      angle: _progress.value * math.pi,
                                      child: Icon(Icons.keyboard_arrow_up,
                                          size: 20, color: palette.text2),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              ClipRect(
                child: Align(
                  alignment: Alignment.topCenter,
                  heightFactor: _progress.value,
                  child: bar,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _TabBarProgress extends InheritedWidget {
  const _TabBarProgress({
    required this.progress,
    required this.panel,
    required super.child,
  });

  final Animation<double> progress;
  final ValueNotifier<MapFeedPanelLayout> panel;

  @override
  bool updateShouldNotify(_TabBarProgress oldWidget) =>
      progress != oldWidget.progress;
}
