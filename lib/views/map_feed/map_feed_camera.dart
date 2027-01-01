import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:geolocator/geolocator.dart' show Geolocator;
import 'package:maplibre_gl/maplibre_gl.dart';

const _mercatorLimit = 85.05112878;
const _worldTileSize = 512.0;
const _cameraDistanceInViewHeights = 1.5;

class MapFeedMarkerFlight {
  MapFeedMarkerFlight(this.start, this.end, LatLng marker) {
    final meters = Geolocator.distanceBetween(start.target.latitude,
        start.target.longitude, marker.latitude, marker.longitude);
    _overviewZoom = math.max(
        0,
        math.min(math.min(start.zoom, end.zoom) - .9,
            15 - math.log(math.max(1, meters / 510)) / math.ln2));
    _flatten = start.tilt > 0 ? 340 : 0;
    _outAt = _flatten + 250;
    _glideAt = _outAt + _pulses;
    _inAt = _glideAt + math.min(900, 650 + meters * .08);
    _tiltAt = _inAt + _pulses;
    _endAt = _tiltAt + (end.tilt > 0 ? 250 : 0);
  }

  static const _pulseDuration = 330;
  static const _pulseInterval = _pulseDuration + 50;
  static const _pulses = 2 * _pulseInterval + _pulseDuration;
  final CameraPosition start;
  final CameraPosition end;
  late final double _overviewZoom;
  late final int _flatten, _outAt, _glideAt;
  late final double _inAt, _tiltAt, _endAt;

  double _ease(double progress) => progress * progress * (3 - 2 * progress);
  double _mix(double from, double to, double progress) =>
      from + (to - from) * progress;

  double _pulse(double elapsed) {
    final beat = elapsed ~/ _pulseInterval;
    final progress =
        math.min(1.0, (elapsed - beat * _pulseInterval) / _pulseDuration);
    return (beat + _ease(progress)) / 3;
  }

  bool finished(Duration elapsed) => elapsed.inMilliseconds >= _endAt;

  CameraPosition at(Duration elapsed) {
    final ms = elapsed.inMicroseconds / 1000;
    if (ms >= _endAt) return end;
    var zoom = start.zoom;
    var tilt = 0.0;
    var travel = 0.0;
    if (ms < _flatten) {
      tilt = _mix(start.tilt, 0, _ease(ms / _flatten));
    } else if (ms >= _tiltAt) {
      zoom = end.zoom;
      tilt = end.tilt * _ease((ms - _tiltAt) / (_endAt - _tiltAt));
      travel = 1;
    } else if (ms >= _inAt) {
      zoom = _mix(_overviewZoom, end.zoom, _pulse(ms - _inAt));
      travel = 1;
    } else if (ms >= _glideAt) {
      zoom = _overviewZoom;
      travel = _ease((ms - _glideAt) / (_inAt - _glideAt));
    } else if (ms >= _outAt) {
      zoom = _mix(start.zoom, _overviewZoom, _pulse(ms - _outAt));
    }
    return CameraPosition(
      target: LatLng(
        _mix(start.target.latitude, end.target.latitude, travel),
        _wrapLongitude(start.target.longitude +
            _wrapLongitude(end.target.longitude - start.target.longitude) *
                travel),
      ),
      zoom: zoom,
      bearing: (start.bearing +
              _wrapLongitude(end.bearing - start.bearing) * travel) %
          360,
      tilt: tilt,
    );
  }
}

