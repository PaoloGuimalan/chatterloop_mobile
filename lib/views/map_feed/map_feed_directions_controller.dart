import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:chatterloop_app/core/requests/map_directions_api.dart';
import 'package:chatterloop_app/core/utils/map_feed_prefs.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

class MapFeedDirectionsController extends ChangeNotifier {
  MapFeedDirectionsController(this._api, {this.now = DateTime.now});

  final MapDirectionsApi _api;
  final DateTime Function() now;
  static const searchDebounce = Duration(milliseconds: 350);
  static const offRouteDelay = Duration(seconds: 5);
  static const rerouteCooldown = Duration(seconds: 30);

  bool searching = false;
  bool searchLoading = false;
  String? searchError;
  String query = '';
  List<MapPlace> places = const [];
  final _searchCache = <String, List<MapPlace>>{};
  Timer? _searchTimer;
  CancelToken? _searchRequest;

  MapTransport casual = MapTransport.walk;
  MapTransport vehicle = MapTransport.car;
  bool _driving = false;
  MapTransport get transport => _driving ? vehicle : casual;
  final _avoid = <MapAvoid>{};
  Set<MapAvoid> get avoid => Set.unmodifiable(_avoid);
  MapPlace? destination;
  bool preferVenueMarker = false;
  bool directionsRequested = false;
  bool resumeAvailable = false;
  bool expanded = false;
  bool routeLoading = false;
  String? routeError;
  List<MapRoute> routes = const [];
  int selected = 0;
  MapRoute? get route => routes.isEmpty ? null : routes[selected];
  int geometryVersion = 0;
  int overviewVersion = 0;
  Position? _position;
  LatLng? _origin;
  Timer? _routeTimer;
  CancelToken? _routeRequest;
  CancelToken? _placeRegistration;
  bool _disposed = false;
  String? _account;
  Future<void> _tripWrites = Future<void>.value();
  DateTime? _lastTripSave;
  LatLng? snappedPosition;

  bool guiding = false;
  bool _destinationReleased = false;
  bool rerouting = false;
  bool arrived = false;
  String? guidanceNotice;
  _RouteDistance? _distance;
  double _traveled = 0;
  int stepIndex = 0;
  DateTime? _lastFix;
  DateTime? _offRouteSince;
  int _offRouteFixes = 0;
  DateTime? _retryAfter;

  bool get previewing => destination != null && !guiding && !arrived;
  bool get hasPosition => _position != null;
  bool get showPanel => destination != null && !searching;
  bool get showsDestinationMarker =>
      destination != null && !arrived && !_destinationReleased;
  bool get canStart => route != null && hasPosition && !routeLoading;
  ({List<LatLng> completed, List<LatLng> remaining})? get pathProgress =>
      (guiding || arrived) && _traveled > 0
          ? _distance?.splitAt(_traveled)
          : null;
  double get remainingFraction =>
      _distance?.length == null || _distance!.length == 0
          ? 1
          : (1 - _traveled / _distance!.length).clamp(0, 1).toDouble();
  MapRouteStep? get currentStep {
    final steps = route?.steps;
    return steps != null && stepIndex < steps.length ? steps[stepIndex] : null;
  }

  MapRouteStep? get nextStep {
    final steps = route?.steps;
    return steps != null && stepIndex + 1 < steps.length
        ? steps[stepIndex + 1]
        : null;
  }

  double? get metersToNextStep {
    final step = nextStep;
    final distance = _distance;
    if (step == null || distance == null) return null;
    return math.max(0, distance.cumulative[step.start] - _traveled);
  }

  void openSearch() {
    searching = true;
    if (query.isNotEmpty &&
        places.isEmpty &&
        searchError == null &&
        !_searchCache.containsKey(query.toLowerCase())) {
      typeQuery(query, submit: true);
      return;
    }
    notifyListeners();
  }

  void closeSearch() {
    _cancelSearch();
    searching = false;
    searchLoading = false;
    notifyListeners();
  }

  void typeQuery(String input, {bool submit = false}) {
    final value = input.trim();
    final unchanged = value.toLowerCase() == query.toLowerCase();
    if (!searching || (unchanged && !submit)) return;
    if (submit && unchanged && _searchRequest != null) return;
    _cancelSearch();
    query = value;
    places = const [];
    searchError = null;
    searchLoading = value.isNotEmpty;
    if (searchLoading) {
      final cached = _searchCache[value.toLowerCase()];
      if (cached != null) {
        places = cached;
        searchLoading = false;
      } else if (!submit) {
        _searchTimer = Timer(searchDebounce, () => unawaited(_search(value)));
      }
    }
    notifyListeners();
    if (submit && searchLoading) unawaited(_search(value));
  }

