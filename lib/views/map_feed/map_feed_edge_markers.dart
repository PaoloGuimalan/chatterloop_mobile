import 'dart:math' as math;

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/map_directions_api.dart';
import 'package:chatterloop_app/models/user_models/user_auth_model.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'map_feed_destination_overlay.dart';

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
  });

  static const _touchSize = 44.0;
  static const _margin = 8.0;

  final EdgeInsets viewportInsets;
  final List<Rect> rightControls;
  final MapPlace? destination;
  final ValueListenable<Offset?> destinationPoint;
  final VoidCallback? onDestinationTap;
  final ValueListenable<Offset?> locationPoint;
  final UserAccount user;
  final VoidCallback? onLocationTap;

  @override
  Widget build(BuildContext context) {
    final destination = this.destination;
    final onDestinationTap = this.onDestinationTap;
    final onLocationTap = this.onLocationTap;
    final avatar = Material(
      color: cl(context).surface,
      elevation: 3,
      shape: const CircleBorder(),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: CLAvatar(
          id: user.activeAvatarSeed,
          name: user.activeDisplayName,
          src: user.activeAvatarSrc,
          kind: user.activeDisplayName.isEmpty ? 'anonymous' : null,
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
          final destinationBounds =
              _markerBounds(viewport, destinationPoint.value);
          final locationBounds = onLocationTap == null
              ? null
              : _markerBounds(viewport, locationPoint.value);
          return Stack(children: [
            if (destinationBounds != null &&
                destination != null &&
                onDestinationTap != null)
              _button(
                destinationBounds,
                'Focus destination',
                onDestinationTap,
                MapFeedDestinationCard(isDroppedPin: destination.isDroppedPin),
              ),
            if (locationBounds != null)
              _button(
                  locationBounds, 'Focus my location', onLocationTap!, avatar!),
          ]);
        },
      );
    });
  }

  Rect? _markerBounds(Rect viewport, Offset? point) {
    if (point == null || !point.isFinite || viewport.contains(point)) {
      return null;
    }
    final bounds = viewport.deflate(_touchSize / 2 + _margin);
    if (bounds.isEmpty) return null;

    // Intersect the ray from the visible map center with the marker bounds.
    final direction = point - bounds.center;
    final horizontal = direction.dx.abs() / (bounds.width / 2);
    final vertical = direction.dy.abs() / (bounds.height / 2);
    final center = bounds.center + direction / math.max(horizontal, vertical);
    final rect =
        Rect.fromCenter(center: center, width: _touchSize, height: _touchSize);
    return _clearRightControls(rect, viewport);
  }

  Rect _clearRightControls(Rect badge, Rect viewport) {
    for (final control in rightControls) {
      if (badge.overlaps(control.inflate(_margin))) {
        final left = math.max(
            viewport.left + _margin, control.left - badge.width - _margin);
        badge = badge.shift(Offset(left - badge.left, 0));
      }
    }
    return badge;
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
            child: Center(child: marker),
          ),
        ),
      ),
    );
  }
}