Offset? mapFeedAnchorOffset(
  Offset projected,
  LatLng anchor,
  CameraPosition camera,
  Size viewport,
  EdgeInsets cameraInsets,
) {
  final nativeOffset = projected.isFinite ? projected : null;
  if (camera.tilt <= 0 || viewport.isEmpty) return nativeOffset;

  final worldSize = _worldTileSize * math.pow(2, camera.zoom);
  final east = _wrapLongitude(anchor.longitude - camera.target.longitude) *
      worldSize /
      360;
  final south =
      (_mercatorY(anchor.latitude) - _mercatorY(camera.target.latitude)) *
          worldSize;
  final bearing = camera.bearing * math.pi / 180;
  final tilt = camera.tilt * math.pi / 180;
  final down = south * math.cos(bearing) - east * math.sin(bearing);
  final depth =
      viewport.height * _cameraDistanceInViewHeights - down * math.sin(tilt);
  if (depth > 0) return nativeOffset;

  // Native projection divides by signed depth, which mirrors points behind
  // the camera. Keep their direction and place them beyond the viewport.
  final right = east * math.cos(bearing) + south * math.sin(bearing);
  final vertical = down * math.cos(tilt);
  final direction = Offset(right, vertical);
  final extent = math.max(right.abs(), vertical.abs());
  final origin = cameraInsets.deflateRect(Offset.zero & viewport).center;
  return origin + direction * (2 * viewport.longestSide / extent);
}

/// Frames a route in the unobstructed part of the view using a north-up camera.
/// Insets are expressed in logical pixels.
CameraPosition? mapFeedRouteOverview(
    Iterable<LatLng> points, Size viewport, EdgeInsets insets,
    {double maxZoom = 18, double tilt = 0}) {
  final view = Offset.zero & viewport;
  final visible = insets.deflateRect(view);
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
    final y = _mercatorY(point.latitude);
    west = math.min(west, x);
    east = math.max(east, x);
    north = math.min(north, y);
    south = math.max(south, y);
  }
  final radians = tilt * math.pi / 180;
  final cosTilt = math.cos(radians);
  // MapLibre's field of view gives it a camera distance of 1.5 view heights.
  final perspective =
      math.sin(radians) / (_cameraDistanceInViewHeights * viewport.height);
  final offset = visible.center - view.center;
  final groundY = offset.dy / (cosTilt + offset.dy * perspective);
  final groundX = offset.dx * (1 - groundY * perspective);
  final halfWidth = (east - west) / 2;
  final halfHeight = (south - north) / 2;

  bool fits(double zoom) {
    final scale = _worldTileSize * math.pow(2, zoom);
    for (final y in [
      groundY - halfHeight * scale,
      groundY + halfHeight * scale
    ]) {
      final depth = 1 - y * perspective;
      if (depth <= 0) return false;
      final screenY = view.center.dy + y * cosTilt / depth;
      final left = view.center.dx + (groundX - halfWidth * scale) / depth;
      final right = view.center.dx + (groundX + halfWidth * scale) / depth;
      if (screenY < visible.top ||
          screenY > visible.bottom ||
          left < visible.left ||
          right > visible.right) {
        return false;
      }
    }
    return true;
  }

  var zoom = maxZoom;
  if (!fits(maxZoom)) {
    var low = 0.0;
    var high = maxZoom;
    for (var i = 0; i < 24; i++) {
      final middle = (low + high) / 2;
      if (fits(middle)) {
        low = middle;
      } else {
        high = middle;
      }
    }
    zoom = low;
  }
  final pixelsPerWorld = _worldTileSize * math.pow(2, zoom);
  final x = (west + east) / 2 - groundX / pixelsPerWorld;
  final y = ((north + south) / 2 - groundY / pixelsPerWorld).clamp(0.0, 1.0);
  final latitude =
      math.atan(math.exp(math.pi * (1 - 2 * y))) * 360 / math.pi - 90;
  return CameraPosition(
    target: LatLng(latitude, _wrapLongitude(x * 360 - 180)),
    zoom: zoom,
    bearing: 0,
    tilt: tilt,
  );
}

double _mercatorY(double latitude) {
  final sinLatitude =
      math.sin(latitude.clamp(-_mercatorLimit, _mercatorLimit) * math.pi / 180);
  return .5 - math.log((1 + sinLatitude) / (1 - sinLatitude)) / (4 * math.pi);
}

double _wrapLongitude(double longitude) => (longitude + 180) % 360 - 180;