  Future<void> _search(String value) async {
    _searchTimer = null;
    final request = _searchRequest = CancelToken();
    try {
      final result = await _api.search(value, request);
      if (_searchRequest != request || _disposed) return;
      if (_searchCache.length >= 20) {
        _searchCache.remove(_searchCache.keys.first);
      }
      _searchCache[value.toLowerCase()] = result;
      places = result;
    } catch (error) {
      if (_searchRequest != request || _disposed) return;
      searchError = _message(error, 'Couldn’t search for places.');
    } finally {
      if (!_disposed && _searchRequest == request) {
        _searchRequest = null;
        searchLoading = false;
        notifyListeners();
      }
    }
  }

  void _cancelSearch() {
    _searchTimer?.cancel();
    _searchTimer = null;
    _searchRequest?.cancel();
    _searchRequest = null;
  }

  void selectPlace(MapPlace place, {bool preferVenueMarker = false}) {
    if (guiding || resumeAvailable) _persistTrip(clear: true);
    _cancelSearch();
    searching = false;
    searchLoading = false;
    guiding = false;
    arrived = false;
    expanded = !_driving;
    destination = place;
    this.preferVenueMarker = preferVenueMarker;
    _destinationReleased = false;
    resumeAvailable = false;
    directionsRequested = false;
    _resetPreview();
    geometryVersion++;
    overviewVersion++;
    notifyListeners();
  }

  void updateSavedDestination(MapPlace place) {
    if (place.itemId == null || destination?.itemId != place.itemId) return;
    destination = place;
    if (guiding || resumeAvailable) _persistTrip();
    notifyListeners();
  }

  void requestDirections() {
    if (destination == null || directionsRequested) return;
    directionsRequested = true;
    _resetPreview();
  }

  void setDriving(bool value) {
    if (value == _driving) return;
    _driving = value;
    _transportChanged();
  }

  void setTransport(MapTransport value) {
    if (value == transport) return;
    if (_driving) {
      vehicle = value;
    } else {
      casual = value;
    }
    _transportChanged();
  }

  void _transportChanged() {
    if (resumeAvailable) {
      _persistTrip(clear: true);
      resumeAvailable = false;
    }
    _avoid.removeWhere((option) => !option.appliesTo(transport));
    _resetPreview(debounce: true);
  }

  void toggleAvoid(MapAvoid option) {
    if (!option.appliesTo(transport)) return;
    if (!_avoid.remove(option)) _avoid.add(option);
    _resetPreview(debounce: true);
  }

  void setExpanded(bool value) {
    if (value == expanded) return;
    expanded = value;
    notifyListeners();
  }

  void selectRoute(int index) {
    if (!previewing || index < 0 || index >= routes.length) {
      return;
    }
    _destinationReleased = false;
    if (index != selected) {
      selected = index;
      geometryVersion++;
    }
    overviewVersion++;
    notifyListeners();
  }

  void _resetPreview({bool debounce = false}) {
    _cancelRoute();
    guiding = false;
    arrived = false;
    _setRoutes(const []);
    routeError = null;
    routeLoading =
        directionsRequested && destination != null && _position != null;
    notifyListeners();
    if (!routeLoading) return;
    if (debounce) {
      _routeTimer = Timer(const Duration(milliseconds: 250), retryRoute);
    } else {
      retryRoute();
    }
  }

  void retryRoute() {
    final position = _position;
    if (directionsRequested &&
        destination != null &&
        position != null &&
        !guiding) {
      unawaited(_fetchRoute(position, reroute: false));
    }
  }

  Future<void> _fetchRoute(Position position, {required bool reroute}) async {
    final target = destination;
    if (target == null || _disposed) return;
    _cancelRoute();
    final cancel = _routeRequest = CancelToken();
    final origin = LatLng(position.latitude, position.longitude);
    routeLoading = !reroute;
    rerouting = reroute;
    routeError = null;
    notifyListeners();
    try {
      final result = await _api.directions(
        origin: origin,
        destination: target.point,
        mode: transport,
        avoid: avoid,
        reroute: reroute,
        cancel: cancel,
      );
      if (_disposed || _routeRequest != cancel) return;
      _origin = origin;
      _setRoutes(reroute ? [result.first] : result);
      if (reroute) {
        _startProgress();
        _persistTrip();
      }
    } catch (error) {
      if (_disposed || _routeRequest != cancel) return;
      if (reroute) {
        guidanceNotice =
            _message(error, 'Couldn’t reroute. Following the current route.');
        final value = error is DioException
            ? error.response?.headers.value('retry-after')
            : null;
        final seconds = int.tryParse(value ?? '') ?? 0;
        if (seconds > rerouteCooldown.inSeconds) {
          _retryAfter = now().add(Duration(seconds: seconds));
        }
      } else {
        routeError = _message(error, 'Couldn’t load directions.');
      }
    } finally {
      if (!_disposed && _routeRequest == cancel) {
        _routeRequest = null;
        routeLoading = false;
        rerouting = false;
        notifyListeners();
      }
    }
  }

