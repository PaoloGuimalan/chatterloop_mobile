import 'dart:async';
import 'dart:math' as math;

import 'package:chatterloop_app/core/requests/map_items_api.dart';
import 'package:chatterloop_app/core/requests/map_directions_api.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import 'map_feed_camera.dart';

typedef ProjectedMapItem = ({MapItem item, Offset point});
typedef ProjectedMapPlace = ({MapPlace place, Offset point, bool atEdge});
typedef ProjectedMapEvent = ({MapEventPin pin, Offset point, bool atEdge});

String _venuePoint(LatLng point) =>
    '${point.latitude.toStringAsFixed(6)},${point.longitude.toStringAsFixed(6)}';

bool _sameVenue(MapEventPin event, MapPlace place) =>
    (event.placeId != null && event.placeId == place.placeId) ||
    _venuePoint(event.point) == _venuePoint(place.point);

class MapFeedItemsController {
  MapFeedItemsController(this.api, this.handle, {this.activeOwnerId});

  final MapItemsApi api;
  final String? handle;
  String? activeOwnerId;
  bool includeEvents = false;
  final projected = ValueNotifier<List<ProjectedMapItem>>([]);
  final projectedPlaces = ValueNotifier<List<ProjectedMapPlace>>([]);
  final projectedEvents = ValueNotifier<List<ProjectedMapEvent>>([]);
  final source = ValueNotifier<MapItemSource?>(null);
  final unavailable = ValueNotifier(false);
  List<MapItem> _items = [];
  List<MapPlace> _places = [];
  List<MapEventPin> _events = [];
  MapEventPin? _linkedEvent;
  MapEventPin? _routeEvent;
  String? _focusedEvent;
  MapEventPin? get selectedEvent =>
      _events.where((pin) => pin.id == _focusedEvent).firstOrNull ??
      (_linkedEvent?.id == _focusedEvent ? _linkedEvent : null);

  void selectEvent(String? id, {MapEventPin? linked}) {
    _focusedEvent = id;
    _linkedEvent = linked;
    _markerRevision++;
  }

  MapEventPin? get routeEvent => _routeEvent;
  set routeEvent(MapEventPin? pin) {
    if (identical(pin, _routeEvent)) return;
    _routeEvent = pin;
    _markerRevision++;
  }

  bool hasEventAt(MapPlace place) =>
      _events.any((pin) => _sameVenue(pin, place));

  MapItem? _selected;
  MapPlace? _focusedDetails;
  String? _focusedId;
  CancelToken? _detailRequest;

  MapItem? ownBookmark(String? placeId, String ownerId) => placeId == null
      ? null
      : _items
          .where((item) =>
              item.place.placeId == placeId &&
              item.canEdit &&
              item.source.id == ownerId)
          .firstOrNull;

  MapItem? communityBookmark(String? placeId) {
    final community = source.value;
    if (placeId == null ||
        handle == null ||
        community == null ||
        community.realmType != 'community') {
      return null;
    }
    return _items
        .where((item) =>
            item.place.placeId == placeId && item.source.id == community.id)
        .firstOrNull;
  }

  MapPlace resolvePlace(MapPlace fallback) {
    final id = fallback.placeId;
    if (id == null) return fallback;
    final displayed =
        _places.where((place) => place.placeId == id).firstOrNull ??
            (_focusedDetails?.placeId == id ? _focusedDetails! : fallback);
    final personal = [
      if (selected case final item?) item,
      ..._items,
    ]
        .where((item) =>
            item.place.placeId == id &&
            item.canEdit &&
            item.source.realmType != 'community' &&
            item.source.id == activeOwnerId)
        .firstOrNull;
    return personal == null
        ? displayed
        : displayed.withOwnBookmark(
            personal.useCustomPlaceIcon ? personal.icon : null);
  }

  void focusPlace(String? id, VoidCallback onChanged, {bool refresh = false}) {
    if (_disposed || (!refresh && _focusedId == id)) return;
    _detailRequest?.cancel();
    _focusedId = id;
    _focusedDetails = null;
    _markerRevision++;
    if (id != null) unawaited(_loadDetails(id, onChanged));
  }

