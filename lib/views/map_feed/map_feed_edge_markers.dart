import 'dart:math' as math;

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/map_directions_api.dart';
import 'package:chatterloop_app/models/user_models/user_auth_model.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'map_feed_destination_overlay.dart';

const mapFeedEdgeMarkerOpacity = .7;

class MapFeedEdgeMarkers extends StatelessWidget {
  const MapFeedEdgeMarkers({
    super.key,
    required this.viewportInsets,
    required this.rightControls,
    required this.destination,
    required this.destinationPoint,
    required this.onDestinationTap,
    required this.locationPoint,
    required this.user,
    required this.onLocationTap,
    this.destinationIcon,
  });

  final EdgeInsets viewportInsets;
  final List<Rect> rightControls;
  final MapPlace? destination;
  final ValueListenable<Offset?> destinationPoint;
  final VoidCallback? onDestinationTap;
  final ValueListenable<Offset?> locationPoint;
  final UserAccount user;
  final VoidCallback? onLocationTap;
  final Widget? destinationIcon;

  @override
  Widget build(BuildContext context) {
    final destination = this.destination;
    final onDestinationTap = this.onDestinationTap;
    final onLocationTap = this.onLocationTap;
    final name = user.isActingAsEntity
        ? (user.activeEntity?.name ?? user.activeUsername)
        : user.personalDisplayName;
    final avatar = Material(
      color: cl(context).surface,
      elevation: 3,
      shape: const CircleBorder(),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: CLAvatar(
          id: user.activeAvatarSeed,
          name: name,
          src: user.activeAvatarSrc == 'N/A' ? null : user.activeAvatarSrc,
          kind: name.isEmpty ? 'anonymous' : null,
          size: 32,
        ),
      ),
    );
    return LayoutBuilder(builder: (context, constraints) {
      final viewport =
          viewportInsets.deflateRect(Offset.zero & constraints.biggest);
      return AnimatedBuilder(
        animation: Listenable.merge([destinationPoint, locationPoint]),
        child: avatar,
        builder: (context, avatar) {
          final destinationBounds = mapFeedEdgeMarkerBounds(
              viewport, destinationPoint.value, rightControls);
          final locationBounds = onLocationTap == null
              ? null
              : mapFeedEdgeMarkerBounds(
                  viewport, locationPoint.value, rightControls);
          return Stack(children: [
            if (destinationBounds != null &&
                destination != null &&
                onDestinationTap != null)
              _button(
                destinationBounds,
                'Focus destination',
                onDestinationTap,
                MapFeedDestinationCard(
                    isDroppedPin: destination.isDroppedPin,
                    icon: destinationIcon),
              ),
            if (locationBounds != null)
              _button(
                  locationBounds, 'Focus my location', onLocationTap!, avatar!),
          ]);
        },
      );
    });
  }

  Widget _button(Rect bounds, String label, VoidCallback onTap, Widget marker) {
    return Positioned.fromRect(
      rect: bounds,
      child: Tooltip(
        message: label,
        child: Semantics(
          button: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Center(
              child: Opacity(opacity: mapFeedEdgeMarkerOpacity, child: marker),
            ),
          ),
        ),
      ),
    );
  }
}

Rect? mapFeedEdgeMarkerBounds(
    Rect viewport, Offset? point, List<Rect> rightControls,
    {double extraRight = 0}) {
  const touchSize = 44.0;
  const margin = 8.0;
  if (point == null || !point.isFinite || viewport.contains(point)) return null;
  final markerViewport = Rect.fromLTRB(viewport.left, viewport.top,
      viewport.right - extraRight, viewport.bottom);
  final bounds = markerViewport.deflate(touchSize / 2 + margin);
  if (bounds.isEmpty) return null;

  // Intersect the ray from the visible map center with the marker bounds.
  final direction = point - bounds.center;
  final horizontal = direction.dx.abs() / (bounds.width / 2);
  final vertical = direction.dy.abs() / (bounds.height / 2);
  final center = bounds.center + direction / math.max(horizontal, vertical);
  var badge =
      Rect.fromCenter(center: center, width: touchSize, height: touchSize);
  for (final control in rightControls) {
    final decoratedBadge = Rect.fromLTRB(
        badge.left, badge.top, badge.right + extraRight, badge.bottom);
    if (decoratedBadge.overlaps(control.inflate(margin))) {
      final left = math.max(viewport.left + margin,
          control.left - badge.width - margin - extraRight);
      badge = badge.shift(Offset(left - badge.left, 0));
    }
  }
  return badge;
}
