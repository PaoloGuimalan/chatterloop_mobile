import 'dart:math' as math;

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

class MapFeedDestinationOverlay extends StatelessWidget {
  const MapFeedDestinationOverlay({
    super.key,
    required this.point,
    required this.name,
    required this.address,
    required this.showDetails,
    required this.viewportInsets,
    this.isDroppedPin = false,
    this.icon,
  });

  final ValueListenable<Offset?> point;
  final String name;
  final String address;
  final bool showDetails;
  final EdgeInsets viewportInsets;
  final bool isDroppedPin;
  final Widget? icon;

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    final typography = Theme.of(context).textTheme;
    final normalizedName = name.trim().toLowerCase();
    final addressLine = address
        .split(',')
        .map((part) => part.trim())
        .where(
            (part) => part.isNotEmpty && part.toLowerCase() != normalizedName)
        .take(2)
        .join(', ');
    return IgnorePointer(
      child: ExcludeSemantics(
        child: ClipRect(
          child: ValueListenableBuilder<Offset?>(
            valueListenable: point,
            child: Stack(
              alignment: Alignment.bottomCenter,
              children: [
                Positioned(
                  bottom: 2,
                  child: Transform.rotate(
                    angle: math.pi / 4,
                    child: ColoredBox(
                      color: palette.surface,
                      child: const SizedBox.square(dimension: 9),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: MapFeedDestinationCard(
                    isDroppedPin: isDroppedPin,
                    icon: icon,
                    details: showDetails
                        ? Padding(
                            padding: const EdgeInsets.fromLTRB(7, 2, 5, 2),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 164),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                spacing: 2,
                                children: [
                                  Text(
                                    name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: typography.labelMedium?.copyWith(
                                      color: palette.text,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  if (addressLine.isNotEmpty)
                                    Text(
                                      addressLine,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: typography.bodySmall?.copyWith(
                                        color: palette.text2,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          )
                        : null,
                  ),
                ),
              ],
            ),
            builder: (context, offset, callout) {
              if (offset == null || !offset.isFinite) {
                return const SizedBox.expand();
              }
              return LayoutBuilder(builder: (context, constraints) {
                final viewport = viewportInsets
                    .deflateRect(Offset.zero & constraints.biggest);
                if (!viewport.contains(offset)) return const SizedBox.expand();
                return Stack(clipBehavior: Clip.none, children: [
                  Positioned(
                    left: offset.dx,
                    top: offset.dy,
                    child: FractionalTranslation(
                      translation: const Offset(-.5, -1),
                      child: callout,
                    ),
                  ),
                ]);
              });
            },
          ),
        ),
      ),
    );
  }
}

class MapFeedDestinationCard extends StatelessWidget {
  const MapFeedDestinationCard({
    super.key,
    required this.isDroppedPin,
    this.details,
    this.icon,
  });

  final bool isDroppedPin;
  final Widget? details;
  final Widget? icon;

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    return Material(
      color: palette.surface,
      elevation: 3,
      borderRadius: BorderRadius.circular(11),
      child: Padding(
        padding: const EdgeInsets.all(5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: palette.brandSoft,
                borderRadius: BorderRadius.circular(7),
              ),
              child: SizedBox.square(
                dimension: 25,
                child: icon ??
                    Icon(
                      isDroppedPin
                          ? Icons.push_pin_rounded
                          : Icons.flag_rounded,
                      color: palette.brand,
                      size: 17,
                    ),
              ),
            ),
            if (details != null) details!,
          ],
        ),
      ),
    );
  }
}