  Future<void> _loadDetails(String id, VoidCallback onChanged) async {
    final cancel = _detailRequest = CancelToken();
    try {
      final detail = await api.placeDetails(id, cancel, handle: handle);
      if (_disposed || cancel.isCancelled || _focusedId != id) return;
      _focusedDetails = detail;
      _markerRevision++;
      onChanged();
    } catch (_) {
      // The viewport result and focused destination remain available offline.
    }
  }

  MapItem? get selected => _selected;
  set selected(MapItem? item) {
    if (identical(_selected, item)) return;
    _selected = item;
    _markerRevision++;
  }

  Timer? _timer;
  CancelToken? _cancel;
  String? _boundsKey;
  int _request = 0;
  int _markerRevision = 0;
  bool _disposed = false;
  bool _projecting = false;
  VoidCallback? _nextProjection;

  void refresh(MapLibreMapController? map, VoidCallback onChanged,
      {bool invalidate = false, Size? viewSize, double scale = 1}) {
    if (invalidate) _invalidateViewport();
    _timer?.cancel();
    if (map == null || _disposed) return;
    _timer = Timer(const Duration(milliseconds: 320),
        () => unawaited(_fetch(map, onChanged, viewSize, scale)));
  }

  Future<void> _fetch(MapLibreMapController map, VoidCallback onChanged,
      Size? size, double scale) async {
    final request = ++_request;
    try {
      final camera = map.cameraPosition;
      if (camera == null) return;
      final zoom = camera.zoom;
      final bounds = await map.getVisibleRegion();
      if (_disposed || request != _request) return;
      final south = bounds.southwest;
      final north = bounds.northeast;
      final key = [
        south.latitude,
        south.longitude,
        north.latitude,
        north.longitude,
        camera.bearing,
        camera.tilt,
        zoom,
      ].map((value) => value.toStringAsFixed(5)).join(',');
      if (key == _boundsKey) return;
      _cancel?.cancel();
      _boundsKey = key;
      final cancel = _cancel = CancelToken();
      final fullWorld = north.longitude - south.longitude >= 360 ||
          north.longitude == south.longitude;
      final footprint = !fullWorld &&
              size != null &&
              (camera.tilt != 0 || camera.bearing != 0)
          ? await _groundFootprint(map, size, scale, bounds)
          : null;
      if (_disposed || cancel.isCancelled) return;
      final result = await api.viewport(bounds, zoom, handle, cancel,
          footprint: footprint, includeEvents: includeEvents);
      if (_disposed || cancel.isCancelled) return;
      source.value = result.source;
      unavailable.value = false;
      _replace(result.items, result.places, result.events, onChanged);
    } on DioException catch (error) {
      if (!_disposed && request == _request && !CancelToken.isCancel(error)) {
        _boundsKey = null;
        unavailable.value = error.response?.statusCode == 404;
        _replace([], [], [], onChanged);
      }
    } on PlatformException {
      // The native map may be loading a new style.
    } on MissingPluginException {
      // The map may have detached.
    }
  }

  Future<List<LatLng>?> _groundFootprint(MapLibreMapController map, Size size,
      double scale, LatLngBounds bounds) async {
    final width = size.width * scale;
    final height = size.height * scale;
    final List<LatLng> corners;
    try {
      corners = await Future.wait([
        map.toLatLng(const math.Point(0.0, 0.0)),
        map.toLatLng(math.Point(width, 0.0)),
        map.toLatLng(math.Point(width, height)),
        map.toLatLng(math.Point(0.0, height)),
      ]);
    } on PlatformException {
      return null;
    }
    final west = bounds.southwest.longitude;
    final east = bounds.northeast.longitude;
    final distinct =
        corners.map((point) => (point.longitude, point.latitude)).toSet();
    final inside = corners.every((point) {
      final longitude = point.longitude;
      return point.latitude >= bounds.southwest.latitude &&
          point.latitude <= bounds.northeast.latitude &&
          (west <= east
              ? longitude >= west && longitude <= east
              : longitude >= west || longitude <= east);
    });
    return distinct.length == 4 && inside ? corners : null;
  }

