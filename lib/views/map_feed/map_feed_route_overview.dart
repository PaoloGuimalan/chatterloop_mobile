import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

const _mercatorLimit = 85.05112878;
const _worldTileSize = 512.0;

/// Frames a route in the unobstructed part of the view using a north-up,
/// overhead camera. Insets are expressed in logical pixels.
CameraPosition? mapFeedRouteOverview(
    Iterable<LatLng> points, Size viewport, EdgeInsets insets,
    {double maxZoom = 18}) {
  final visible = insets.deflateRect(Offset.zero & viewport);
  if (points.isEmpty || visible.width < 24 || visible.height < 24) {
    return null;
  }
  final origin = points.first.longitude;
  var west = double.infinity;
  var east = -double.infinity;
  var north = double.infinity;
  var south = -double.infinity;
  for (final point in points) {
    // Unwrap around the departure so a route across the date line stays close.
    final x = (origin + _wrapLongitude(point.longitude - origin) + 180) / 360;
    final latitude = point.latitude.clamp(-_mercatorLimit, _mercatorLimit);
    final sinLatitude = math.sin(latitude * math.pi / 180);
    final y =
        .5 - math.log((1 + sinLatitude) / (1 - sinLatitude)) / (4 * math.pi);
    west = math.min(west, x);
    east = math.max(east, x);
    north = math.min(north, y);
    south = math.max(south, y);
  }
  final scale =
      math.min(visible.width / (east - west), visible.height / (south - north));
  final zoom =
      (math.log(scale / _worldTileSize) / math.ln2).clamp(0.0, maxZoom);
  final pixelsPerWorld = _worldTileSize * math.pow(2, zoom);
  final shift = (Offset.zero & viewport).center - visible.center;
  final x = (west + east) / 2 + shift.dx / pixelsPerWorld;
  final y = ((north + south) / 2 + shift.dy / pixelsPerWorld).clamp(0.0, 1.0);
  final latitude =
      math.atan(math.exp(math.pi * (1 - 2 * y))) * 360 / math.pi - 90;
  return CameraPosition(
    target: LatLng(latitude, _wrapLongitude(x * 360 - 180)),
    zoom: zoom,
    bearing: 0,
    tilt: 0,
  );
}

double _wrapLongitude(double longitude) => (longitude + 180) % 360 - 180;
