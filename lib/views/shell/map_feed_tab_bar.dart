import 'dart:math' as math;

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:flutter/material.dart';

/// Reveals the existing tab bar over Map Feed without changing its layout.
class MapFeedTabBar extends StatefulWidget {
  const MapFeedTabBar({super.key, required this.bar});

  static const tabSize = 46.0;
  static const verticalPadding = 8.0;
  static const barHeight = tabSize + 2 * verticalPadding + 1;

  final Widget bar;

  @override
  State<MapFeedTabBar> createState() => _MapFeedTabBarState();
}

class _MapFeedTabBarState extends State<MapFeedTabBar> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    final safeInsets = MediaQuery.paddingOf(context);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 200);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: _expanded ? 1 : 0),
      duration: duration,
      curve: Curves.easeInOut,
      child: ExcludeFocus(
        excluding: !_expanded,
        child: ExcludeSemantics(
          excluding: !_expanded,
          child: IgnorePointer(ignoring: !_expanded, child: widget.bar),
        ),
      ),
      builder: (context, progress, bar) => Padding(
        padding: EdgeInsets.only(bottom: safeInsets.bottom * (1 - progress)),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: EdgeInsets.only(
                  left: safeInsets.left, right: safeInsets.right),
              child: Tooltip(
                message: _expanded ? 'Hide tabs' : 'Show tabs',
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: () => setState(() => _expanded = !_expanded),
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
                                angle: progress * math.pi,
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
            ClipRect(
              child: Align(
                alignment: Alignment.topCenter,
                heightFactor: progress,
                child: bar,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