  void _replace(List<MapItem> items, List<MapPlace> places,
      List<MapEventPin> events, VoidCallback onChanged) {
    if (_items.isEmpty &&
        items.isEmpty &&
        _places.isEmpty &&
        places.isEmpty &&
        _events.isEmpty &&
        events.isEmpty) {
      return;
    }
    _items = items;
    _places = places;
    _events = events;
    _markerRevision++;
    onChanged();
  }

  void remove(String id) {
    _invalidateViewport();
    _items = _items.where((item) => item.id != id).toList(growable: false);
    if (_selected?.id == id) _selected = null;
    _markerRevision++;
    if (projected.value.any((marker) => marker.item.id == id)) {
      projected.value = projected.value
          .where((marker) => marker.item.id != id)
          .toList(growable: false);
    }
  }

  void applySavedItem(MapItem item) {
    _invalidateViewport();
    _items = [
      for (final previous in _items) previous.id == item.id ? item : previous,
    ];
    if (_selected?.id == item.id) _selected = item;
    _markerRevision++;
    if (projected.value.any((marker) => marker.item.id == item.id)) {
      projected.value = [
        for (final marker in projected.value)
          marker.item.id == item.id
              ? (item: item, point: marker.point)
              : marker,
      ];
    }
  }

  void _invalidateViewport() {
    _cancel?.cancel();
    _request++;
    _boundsKey = null;
  }

  void reset() {
    _timer?.cancel();
    _invalidateViewport();
    focusPlace(null, () {});
    _markerRevision++;
    _items = [];
    _places = [];
    _events = [];
    selectEvent(null);
    routeEvent = null;
    selected = null;
    projected.value = [];
    projectedPlaces.value = [];
    projectedEvents.value = [];
    source.value = null;
    unavailable.value = false;
  }

  void project(
      MapLibreMapController map, Size size, double scale, EdgeInsets insets,
      {MapPlace? focusedPlace, bool preferVenueMarker = false}) {
    if (_disposed) return;
    if (_projecting) {
      _nextProjection = () => project(map, size, scale, insets,
          focusedPlace: focusedPlace, preferVenueMarker: preferVenueMarker);
      return;
    }
    final items = {
      for (final item in _items) item.id: item,
      if (selected case final item?) item.id: item,
    }.values;
    final catalogFocus = selected?.sharedPlace ?? focusedPlace;
    final focusedId = catalogFocus?.placeId;
    final places = <String, MapPlace>{
      for (final place in _places)
        if (place.placeId != null) place.placeId!: place,
    };
    if (focusedId != null && catalogFocus != null) {
      places.putIfAbsent(
          focusedId,
          () => _focusedDetails?.placeId == focusedId
              ? _focusedDetails!
              : catalogFocus);
    }
    for (final item in items) {
      final place = places[item.place.placeId];
      if (place != null &&
          item.source.id == activeOwnerId &&
          item.canEdit &&
          item.source.realmType != 'community') {
        places[item.place.placeId!] =
            place.withOwnBookmark(item.useCustomPlaceIcon ? item.icon : null);
      }
    }
    final edgePlaces = {
      if (focusedId != null) focusedId,
      for (final item in items)
        if (item.alwaysShowsAtEdge && item.place.placeId != null)
          item.place.placeId!,
    };
    final events = {for (final pin in _events) pin.id: pin};
    if (_linkedEvent case final pin?) events.putIfAbsent(pin.id, () => pin);
    if (routeEvent case final pin?) {
      events.putIfAbsent(pin.id, () => pin);
    }
    final eventVenues =
        events.values.map((pin) => pin.placeId).nonNulls.toSet();
    final eventPoints =
        events.values.map((pin) => _venuePoint(pin.point)).toSet();
    final explicitVenue = preferVenueMarker ? focusedPlace : null;
    if (explicitVenue != null) {
      events.removeWhere((id, pin) =>
          id != _focusedEvent &&
          id != routeEvent?.id &&
          _sameVenue(pin, explicitVenue));
    }
    bool coveredByEvent(MapPlace place) =>
        eventVenues.contains(place.placeId) ||
        eventPoints.contains(_venuePoint(place.point));
    final visible = items
        .where((item) =>
            !places.containsKey(item.place.placeId) &&
            (!coveredByEvent(item.place) ||
                (explicitVenue != null && item.id == selected?.id)))
        .toList(growable: false);
    places.removeWhere((id, place) =>
        coveredByEvent(place) && !(explicitVenue != null && id == focusedId));
    if (visible.isEmpty && places.isEmpty && events.isEmpty) {
      if (projected.value.isNotEmpty) projected.value = [];
      if (projectedPlaces.value.isNotEmpty) projectedPlaces.value = [];
      if (projectedEvents.value.isNotEmpty) projectedEvents.value = [];
      return;
    }
    unawaited(_project(
        map,
        visible,
        places.values.toList(growable: false),
        events.values.toList(growable: false),
        edgePlaces,
        focusedPlace,
        size,
        scale,
        insets));
  }