  static String _message(Object error, String fallback) {
    if (error is! DioException) return fallback;
    if (error.response?.statusCode == 429) {
      return 'Too many map requests. Try again later.';
    }
    final data = error.response?.data;
    if (data is Map && data['code'] == 'no_route') {
      return 'No route found for these options.';
    }
    return fallback;
  }

  void _setRoutes(List<MapRoute> value) {
    if (routes.isEmpty && value.isEmpty) return;
    routes = value;
    selected = 0;
    geometryVersion++;
  }

  void _cancelRoute() {
    _routeTimer?.cancel();
    _routeTimer = null;
    _routeRequest?.cancel();
    _routeRequest = null;
    routeLoading = false;
    rerouting = false;
  }

  void startGuidance() {
    if (!canStart || guiding) return;
    guiding = true;
    _destinationReleased = false;
    arrived = false;
    _retryAfter = null;
    if (!resumeAvailable) _startProgress();
    resumeAvailable = false;
    _persistTrip();
    geometryVersion++;
    notifyListeners();
    final place = destination;
    final token = place?.placeToken;
    if (place != null &&
        token != null &&
        place.placeId == null &&
        !place.isDroppedPin) {
      unawaited(_registerDestination(place, token));
    }
  }

  Future<void> _registerDestination(MapPlace place, String token) async {
    final request = _placeRegistration = CancelToken();
    try {
      final saved = await _api.saveRouteDestination(token, request);
      if (_disposed ||
          _placeRegistration != request ||
          request.isCancelled ||
          !guiding ||
          !identical(destination, place) ||
          saved.placeId == null) {
        return;
      }
      destination = MapPlace(place.name, place.address, place.point,
          placeId: saved.placeId,
          type: saved.type,
          isVerified: saved.isVerified);
      _persistTrip();
      notifyListeners();
    } catch (_) {
      // The active route stays usable if saving the Place fails.
    } finally {
      if (_placeRegistration == request) _placeRegistration = null;
    }
  }

  void _cancelPlaceRegistration() {
    _placeRegistration?.cancel();
    _placeRegistration = null;
  }

  void _startProgress() {
    _distance = _RouteDistance(route!.points);
    _traveled = 0;
    stepIndex = 0;
    _lastFix = null;
    guidanceNotice = null;
    snappedPosition = null;
    _resetOffRoute();
  }

  void endGuidance() {
    if (arrived) {
      clearDestination();
      return;
    }
    _cancelRoute();
    guiding = false;
    _destinationReleased = true;
    snappedPosition = null;
    _persistTrip(clear: true);
    _resetOffRoute();
    geometryVersion++;
    notifyListeners();
  }

  void clearDestination() {
    _cancelRoute();
    if (guiding || resumeAvailable) _persistTrip(clear: true);
    destination = null;
    preferVenueMarker = false;
    directionsRequested = false;
    resumeAvailable = false;
    guiding = false;
    snappedPosition = null;
    arrived = false;
    routeError = null;
    _setRoutes(const []);
    geometryVersion++;
    notifyListeners();
  }

