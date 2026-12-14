import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

const _roadClasses = {
  'motorway',
  'trunk',
  'primary',
  'secondary',
  'tertiary',
  'minor',
  'service',
};

/// Match against roads already drawn by the map, without sending a GPS fix
/// to a separate service. A missing or implausible match leaves the fix alone.
Future<LatLng?> findMapFeedRoad(
  MapLibreMapController map,
  Position fix, {
  required double screenScale,
}) async {
  if (!_canMatch(fix)) return null;
  try {
    final point = await map
        .toScreenLocation(LatLng(fix.latitude, fix.longitude))
        .timeout(const Duration(milliseconds: 150));
    if (!point.x.isFinite || !point.y.isFinite) return null;
    final features = await map
        .queryRenderedFeaturesInRect(
          Rect.fromCircle(
            center: Offset(point.x.toDouble(), point.y.toDouble()),
            radius: 96 * screenScale,
          ),
          const ['Road network'],
          null,
        )
        .timeout(const Duration(milliseconds: 200));
    return matchMapFeedRoad(fix, features);
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  } on TimeoutException {
    return null;
  }
}

bool _canMatch(Position fix) =>
    fix.latitude.isFinite &&
    fix.longitude.isFinite &&
    fix.accuracy.isFinite &&
    fix.accuracy >= 0 &&
    fix.accuracy <= 45;

LatLng? matchMapFeedRoad(Position fix, Iterable<Object?> features) {
  if (!_canMatch(fix)) return null;
  const metersPerDegree = 111195.0;
  final longitudeScale =
      metersPerDegree * math.cos(fix.latitude * math.pi / 180);
  if (longitudeScale < 1) return null;
  final radius = (fix.accuracy * 1.5).clamp(12.0, 30.0);
  final useHeading = fix.hasSpeed &&
      fix.speed >= 3 &&
      fix.hasHeading &&
      fix.heading.isFinite &&
      fix.heading >= 0 &&
      fix.heading < 360;
  var bestScore = double.infinity;
  LatLng? best;

  Offset? localPoint(Object? coordinate) {
    if (coordinate is! List || coordinate.length < 2) return null;
    final lon = coordinate[0];
    final lat = coordinate[1];
    if (lon is! num || lat is! num || !lon.isFinite || !lat.isFinite) {
      return null;
    }
    return Offset(
      _angleDifference(lon - fix.longitude) * longitudeScale,
      (lat - fix.latitude) * metersPerDegree,
    );
  }

  for (final feature in features) {
    if (feature is! Map) continue;
    final properties = feature['properties'];
    final geometry = feature['geometry'];
    if (properties is! Map ||
        !_roadClasses.contains(properties['class']) ||
        geometry is! Map ||
        geometry['coordinates'] is! List) {
      continue;
    }
    final coordinates = geometry['coordinates'] as List;
    final lines = switch (geometry['type']) {
      'LineString' => [coordinates],
      'MultiLineString' => coordinates.whereType<List>(),
      _ => const <List>[],
    };
    for (final line in lines) {
      Offset? previous;
      for (final coordinate in line) {
        final start = previous;
        final end = previous = localPoint(coordinate);
        if (start == null || end == null) continue;
        final lineVector = end - start;
        final lengthSquared = lineVector.distanceSquared;
        if (lengthSquared == 0) continue;
        final fraction =
            (-(start.dx * lineVector.dx + start.dy * lineVector.dy) /
                    lengthSquared)
                .clamp(0.0, 1.0);
        final nearest = start + lineVector * fraction;
        final distance = nearest.distance;
        if (distance > radius) continue;

        var headingError = 0.0;
        if (useHeading) {
          final bearing =
              math.atan2(lineVector.dx, lineVector.dy) * 180 / math.pi;
          final forward = _angleDifference(bearing - fix.heading).abs();
          headingError = switch (properties['oneway']) {
            1 || '1' => forward,
            -1 || '-1' => 180 - forward,
            _ => math.min(forward, 180 - forward),
          };
          if (headingError > 60) continue;
        }
        final score = distance + headingError / 4;
        if (score >= bestScore) continue;
        bestScore = score;
        best = LatLng(
          fix.latitude + nearest.dy / metersPerDegree,
          _angleDifference(fix.longitude + nearest.dx / longitudeScale),
        );
      }
    }
  }
  return best;
}

double _angleDifference(num angle) => (angle + 180) % 360 - 180.0;