  Future<void> _project(
      MapLibreMapController map,
      List<MapItem> items,
      List<MapPlace> places,
      List<MapEventPin> events,
      Set<String> edgePlaces,
      MapPlace? focusedPlace,
      Size size,
      double scale,
      EdgeInsets insets) async {
    _projecting = true;
    final revision = _markerRevision;
    final camera = map.cameraPosition;
    try {
      final points = await map.toScreenLocationBatch([
        for (final item in items) item.place.point,
        for (final place in places) place.point,
        for (final pin in events) pin.point,
      ]);
      if (_disposed ||
          revision != _markerRevision ||
          points.length != items.length + places.length + events.length) {
        return;
      }
      final visible = <ProjectedMapItem>[];
      for (var i = 0; i < items.length; i++) {
        final raw = Offset(points[i].x / scale, points[i].y / scale);
        final item = items[i];
        final point = camera == null
            ? raw
            : mapFeedAnchorOffset(raw, item.place.point, camera, size, insets);
        if (point != null &&
            point.isFinite &&
            ((Offset.zero & size).contains(point) ||
                item.id == selected?.id ||
                (focusedPlace?.placeId != null &&
                    item.place.placeId == focusedPlace?.placeId) ||
                item.alwaysShowsAtEdge)) {
          visible.add((item: item, point: point));
        }
      }
      projected.value = visible;
      final visiblePlaces = <ProjectedMapPlace>[];
      for (var index = 0; index < places.length; index++) {
        final place = places[index];
        final screen = points[items.length + index];
        final raw = Offset(screen.x / scale, screen.y / scale);
        final point = camera == null
            ? raw
            : mapFeedAnchorOffset(raw, place.point, camera, size, insets);
        final atEdge = edgePlaces.contains(place.placeId);
        if (point != null &&
            point.isFinite &&
            ((Offset.zero & size).contains(point) || atEdge)) {
          visiblePlaces.add((place: place, point: point, atEdge: atEdge));
        }
      }
      projectedPlaces.value = visiblePlaces;
      final visibleEvents = <ProjectedMapEvent>[];
      for (var index = 0; index < events.length; index++) {
        final pin = events[index];
        final screen = points[items.length + places.length + index];
        final raw = Offset(screen.x / scale, screen.y / scale);
        final point = camera == null
            ? raw
            : mapFeedAnchorOffset(raw, pin.point, camera, size, insets);
        final atEdge = pin.main ||
            pin.id == _focusedEvent ||
            pin.id == routeEvent?.id ||
            (focusedPlace != null && _sameVenue(pin, focusedPlace));
        if (point != null &&
            point.isFinite &&
            ((Offset.zero & size).contains(point) || atEdge)) {
          visibleEvents.add((pin: pin, point: point, atEdge: atEdge));
        }
      }
      projectedEvents.value = visibleEvents;
    } on PlatformException {
      // Wait for the next camera event if the map is changing style.
    } on MissingPluginException {
      // The native view may detach during projection.
    } finally {
      _projecting = false;
      final next = _nextProjection;
      _nextProjection = null;
      if (!_disposed) next?.call();
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _cancel?.cancel();
    _detailRequest?.cancel();
    projected.dispose();
    projectedPlaces.dispose();
    projectedEvents.dispose();
    source.dispose();
    unavailable.dispose();
  }
}