  void updatePosition(Position? position, {required bool foreground}) {
    final hadPosition = _position != null;
    _position = position;
    snappedPosition = null;
    if (position == null) {
      _resetOffRoute();
      if (guiding) guidanceNotice = 'Waiting for location…';
      if (destination != null && hadPosition) notifyListeners();
      return;
    }
    if (!hadPosition && destination != null && !guiding && routes.isEmpty) {
      retryRoute();
    }
    if (!guiding || !foreground) {
      _resetOffRoute();
      if (!hadPosition && destination != null) notifyListeners();
      return;
    }
    if (_lastFix != null && !position.timestamp.isAfter(_lastFix!)) return;
    final previousFix = _lastFix;
    _lastFix = position.timestamp;
    if (previousFix != null &&
        position.timestamp.difference(previousFix) >
            const Duration(seconds: 8)) {
      _resetOffRoute();
    }
    if (!position.accuracy.isFinite ||
        position.accuracy < 0 ||
        position.accuracy > 65 ||
        now().difference(position.timestamp) > const Duration(seconds: 20)) {
      _resetOffRoute();
      return;
    }
    final point = LatLng(position.latitude, position.longitude);
    final radius = math.max(45.0, position.accuracy + 22);
    final distance = _distance!;
    final match = distance.nearest(point);
    final nearOrigin = _origin != null &&
        _traveled < 70 &&
        _radial(point, _origin!) <= radius + 20;
    if (match.radial > radius) {
      if (nearOrigin) {
        _resetOffRoute();
      } else {
        _confirmOffRoute(position);
      }
      return;
    }
    _resetOffRoute();
    if (rerouting) _cancelRoute();
    guidanceNotice = null;
    final elapsed = previousFix == null
        ? null
        : position.timestamp.difference(previousFix).inMilliseconds / 1000;
    final previousProgress = _traveled;
    if (elapsed == null || elapsed > 8) {
      snappedPosition = distance.pointAt(match.traveled).point;
      _traveled = math.max(_traveled, match.traveled);
    } else {
      // Track progress on the current leg at loops and crossings. The
      // off-route decision still measures against the whole route.
      final speed = position.speed.isFinite ? math.max(25, position.speed) : 25;
      final reachable = _traveled + math.max(90, speed * elapsed + radius);
      final local = match.traveled <= reachable
          ? match
          : distance.nearest(point, maxTraveled: reachable);
      if (local.radial <= radius) {
        snappedPosition = distance.pointAt(local.traveled).point;
        _traveled = math.max(_traveled, local.traveled);
      }
    }
    final steps = route!.steps;
    while (stepIndex + 1 < steps.length &&
        distance.cumulative[steps[stepIndex].end] <= _traveled + 8) {
      stepIndex++;
    }
    if (distance.length - _traveled <= 28 &&
        _radial(point, route!.points.last) <= math.max(22, position.accuracy)) {
      arrived = true;
      guiding = false;
      _cancelRoute();
      _persistTrip(clear: true);
      geometryVersion++;
    } else if (_traveled > previousProgress) {
      geometryVersion++;
      if (_lastTripSave == null ||
          now().difference(_lastTripSave!).inSeconds >= 10) {
        _persistTrip();
      }
    }
    notifyListeners();
  }

  void _confirmOffRoute(Position position) {
    _offRouteSince ??= position.timestamp;
    _offRouteFixes++;
    if (_offRouteFixes < 3 ||
        position.timestamp.difference(_offRouteSince!) < offRouteDelay ||
        _routeRequest != null ||
        (_retryAfter?.isAfter(now()) ?? false)) {
      return;
    }
    _retryAfter = now().add(rerouteCooldown);
    unawaited(_fetchRoute(position, reroute: true));
  }

  void _resetOffRoute() {
    _offRouteSince = null;
    _offRouteFixes = 0;
  }

  void setAccount(String? account) {
    if (_account == account) return;
    _cancelPlaceRegistration();
    if (_account != null) {
      _cancelRoute();
      _cancelSearch();
      routes = const [];
      selected = 0;
      destination = null;
      preferVenueMarker = false;
      directionsRequested = false;
      resumeAvailable = false;
      guiding = false;
      arrived = false;
      snappedPosition = null;
      searching = false;
      searchLoading = false;
      searchError = null;
      routeError = null;
      query = '';
      places = const [];
      _searchCache.clear();
      geometryVersion++;
    }
    _account = account;
    if (account != null) unawaited(_restoreTrip(account));
    notifyListeners();
  }

  Future<void> _restoreTrip(String account) async {
    try {
      await _tripWrites;
      final stored = await MapFeedPrefs.readTrip(account);
      if (_disposed ||
          _account != account ||
          stored == null ||
          destination != null) {
        return;
      }
      final data = jsonDecode(stored) as Map<String, dynamic>;
      final place = MapPlace.fromJson(data['place'] as Map<String, dynamic>);
      final savedRoute =
          MapRoute.fromJson(data['route'] as Map<String, dynamic>);
      final mode = MapTransport.values.byName(data['transport'] as String);
      final savedAvoid = (data['avoid'] as List)
          .map((value) => MapAvoid.values.byName(value as String))
          .toSet();
      final progress = (data['progress'] as num).toDouble();
      if (!progress.isFinite || progress < 0) return;
      destination = place;
      preferVenueMarker = false;
      _destinationReleased = false;
      directionsRequested = true;
      resumeAvailable = true;
      _driving = mode == MapTransport.car ||
          mode == MapTransport.motorcycle ||
          mode == MapTransport.scooter;
      if (_driving) {
        vehicle = mode;
      } else {
        casual = mode;
      }
      _avoid
        ..clear()
        ..addAll(savedAvoid);
      _setRoutes([savedRoute]);
      _startProgress();
      _origin = savedRoute.points.first;
      _traveled = math.min(progress, _distance!.length);
      final steps = savedRoute.steps;
      while (stepIndex + 1 < steps.length &&
          _distance!.cumulative[steps[stepIndex].end] <= _traveled + 8) {
        stepIndex++;
      }
      notifyListeners();
    } on Object {
      // A missing or incompatible local snapshot does not block Map Feed.
    }
  }

  void _persistTrip({bool clear = false}) {
    final account = _account;
    if (account == null) return;
    _lastTripSave = now();
    final snapshot = clear
        ? null
        : jsonEncode({
            'place': destination!.toJson(),
            'route': route!.toJson(),
            'transport': transport.name,
            'avoid': _avoid.map((value) => value.name).toList(),
            'progress': _traveled,
          });
    _tripWrites = _tripWrites
        .then((_) => MapFeedPrefs.saveTrip(account, snapshot))
        .onError<Object>((_, __) {});
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelPlaceRegistration();
    _cancelSearch();
    _cancelRoute();
    super.dispose();
  }
}

const _metersPerDegree = 111195.0;

double _longitudeDelta(double value) => (value + 540) % 360 - 180;

double _lonScale(double latitude) =>
    _metersPerDegree * math.cos(latitude * math.pi / 180);

double _radial(LatLng from, LatLng to) {
  final x = _longitudeDelta(to.longitude - from.longitude) *
      _lonScale((from.latitude + to.latitude) / 2);
  final y = (to.latitude - from.latitude) * _metersPerDegree;
  return math.sqrt(x * x + y * y);
}

class _RouteDistance {
  _RouteDistance(this.points) {
    for (var i = 1; i < points.length; i++) {
      cumulative.add(cumulative.last + _radial(points[i - 1], points[i]));
    }
  }

  final List<LatLng> points;
  final List<double> cumulative = [0];
  double get length => cumulative.last;

  ({int segment, LatLng point}) pointAt(double distance) {
    var index = 1;
    while (index < cumulative.length - 1 && cumulative[index] < distance) {
      index++;
    }
    final a = points[index - 1];
    final b = points[index];
    final segment = cumulative[index] - cumulative[index - 1];
    final fraction = segment == 0
        ? 0.0
        : ((distance - cumulative[index - 1]) / segment).clamp(0.0, 1.0);
    return (
      segment: index,
      point: LatLng(
        a.latitude + (b.latitude - a.latitude) * fraction,
        _longitudeDelta(a.longitude +
            _longitudeDelta(b.longitude - a.longitude) * fraction),
      )
    );
  }

  ({List<LatLng> completed, List<LatLng> remaining}) splitAt(double distance) {
    final split = pointAt(distance);
    return (
      completed: [...points.take(split.segment), split.point],
      remaining: [split.point, ...points.skip(split.segment)],
    );
  }

  ({double radial, double traveled}) nearest(LatLng point,
      {double? maxTraveled}) {
    final scale = _lonScale(point.latitude);
    var closest = double.infinity;
    var traveled = 0.0;
    for (var i = 1; i < points.length; i++) {
      if (maxTraveled != null && cumulative[i - 1] > maxTraveled) break;
      final a = points[i - 1];
      final b = points[i];
      final ax = _longitudeDelta(a.longitude - point.longitude) * scale;
      final ay = (a.latitude - point.latitude) * _metersPerDegree;
      final dx = _longitudeDelta(b.longitude - a.longitude) * scale;
      final dy = (b.latitude - a.latitude) * _metersPerDegree;
      final lengthSquared = dx * dx + dy * dy;
      final segment = cumulative[i] - cumulative[i - 1];
      final end = maxTraveled == null || segment == 0
          ? 1.0
          : ((maxTraveled - cumulative[i - 1]) / segment).clamp(0.0, 1.0);
      final fraction = lengthSquared == 0
          ? 0.0
          : (-(ax * dx + ay * dy) / lengthSquared).clamp(0.0, end);
      final x = ax + fraction * dx;
      final y = ay + fraction * dy;
      final squared = x * x + y * y;
      if (squared < closest) {
        closest = squared;
        traveled = cumulative[i - 1] + fraction * segment;
      }
    }
    return (radial: math.sqrt(closest), traveled: traveled);
  }
}
