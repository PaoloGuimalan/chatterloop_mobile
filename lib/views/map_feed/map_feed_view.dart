import 'dart:async';
import 'dart:math' as math;
import 'dart:math' show Point;

import 'package:chatterloop_app/core/design/theme_provider.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/location/device_location.dart';
import 'package:chatterloop_app/core/location/map_navigation_audio.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/core/requests/map_directions_api.dart';
import 'package:chatterloop_app/core/requests/event_api.dart';
import 'package:chatterloop_app/core/requests/map_items_api.dart';
import 'package:chatterloop_app/core/routes/map_feed_navigation.dart';
import 'package:chatterloop_app/core/utils/map_feed_prefs.dart';
import 'package:chatterloop_app/views/shell/map_feed_tab_bar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart' show Position;
import 'package:go_router/go_router.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import 'map_feed_camera.dart';
import 'map_feed_destination_overlay.dart';
import 'map_feed_directions_controller.dart';
import 'map_feed_edge_markers.dart';
import 'map_feed_event_pins.dart';
import 'map_feed_directions_view.dart';
import 'map_feed_location_overlays.dart';
import 'map_feed_items_controller.dart';
import 'map_feed_items_widgets.dart';
import 'map_feed_place_details.dart';
import 'map_feed_place_pins.dart';
import 'map_place_icon.dart';
import 'map_feed_mode_picker.dart';
import 'map_feed_pin_gesture.dart';
import 'map_feed_road_snap.dart';
import 'map_feed_style.dart';
import 'map_feed_theme.dart';
import 'map_navigation_cue.dart';

typedef _StyleVariant = ({int? themeId, Brightness brightness});
typedef _EventLink = ({String id, String? occurrence, int? request});

enum _FocusMode { freeRoam, follow, autoFocus }

class MapFeedView extends StatefulWidget {
  const MapFeedView({
    super.key,
    this.now = DateTime.now,
    this.directionsApi,
    this.itemsApi,
    this.scopeHandle,
    this.eventId,
    this.eventOccurrence,
    this.eventRequest,
  });

  final DateTime Function() now;
  final MapDirectionsApi? directionsApi;
  final MapItemsApi? itemsApi;
  final String? scopeHandle;
  final String? eventId;
  final String? eventOccurrence;
  final int? eventRequest;

  @override
  State<MapFeedView> createState() => _MapFeedViewState();
}

class _MapFeedViewState extends State<MapFeedView>
    with SingleTickerProviderStateMixin {
  Timer? _eventRefresh;
  bool _calendarAvailable = false;
  _EventLink? _loadedEventLink;
  _EventLink? _pendingEventLink;
  CameraPosition? _mapResumeCamera;
  bool _openingEventDetails = false;
  MapPlace? _eventRouteDestination;
  static const _defaultFocusMode = _FocusMode.autoFocus;
  static const _controlSize = 44.0;
  static const _controlSpacing = 8.0;
  static const _controlsMargin = 12.0;
  static const _cameraDuration = Duration(milliseconds: 450);
  static const _autoFocusDelay = Duration(seconds: 5);
  static final _lightMapTheme = buildCLTheme(Brightness.light);
  static final _darkMapTheme = buildCLTheme(Brightness.dark);
  static const _display = MethodChannel('chatterloop/map_display');
  static const _initialCamera = CameraPosition(
    target: LatLng(14.5995, 120.9842),
    zoom: 17,
  );

  final _styles = <_StyleVariant, String>{};
  final _dimensionTooltip = GlobalKey<TooltipState>();
  DeviceLocationController? _location;
  MapNavigationAudio? _navigationAudio;
  final _navigationCue = MapNavigationCue();
  final _locationOnScreen = ValueNotifier<Offset?>(null);
  final _destinationOnScreen = ValueNotifier<Offset?>(null);
  MapPlace? _destination;
  late final MapFeedItemsController _items;
  late final StreamSubscription<String> _itemAccountChanges;
  String _itemAccount = appStore.state.userAuth.user.entityId;
  late bool _itemsOpen;
  bool _savingPlace = false;
  bool _showDestinationDetails = false;
  late final AnimationController _locationMotion;
  LatLng? _markerStart;
  LatLng? _markerTarget;
  LatLng? _renderedMarker;
  CameraPosition? _followStart;
  CameraPosition? _followTarget;
  CameraPosition? _renderedFollowCamera;
  bool _renderingLocationFrame = false;
  bool _locationFramePending = false;
  bool _projectingAnchors = false;
  bool _projectAgain = false;
  MapFeedMode _mode = MapFeedMode.casual;
  _FocusMode _focusMode = _defaultFocusMode;
  bool _autoFocusPaused = false;
  bool _autoFocusReady = false;
  bool _mapGestureActive = false;
  Timer? _autoFocusTimer;
  final _mapPointers = <int, Offset>{};
  ({Offset point, Duration time})? _lastMapTap;
  bool _showProfile = true;
  bool _speedEnabled = false;
  Position? _roadMatchRetried;
  MapLibreMapController? _map;
  EdgeInsets? _cameraInsets = EdgeInsets.zero;
  Future<void>? _insetAnimation;
  EdgeInsets _followControlsInsets = EdgeInsets.zero;
  int _positionRequest = 0;
  int _edgeFocusRequest = 0;
  int _markerFlightRequest = 0;
  LatLng? _focusedMarker;
  LatLng? _markerFlightPoint;
  int _pinRequest = 0;
  bool _pinSecondPress = false;
  _StyleVariant? _requestedStyle;
  String? _style;
  Timer? _clockTimer;
  bool _dayNightCycle = false;
  bool _locationMarker3D = false;
  ThemeController? _themePreferences;
  String? _visibleBuildingsLayer;
  Future<void>? _buildingLayerUpdate;
  int _buildingsStyleRevision = 0;
  late final AppLifecycleListener _lifecycle;
  bool _mapVisible = false;
  bool _screenAwake = false;
  int _styleRequest = 0;
  bool _styleReady = false;
  bool _styleFailed = false;
  bool _is3D = false;
  bool get _showFloatingLocationPin => _is3D && _locationMarker3D;
  bool _changingDimension = false;
  bool _hasShown3DGestureHint = false;
  late final MapFeedDirectionsController _directions;
  MapFeedPanelLayout _directionsLayout =
      (height: 0, landscape: false, searching: false);
  ValueNotifier<MapFeedPanelLayout>? _shellPanelLayout;
  bool _lastPreviewing = false;
  bool _lastGuiding = false;
  bool _lastDestinationMarker = false;
  int _directionsVersion = 0;
  List<MapRoute>? _lastRoutes;
  bool _drawingDirections = false;
  bool _directionsPending = false;
  Size? _routeViewport;
  Animation<double>? _tabBarProgress;
  int _overviewVersion = 0;
  int _routeFitRequest = 0;
  bool _routeFitScheduled = false;
  bool _fitSelectedOnly = false;
  bool _fitAfterDimensionChange = false;
  Timer? _viewportFitTimer;
  GlobalKey _mapViewportKey = GlobalKey();
  String? _locationAccount;
  LatLng? _cachedLocation;
  bool _cachedCameraApplied = false;

  @override
  void initState() {
    super.initState();
    _items = MapFeedItemsController(
        widget.itemsApi ?? MapItemsApi(), widget.scopeHandle,
        activeOwnerId: _itemAccount);
    _itemsOpen = widget.scopeHandle != null;
    _itemAccountChanges = appStore.onChange
        .map((state) => state.userAuth.user.entityId)
        .distinct()
        .listen(_onItemAccountChanged);
    _directions = MapFeedDirectionsController(
        widget.directionsApi ?? MapDirectionsApi(),
        now: widget.now)
      ..addListener(_onDirectionsChanged);
    _locationMotion =
        AnimationController(vsync: this, duration: _cameraDuration)
          ..addListener(() {
            if (_locationMotion.value > 0) unawaited(_renderLocationFrame());
          });
    _lifecycle = AppLifecycleListener(onStateChange: (state) {
      _keepScreenOn(_mapVisible && state == AppLifecycleState.resumed);
      if (state != AppLifecycleState.resumed) {
        _cancelMarkerFlight();
        _stopNavigationAudio();
      }
      if (state == AppLifecycleState.resumed && _dayNightCycle) {
        _refreshClock();
      } else if (state == AppLifecycleState.paused) {
        _clockTimer?.cancel();
      }
    });
    _eventRefresh = Timer.periodic(const Duration(minutes: 1), (_) {
      if (_calendarAvailable &&
          _mapVisible &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _refreshItems(invalidate: true);
      }
    });
    unawaited(_refreshCalendarAccess());
  }

  Future<void> _refreshCalendarAccess() async {
    final account = _itemAccount;
    final available = await EventApi.available();
    if (!mounted || account != _itemAccount) return;
    _calendarAvailable = available;
    if (_items.includeEvents != available) {
      _items.includeEvents = available;
      _refreshItems(invalidate: true);
    }
  }

  @override
  void didUpdateWidget(covariant MapFeedView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.eventId != widget.eventId ||
        oldWidget.eventOccurrence != widget.eventOccurrence ||
        oldWidget.eventRequest != widget.eventRequest) {
      _loadedEventLink = null;
      _pendingEventLink = null;
      unawaited(_openLinkedMapEvent());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shellPanelLayout = MapFeedTabBar.panelLayoutOf(context);
    final progress = MapFeedTabBar.progressOf(context);
    if (progress != _tabBarProgress) {
      _tabBarProgress?.removeStatusListener(_onTabAnimation);
      _tabBarProgress = progress..addStatusListener(_onTabAnimation);
    }
    final size = MediaQuery.sizeOf(context);
    if (size != _routeViewport) {
      _cancelMarkerFlight();
      _routeViewport = size;
      if (_directions.previewing) {
        _scheduleRouteFit();
      }
      _refreshItems();
    }
    final wasVisible = _mapVisible;
    _mapVisible = TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
    _navigationAudio = MapNavigationAudioScope.maybeOf(context);
    if (!_mapVisible) {
      _cancelMarkerFlight();
      _stopNavigationAudio();
    }
    _keepScreenOn(_mapVisible &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed);
    _refreshClock();
    final controlsInsets =
        MediaQuery.orientationOf(context) == Orientation.landscape
            ? EdgeInsets.only(
                top: MediaQuery.paddingOf(context).top +
                    _controlsMargin +
                    _controlSize +
                    _controlSpacing)
            : EdgeInsets.zero;
    if (_followControlsInsets != controlsInsets) {
      _followControlsInsets = controlsInsets;
      if (_styleReady && _following) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_updatePosition());
        });
      }
    }
    final location = DeviceLocationScope.maybeOf(context);
    final account = location?.account;
    if (_locationAccount != account) {
      _items.reset();
      _locationAccount = account;
      _cachedLocation = null;
      _cachedCameraApplied = false;
      _directions.setAccount(account);
      if (account != null) unawaited(_restoreLastLocation(account));
    }
    if (_mapVisible && !wasVisible) {
      _refreshItems(invalidate: true);
      unawaited(_openLinkedMapEvent());
    }
    if (_location != location) {
      _location?.position.removeListener(_onPositionChanged);
      _location = location;
      _location?.position.addListener(_onPositionChanged);
      _onPositionChanged();
    }
  }

  void _keepScreenOn(bool value) {
    if (_screenAwake == value ||
        kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    _screenAwake = value;
    unawaited(_display
        .invokeMethod<void>('keepScreenOn', value)
        .onError<MissingPluginException>((error, stackTrace) {}));
  }

  bool get _reduceMotion => MediaQuery.disableAnimationsOf(context);

  Position? get _position => _location?.position.value;
  bool get _locationEnabled => _location?.enabled ?? false;
  bool get _driving => _mode == MapFeedMode.driving;
  bool get _showSpeed => _driving && _speedEnabled;
  bool get _following =>
      _locationEnabled &&
      (_pendingEventLink == null || _directions.guiding) &&
      _items.selectedEvent == null &&
      !_directions.previewing &&
      _markerFlightPoint == null &&
      switch (_focusMode) {
        _FocusMode.freeRoam => false,
        _FocusMode.follow => true,
        _FocusMode.autoFocus => !_autoFocusPaused,
      };
  bool get _lockGestures =>
      _focusMode == _FocusMode.follow &&
      _locationEnabled &&
      _items.selectedEvent == null &&
      !_directions.previewing;

  double? _locationSpeed(Position? position) =>
      position?.hasSpeed == true ? mapFeedSpeedKmh(position!.speed) : null;

  void _onPositionChanged() {
    if (!mounted) return;
    final position = _position;
    final foreground = _mapVisible &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    final wasArrived = _directions.arrived;
    _directions.updatePosition(position, foreground: foreground);
    if (foreground && position != null) {
      if (!wasArrived && _directions.arrived) {
        unawaited(_navigationAudio?.playGuidance(
          'You’ve arrived at your destination.',
        ));
      } else {
        _playNavigationCue(position);
      }
    }
    if (_focusMode == _FocusMode.autoFocus &&
        _autoFocusReady &&
        _markerFlightPoint == null &&
        _mapPointers.isEmpty &&
        _position != null) {
      setState(_resetAutoFocus);
    }
    if (_position == null) {
      _locationMotion.stop();
      _markerStart = null;
      _markerTarget = null;
      _renderedMarker = null;
      _followStart = null;
      _followTarget = null;
      _renderedFollowCamera = null;
      _locationOnScreen.value = null;
      unawaited(_renderLocationFrame());
    }
    unawaited(_updatePosition());
  }

  void _playNavigationCue(Position position) {
    final audio = _navigationAudio;
    final distance = _directions.metersToNextStep;
    if (audio == null ||
        !audio.loaded ||
        !audio.supported ||
        audio.mode == MapNavigationAudioMode.off ||
        !_directions.guiding ||
        _directions.rerouting ||
        _directions.snappedPosition == null ||
        distance == null) {
      return;
    }
    final prompt = _navigationCue.take(
      stepIndex: _directions.stepIndex + 1,
      meters: distance,
      speedMetersPerSecond: position.hasSpeed ? position.speed : 0,
      transport: _directions.transport,
    );
    if (prompt != null) unawaited(audio.playGuidance(prompt));
  }

  void _stopNavigationAudio() {
    final audio = _navigationAudio;
    if (audio != null) unawaited(audio.stopGuidance());
  }

  void _onDirectionsChanged() {
    if (!mounted) return;
    if (_directions.resumeAvailable) {
      final mode = switch (_directions.transport) {
        MapTransport.car ||
        MapTransport.motorcycle ||
        MapTransport.scooter =>
          MapFeedMode.driving,
        _ => MapFeedMode.casual,
      };
      if (_mode != mode) setState(() => _mode = mode);
    }
    final previewing = _directions.previewing;
    final guiding = _directions.guiding;
    final routeChanged =
        _navigationCue.setRoute(guiding ? _directions.route : null);
    if (routeChanged || _directions.rerouting || !_directions.hasPosition) {
      _stopNavigationAudio();
    }
    final guidingChanged = guiding != _lastGuiding;
    final destinationChanged = _destination != _directions.destination;
    final showDestinationMarker = _directions.showsDestinationMarker;
    final markerVisibilityChanged =
        _lastDestinationMarker != showDestinationMarker;
    _lastDestinationMarker = showDestinationMarker;
    final showDestinationDetails =
        _directions.destination != null && !_directions.directionsRequested;
    final destinationDetailsChanged =
        _showDestinationDetails != showDestinationDetails;
    _showDestinationDetails = showDestinationDetails;
    if (destinationChanged) {
      final previous = _destination;
      _destination = _directions.destination;
      if (_markerFlightPoint != _destination?.point) _cancelMarkerFlight();
      if (_destination == null && _items.selectedEvent == null) {
        _focusedMarker = null;
      }
      if (_destination != null && _directions.preferVenueMarker) {
        _items.selectEvent(null);
      }
      if (!identical(_destination, _eventRouteDestination)) {
        _items.routeEvent = null;
        _eventRouteDestination = null;
      }
      if (_items.selected?.id != _destination?.itemId) _items.selected = null;
      final sameSavedPlace =
          previous?.itemId != null && previous?.itemId == _destination?.itemId;
      if (!sameSavedPlace) {
        _savingPlace = false;
        if (_destination != null) _itemsOpen = false;
        _destinationOnScreen.value = null;
      }
      _watchPlace();
      _projectItems();
      if (_destination != null) _projectPosition();
      if (guiding &&
          previous?.placeId == null &&
          _destination?.placeId != null) {
        _refreshItems(invalidate: true);
      }
    }
    if (previewing && !_lastPreviewing) {
      _resetAutoFocus();
      _followStart = null;
      _followTarget = null;
      _renderedFollowCamera = null;
    }
    if (markerVisibilityChanged && !destinationChanged) {
      if (!showDestinationMarker) _items.selected = null;
      _projectItems();
    }
    if (previewing != _lastPreviewing || guidingChanged) {
      _lastPreviewing = previewing;
      _lastGuiding = guiding;
      setState(() {});
      unawaited(_updatePosition());
    } else if (destinationChanged ||
        destinationDetailsChanged ||
        markerVisibilityChanged) {
      setState(() {});
    }
    if (guidingChanged && _styleReady && _is3D) {
      unawaited(_syncBuildingVisibility());
    }
    if (_directions.geometryVersion != _directionsVersion) {
      _directionsVersion = _directions.geometryVersion;
      unawaited(_drawDirections());
    }
    if (_lastRoutes != _directions.routes) {
      _lastRoutes = _directions.routes;
      _fitSelectedOnly = false;
      if (previewing) _scheduleRouteFit();
    }
    if (_overviewVersion != _directions.overviewVersion) {
      _overviewVersion = _directions.overviewVersion;
      _fitSelectedOnly = true;
      _scheduleRouteFit();
    }
  }

  void _onDirectionsLayout(MapFeedPanelLayout layout) {
    if (!mounted || layout == _directionsLayout) return;
    setState(() => _directionsLayout = layout);
    _shellPanelLayout?.value = layout;
    if (!layout.searching && !_savingPlace && _directions.previewing) {
      _scheduleRouteFit();
    }
  }

  void _refreshItems({bool invalidate = false}) {
    if (!_mapVisible ||
        !_styleReady ||
        _markerFlightPoint != null ||
        (appStore.state.userAuth.auth != true && widget.itemsApi == null)) {
      return;
    }
    _items.refresh(_map, () {
      _projectItems();
      if (mounted && (_items.selectedEvent != null || _destination != null)) {
        setState(() {});
      }
    },
        invalidate: invalidate,
        viewSize: _routeViewport,
        scale: _mapScreenScale);
  }

  void _onItemAccountChanged(String entityId) {
    if (!mounted || entityId == _itemAccount) return;
    _cancelMarkerFlight();
    _focusedMarker = null;
    _itemAccount = entityId;
    _loadedEventLink = null;
    _pendingEventLink = null;
    _calendarAvailable = false;
    _items.includeEvents = false;
    _items.activeOwnerId = entityId;
    final itemSelected = _items.selected != null;
    _items.reset();
    setState(() {
      _itemsOpen = false;
      _savingPlace = false;
    });
    if (itemSelected) _directions.clearDestination();
    _watchPlace();
    _refreshItems(invalidate: true);
    unawaited(_refreshCalendarAccess());
  }

  void _watchPlace({bool refresh = false}) {
    _items.focusPlace(_destination?.placeId, () {
      if (!mounted) return;
      _projectItems();
      setState(() {});
    }, refresh: refresh);
  }

  void _projectItems() {
    final map = _map;
    final size = _routeViewport;
    if (map == null || size == null || !_styleReady) return;
    _items.project(map, size, _mapScreenScale, _cameraInsets ?? EdgeInsets.zero,
        focusedPlace: _directions.showsDestinationMarker ? _destination : null,
        preferVenueMarker: _directions.preferVenueMarker);
  }

  void _closeItems() {
    setState(() {
      if (_savingPlace) {
        _savingPlace = false;
      } else {
        _itemsOpen = false;
      }
    });
  }

  void _selectItem(MapItem item, {bool fromSavedList = false}) {
    if (_directions.guiding) return;
    if (_items.selected?.id == item.id && _directions.previewing) {
      _scheduleRouteFit();
      return;
    }
    setState(() {
      _items.selectEvent(null);
      _items.selected = item;
      _itemsOpen = false;
      _savingPlace = false;
    });
    _directions.selectPlace(item.destination, preferVenueMarker: fromSavedList);
  }

  Future<void> _openLinkedMapEvent() async {
    final id = widget.eventId;
    if (!_styleReady || !_mapVisible || id == null || id.isEmpty) return;
    final link = (
      id: id,
      occurrence: widget.eventOccurrence,
      request: widget.eventRequest
    );
    if (_loadedEventLink == link || _pendingEventLink == link) return;
    final account = _itemAccount;
    _pendingEventLink = link;
    try {
      final api = await EventApi.open();
      final event = await api.detail(id, occurrenceKey: link.occurrence);
      if (!mounted ||
          !_mapVisible ||
          !_styleReady ||
          _itemAccount != account ||
          _pendingEventLink != link) {
        return;
      }
      _loadedEventLink = link;
      _pendingEventLink = null;
      _focusEventVenue(event);
    } catch (_) {
      // Map Feed remains usable when a linked event is no longer visible.
    } finally {
      if (_itemAccount == account && _pendingEventLink == link) {
        _pendingEventLink = null;
      }
    }
  }

  void _focusEventVenue(CalendarEvent event) {
    final venue = event.venue;
    final lat = venue?.latitude;
    final lng = venue?.longitude;
    if (event.isRestricted || venue == null || lat == null || lng == null) {
      return;
    }
    final point = LatLng(lat, lng);
    if (event.isOver) {
      if (_directions.guiding) return;
      _items.selectEvent(null);
      _directions.selectPlace(
          MapPlace(
            venue.label.isEmpty ? 'Dropped pin' : venue.label,
            venue.address,
            point,
            placeId: venue.placeId,
            isDroppedPin: venue.placeId == null,
            type: venue.type,
            isVerified: venue.isVerified,
          ),
          preferVenueMarker: true);
      return;
    }
    _openMapEvent(MapEventPin(
      id: venue.placeId ??
          'pin:${lat.toStringAsFixed(6)},${lng.toStringAsFixed(6)}',
      point: point,
      placeId: venue.placeId,
      host: event.host,
      events: [event],
      main: true,
      live: event.status == 'live',
    ));
  }

  void _closeEventPanel() {
    if (_destination == null) {
      _cancelMarkerFlight();
      _focusedMarker = null;
    }
    setState(() => _items.selectEvent(null));
    _projectItems();
  }

  void _openMapEvent(MapEventPin pin) {
    final inspect = !_directions.guiding && !_directions.directionsRequested;
    if (inspect) {
      final previous = _focusedMarker;
      _directions.clearDestination();
      _focusedMarker = previous;
    }
    setState(() {
      _items.selectEvent(pin.id, linked: pin);
      _itemsOpen = false;
      _savingPlace = false;
    });
    _projectItems();
    if (inspect) {
      _focusEventPoint(pin.point);
    }
  }

  void _focusEventPoint(LatLng point) => _inspectMapPoint(
      point,
      MediaQuery.paddingOf(context) +
          const EdgeInsets.fromLTRB(20, 56, 52, 115),
      minZoom: 16);

  Future<void> _openEventDetails(CalendarEvent event) async {
    if (_openingEventDetails) return;
    _openingEventDetails = true;
    final camera = _map?.cameraPosition;
    CalendarEvent? requestedEvent;
    try {
      requestedEvent = await context.push<CalendarEvent>(event.location,
          extra: eventDetailsFromMap);
    } finally {
      _openingEventDetails = false;
      if (mounted && requestedEvent != null) {
        _focusEventVenue(requestedEvent);
      } else if (mounted &&
          !kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS)) {
        // Recreate the native surface when the event route uncovers the map.
        // Selection, navigation and the last camera belong to this screen.
        setState(() {
          _mapResumeCamera = camera ?? _map?.cameraPosition;
          _mapViewportKey = GlobalKey();
          _map = null;
          _styleReady = false;
          _styleFailed = false;
          _visibleBuildingsLayer = null;
          _buildingsStyleRevision++;
        });
      }
    }
  }

  void _openEventDirections(MapEventPin pin) {
    setState(() => _items.selectEvent(null));
    if (_items.routeEvent?.id == pin.id && _directions.directionsRequested) {
      _scheduleRouteFit();
      return;
    }
    final event = pin.events.first;
    final venue = event.venue;
    final place = MapPlace(
      pin.events.length == 1 || venue == null || venue.label.isEmpty
          ? event.title
          : venue.label,
      venue?.address ?? '',
      pin.point,
      placeId: pin.placeId,
    );
    _eventRouteDestination = place;
    _items.routeEvent = pin;
    _directions.selectPlace(place);
    _directions.requestDirections();
  }

  Future<void> _openEventPlace(String placeId) async {
    try {
      final place = await _items.api
          .placeDetails(placeId, CancelToken(), handle: widget.scopeHandle);
      if (!mounted ||
          _directions.guiding ||
          _items.selectedEvent?.placeId != placeId) {
        return;
      }
      setState(() => _items.selectEvent(null));
      _directions.selectPlace(place);
    } catch (_) {
      // Leave the event panel open if the Place is temporarily unavailable.
    }
  }

  void _applySavedItem(MapItem item, MapPlace editedPlace) {
    final editorIsCurrent =
        _savingPlace && identical(_destination, editedPlace);
    _items.applySavedItem(item);
    if (_destination?.itemId == item.id) {
      if (editorIsCurrent) setState(() => _savingPlace = false);
      _directions.updateSavedDestination(item.destination);
    } else if (editorIsCurrent) {
      _selectItem(item);
    }
    _watchPlace(refresh: true);
    _refreshItems();
  }

  void _removeSavedItem(MapItem item) {
    _items.remove(item.id);
    if (!_directions.guiding && _destination?.itemId == item.id) {
      _directions.clearDestination();
      setState(() {
        _itemsOpen = true;
        _savingPlace = false;
      });
    }
    _watchPlace(refresh: true);
    _refreshItems();
  }

  void _openItemSource(MapItemSource source) {
    if (source.handle.isEmpty || source.handle == widget.scopeHandle) return;
    context.push('/${Uri.encodeComponent(source.handle)}/map');
  }

  void _addItemAtMapCenter() {
    final point = _map?.cameraPosition?.target;
    if (point == null || _directions.guiding) return;
    _directions.selectPlace(MapPlace.droppedPin(point));
    setState(() => _savingPlace = true);
  }

  void _setMapMode(MapFeedMode mode) {
    if (mode == _mode) return;
    setState(() => _mode = mode);
    _directions.setDriving(_driving);
    _roadMatchRetried = null;
    unawaited(_updatePosition());
  }

  void _startGuidance() {
    _cancelMarkerFlight();
    if (!_directions.canStart) return;
    _resetAutoFocus();
    _focusMode = _defaultFocusMode;
    _directions.startGuidance();
  }

  Future<void> _dropMapPin(Offset offset) async {
    final map = _map;
    if (map == null ||
        !_styleReady ||
        !_mapVisible ||
        _changingDimension ||
        _directions.searching) {
      return;
    }
    final request = ++_pinRequest;
    final style = _style;
    final previousDestination = _directions.destination;
    bool isCurrent() =>
        mounted &&
        map == _map &&
        style == _style &&
        request == _pinRequest &&
        previousDestination == _directions.destination &&
        !_directions.searching;

    try {
      final ratio = _mapScreenScale;
      final point =
          await map.toLatLng(Point(offset.dx * ratio, offset.dy * ratio));
      if (!mounted || !isCurrent() || !_mapVisible || !_styleReady) return;
      if (!point.latitude.isFinite || !point.longitude.isFinite) return;
      if (_directions.guiding || _directions.resumeAvailable) {
        final replace = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Replace destination?'),
            content:
                const Text('Dropping this pin will end your current trip.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Keep trip'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Drop pin'),
              ),
            ],
          ),
        );
        if (replace != true || !isCurrent()) return;
      }
      _directions.selectPlace(MapPlace.droppedPin(point));
    } on PlatformException {
      // The map can switch styles while resolving the screen coordinate.
    } on MissingPluginException {
      // The platform view is no longer attached.
    }
  }

  Future<void> _drawDirections() async {
    if (_drawingDirections) {
      _directionsPending = true;
      return;
    }
    _drawingDirections = true;
    try {
      do {
        _directionsPending = false;
        final map = _map;
        if (map == null || !_styleReady) return;
        try {
          await map.setGeoJsonSource(
            mapFeedRouteSource,
            mapFeedRouteData(_directions.routes, _directions.selected,
                guiding: _directions.guiding || _directions.arrived,
                transport: _directions.transport,
                progress: _directions.pathProgress),
          );
        } on PlatformException {
          // A new native style can replace the source during this frame.
        } on MissingPluginException {
          // The view can detach while a source update is pending.
        }
      } while (mounted && _directionsPending);
    } finally {
      _drawingDirections = false;
    }
  }

  Future<void> _selectMapRoute(Point<num> point) async {
    final map = _map;
    if (map == null ||
        !_styleReady ||
        _pinSecondPress ||
        !_directions.previewing ||
        _directions.searching ||
        _directions.routes.isEmpty) {
      return;
    }
    final version = _directions.geometryVersion;
    try {
      final features = await map.queryRenderedFeatures(
          Point(point.x.toDouble(), point.y.toDouble()),
          const [
            mapFeedRouteSelectedLayer,
            mapFeedRouteAlternativesLayer,
            mapFeedDottedRouteSelectedLayer,
            mapFeedDottedRouteAlternativesLayer,
          ],
          null);
      if (!mounted ||
          _map != map ||
          _pinSecondPress ||
          !_directions.previewing ||
          _directions.geometryVersion != version) {
        return;
      }
      for (final feature in features.whereType<Map<dynamic, dynamic>>()) {
        final properties = feature['properties'];
        final index = properties is Map ? properties['route'] : null;
        if (index is num && index.isFinite) {
          _directions.selectRoute(index.toInt());
          return;
        }
      }
    } on PlatformException {
      // The map can switch styles during the hit test.
    } on MissingPluginException {
      // The platform view is no longer attached.
    }
  }

  void _scheduleRouteFit() {
    _routeFitRequest++;
    if (_routeFitScheduled) return;
    _routeFitScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _routeFitScheduled = false;
      if (mounted) unawaited(_fitRoutes(_routeFitRequest));
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _onTabAnimation(AnimationStatus status) {
    if (_directions.previewing &&
        (status == AnimationStatus.completed ||
            status == AnimationStatus.dismissed)) {
      _scheduleRouteFit();
    }
  }

  Future<void> _fitRoutes(int request) async {
    final map = _map;
    final style = _style;
    bool isCurrent() =>
        mounted &&
        _map == map &&
        _style == style &&
        _styleReady &&
        _directions.previewing &&
        !_directions.searching &&
        request == _routeFitRequest;
    if (map == null || !isCurrent()) return;
    final marker = _directions.directionsRequested
        ? null
        : _directions.destination?.point;
    if (marker != null && _markerFlightPoint == marker) return;
    if (marker == null) _cancelMarkerFlight();
    if (_changingDimension) {
      _fitAfterDimensionChange = true;
      return;
    }
    try {
      await _setCameraInsets(map, EdgeInsets.zero, animated: false);
      if (!mounted || !isCurrent()) return;
      final viewport = _mapViewportKey.currentContext?.size;
      if (viewport == null) return;
      final safe = MediaQuery.viewPaddingOf(context);
      final landscape =
          MediaQuery.orientationOf(context) == Orientation.landscape;
      final progress = _tabBarProgress?.value ?? 1.0;
      final tabs = (MapFeedTabBar.barHeight + safe.bottom) * progress;
      final leading = landscape
          ? MapFeedDirectionsView.landscapeWidth(
                  viewport.width - safe.horizontal - 24) +
              32
          : 24.0;
      final place = _directions.destination;
      final points = _directions.routes.isEmpty
          ? (place == null ? const <LatLng>[] : [place.point])
          : _fitSelectedOnly
              ? _directions.route!.points
              : _directions.routes.expand((route) => route.points);
      final camera = mapFeedRouteOverview(
        points,
        viewport,
        EdgeInsets.fromLTRB(
          safe.left + leading,
          safe.top + (_controlSize + 37),
          safe.right + (landscape ? 24 : 66),
          landscape
              ? tabs + safe.bottom * (1 - progress) + 24
              : tabs + _directionsLayout.height + 32,
        ),
        maxZoom: _directions.routes.isEmpty ? 16 : 18,
        tilt: _is3D ? mapFeedDefault3DTilt : 0,
      );
      if (camera != null) {
        if (marker == null) {
          await _moveCamera(map, CameraUpdate.newCameraPosition(camera));
        } else {
          await _moveFocusedMarker(map, marker, camera, viewport);
        }
        if (isCurrent()) _projectPosition();
      }
    } on PlatformException {
      // A style change can interrupt a native camera update.
    } on MissingPluginException {
      // The native view has detached.
    }
  }

  Future<void> _restoreLastLocation(String account) async {
    try {
      final cached = await MapFeedPrefs.readLastLocation(account);
      if (!mounted || _locationAccount != account || cached == null) return;
      _cachedLocation = LatLng(cached[0], cached[1]);
      await _showCachedLocation();
    } on Exception {
      // The default map center works if the cache is unavailable.
    }
  }

  Future<void> _showCachedLocation() async {
    final point = _cachedLocation;
    final map = _map;
    if (_cachedCameraApplied ||
        _pendingEventLink != null ||
        !_styleReady ||
        map == null ||
        point == null ||
        _position != null ||
        _items.selectedEvent != null ||
        _directions.destination != null) {
      return;
    }
    _cachedCameraApplied = true;
    try {
      await map
          .moveCamera(CameraUpdate.newLatLngZoom(point, _initialCamera.zoom));
    } on PlatformException {
      _cachedCameraApplied = false;
    }
  }

  void _resetAutoFocus() {
    _autoFocusTimer?.cancel();
    _autoFocusPaused = false;
    _autoFocusReady = false;
    _mapGestureActive = false;
    _lastMapTap = null;
    _mapPointers.clear();
  }

  void _cycleFocus() {
    _cancelMarkerFlight();
    setState(() {
      _resetAutoFocus();
      _focusMode =
          _FocusMode.values[(_focusMode.index + 1) % _FocusMode.values.length];
    });
    unawaited(_updatePosition());
    if (!_lockGestures) _show3DGestureHint();
  }

  void _pauseAutoFocus() {
    if (_focusMode != _FocusMode.autoFocus ||
        !_locationEnabled ||
        _directions.previewing) {
      return;
    }
    if (!_autoFocusPaused) {
      setState(() => _autoFocusPaused = true);
      _renderedFollowCamera = null;
      unawaited(_renderLocationFrame());
    }
    _scheduleAutoFocus();
  }

  void _scheduleAutoFocus() {
    _autoFocusTimer?.cancel();
    _autoFocusReady = false;
    if (_mapPointers.isEmpty) {
      _autoFocusTimer = Timer(_autoFocusDelay, () => _autoFocusReady = true);
    }
  }

  void _mapPointerDown(PointerDownEvent event) {
    if (_focusMode != _FocusMode.autoFocus && _markerFlightPoint == null) {
      return;
    }
    _mapPointers[event.pointer] = event.position;
    final previousTap = _lastMapTap;
    _lastMapTap = null;
    if (previousTap != null &&
        event.timeStamp - previousTap.time <= kDoubleTapTimeout &&
        (event.position - previousTap.point).distance <= kDoubleTapSlop) {
      _mapGestureActive = true;
      _cancelMarkerFlight();
      _pauseAutoFocus();
    }
  }

  void _mapPointerMove(PointerMoveEvent event) {
    final start = _mapPointers[event.pointer];
    if (start == null || (event.position - start).distance < 4) return;
    _mapGestureActive = true;
    _cancelMarkerFlight();
    _pauseAutoFocus();
  }

  void _mapPointerEnd(PointerEvent event) {
    final start = _mapPointers.remove(event.pointer);
    if (start == null || _mapPointers.isNotEmpty) return;
    if (!_mapGestureActive && event is PointerUpEvent) {
      _lastMapTap = (point: event.position, time: event.timeStamp);
    }
    if (_autoFocusPaused && _mapGestureActive) _scheduleAutoFocus();
    _mapGestureActive = false;
  }

  double _angleDelta(double from, double to) => (to - from + 540) % 360 - 180;

  LatLng _interpolatePoint(LatLng from, LatLng to, double progress) {
    // Cross the date line along the short path.
    return LatLng(
      from.latitude + (to.latitude - from.latitude) * progress,
      from.longitude + _angleDelta(from.longitude, to.longitude) * progress,
    );
  }

  void _animateLocation(
      MapLibreMapController map, Position position, LatLng target) {
    final heading = position.heading;
    final bearing = position.hasHeading && heading.isFinite && heading >= 0
        ? heading % 360
        : _renderedFollowCamera?.bearing ?? map.cameraPosition?.bearing ?? 0;
    final follow = _following
        ? CameraPosition(
            target: target,
            zoom: mapFeedFollowZoom(_locationSpeed(position)),
            bearing: bearing,
            tilt: _is3D ? mapFeedDefault3DTilt : 0,
          )
        : null;
    if (_markerTarget != target || _followTarget != follow) {
      _locationMotion.stop();
      _markerTarget = target;
      _followTarget = follow;
      _markerStart = null;
      _followStart = null;
      if (_mapVisible &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          !_reduceMotion) {
        _markerStart = _renderedMarker;
        if (follow != null) {
          _followStart = _renderedFollowCamera ?? map.cameraPosition;
        }
        if ((_markerStart != null && _markerStart != target) ||
            (_followStart != null && _followStart != follow)) {
          _locationMotion.forward(from: 0);
        } else {
          _markerStart = null;
          _followStart = null;
        }
      }
    }
    if (follow == null) _renderedFollowCamera = null;
    unawaited(_renderLocationFrame());
  }

  CameraPosition? _followCameraFrame(LatLng? marker, double progress) {
    final end = _followTarget;
    if (!_following || marker == null || end == null) return null;
    final start = _followStart;
    if (start == null || progress == 1) return end;
    // When acquiring Follow, the camera may need to catch up to an already
    // visible pin. Once acquired, both use exactly the same point each frame.
    final target = start.target == _markerStart
        ? marker
        : _interpolatePoint(start.target, end.target, progress);
    return CameraPosition(
      target: target,
      zoom: start.zoom + (end.zoom - start.zoom) * progress,
      bearing:
          (start.bearing + _angleDelta(start.bearing, end.bearing) * progress) %
              360,
      tilt: _is3D ? start.tilt + (end.tilt - start.tilt) * progress : 0,
    );
  }

  Future<void> _renderLocationFrame() async {
    if (_renderingLocationFrame) {
      _locationFramePending = true;
      return;
    }
    _renderingLocationFrame = true;
    try {
      do {
        _locationFramePending = false;
        final map = _map;
        final style = _style;
        if (map == null || !_styleReady) return;
        if (_markerTarget != null &&
            _following &&
            (_changingDimension || _insetAnimation != null)) {
          return;
        }
        final progress = _locationMotion.isCompleted
            ? 1.0
            : Curves.easeInOut.transform(_locationMotion.value);
        final start = _markerStart;
        final target = _markerTarget;
        final marker = start != null && target != null && progress < 1
            ? _interpolatePoint(start, target, progress)
            : target;
        final camera = _followCameraFrame(marker, progress);
        try {
          await Future.wait<void>([
            map.setGeoJsonSource(
              mapFeedLocationSource,
              mapFeedLocationData(
                latitude: marker?.latitude,
                longitude: marker?.longitude,
                following: _following,
              ),
            ),
            if (camera != null)
              map.moveCamera(CameraUpdate.newCameraPosition(camera)),
          ]);
        } on PlatformException {
          // The native map can replace its style while a frame is pending.
          continue;
        } on MissingPluginException {
          // The native view may have already detached during navigation.
          continue;
        }
        if (mounted && _map == map && _styleReady && _style == style) {
          _renderedMarker = _markerTarget == null ? null : marker;
          if (!_changingDimension) {
            _renderedFollowCamera =
                _following && _markerTarget != null ? camera : null;
          }
          _projectPosition();
        }
      } while (mounted && _locationFramePending);
    } finally {
      _renderingLocationFrame = false;
    }
  }

  Future<void> _updatePosition() async {
    final map = _map;
    if (map == null || !_styleReady) return;
    final request = ++_positionRequest;
    final position = _position;
    final style = _style;
    if (_changingDimension) return;
    try {
      final insets = _directions.previewing
          ? EdgeInsets.zero
          : position != null && _following
              ? mapFeedFollowInsets(
                      showProfile: _showProfile,
                      showSpeed: _showSpeed,
                      floatingPin: _showFloatingLocationPin) +
                  _followControlsInsets
              : _autoFocusPaused && position != null
                  ? _cameraInsets ?? EdgeInsets.zero
                  : EdgeInsets.zero;
      await _setCameraInsets(map, insets,
          animated: !_directions.previewing && !_reduceMotion);
      bool isCurrent() =>
          mounted &&
          _map == map &&
          _styleReady &&
          _style == style &&
          request == _positionRequest &&
          !_changingDimension &&
          _position == position;
      if (!isCurrent()) return;
      if (position != null) {
        final raw = LatLng(position.latitude, position.longitude);
        final snapped = _directions.guiding
            ? _directions.snappedPosition
            : _driving && _mapVisible
                ? await findMapFeedRoad(
                    map,
                    position,
                    screenScale: _mapScreenScale,
                  )
                : null;
        if (isCurrent()) _animateLocation(map, position, snapped ?? raw);
      } else {
        _projectPosition();
      }
    } on PlatformException {
      // The platform view can be closing or replacing its current style.
    }
  }

  Future<void> _setCameraInsets(MapLibreMapController map, EdgeInsets insets,
      {required bool animated}) async {
    if (insets == _cameraInsets) {
      await _insetAnimation;
      return;
    }
    _cameraInsets = insets;
    final update = map.updateContentInsets(insets, animated);
    _insetAnimation = update;
    try {
      await update;
    } on PlatformException {
      if (_insetAnimation == update) _cameraInsets = null;
      rethrow;
    } finally {
      if (_insetAnimation == update) _insetAnimation = null;
    }
  }

  double get _mapScreenScale => defaultTargetPlatform == TargetPlatform.android
      ? MediaQuery.devicePixelRatioOf(context)
      : 1;

  void _retryRoadMatch() {
    final position = _position;
    if (!_driving ||
        !_mapVisible ||
        position == null ||
        _roadMatchRetried == position ||
        _markerTarget != LatLng(position.latitude, position.longitude)) {
      return;
    }
    _roadMatchRetried = position;
    unawaited(_updatePosition());
  }

  Future<void> _moveCamera(MapLibreMapController map, CameraUpdate update,
      {bool finishIfInterrupted = false}) async {
    if (_reduceMotion) {
      await map.moveCamera(update);
    } else {
      final completed =
          await map.animateCamera(update, duration: _cameraDuration);
      if (finishIfInterrupted && completed == false && mounted) {
        await map.moveCamera(update);
      }
    }
  }

  void _focusEdgeDestination(EdgeInsets insets, {double minZoom = 0}) {
    final destination = _destination;
    if (destination == null) return;
    _inspectMapPoint(destination.point, insets, minZoom: minZoom);
  }

  void _inspectMapPoint(LatLng point, EdgeInsets insets, {double minZoom = 0}) {
    if (_following) {
      if (_focusMode == _FocusMode.autoFocus) {
        _pauseAutoFocus();
      } else {
        setState(() => _focusMode = _FocusMode.freeRoam);
        _renderedFollowCamera = null;
        unawaited(_renderLocationFrame());
      }
    }
    unawaited(
        _focusEdgePoint(point, insets, minZoom: minZoom, markerFocus: true));
  }

  void _focusEdgeLocation(EdgeInsets insets) {
    final point = _renderedMarker;
    if (point == null || !_locationEnabled) return;
    _cancelMarkerFlight();
    _focusedMarker = null;
    if (!_directions.previewing && _focusMode != _FocusMode.freeRoam) {
      setState(_resetAutoFocus);
      _followTarget = null;
      unawaited(_updatePosition());
      return;
    }
    unawaited(_focusEdgePoint(point, insets));
  }

  Future<void> _focusEdgePoint(LatLng point, EdgeInsets insets,
      {double minZoom = 0, bool markerFocus = false}) async {
    final map = _map;
    final viewport = _mapViewportKey.currentContext?.size;
    if (map == null || viewport == null || !_styleReady || _changingDimension) {
      return;
    }
    final camera = mapFeedRouteOverview(
      [point],
      viewport,
      insets,
      maxZoom:
          math.max(minZoom, map.cameraPosition?.zoom ?? _initialCamera.zoom),
      tilt: _is3D ? mapFeedDefault3DTilt : 0,
    );
    if (camera == null) return;
    final request = ++_edgeFocusRequest;
    final style = _style;
    bool isCurrent() =>
        mounted &&
        _map == map &&
        _style == style &&
        _styleReady &&
        request == _edgeFocusRequest;
    try {
      await _setCameraInsets(map, EdgeInsets.zero, animated: false);
      if (!isCurrent()) return;
      if (markerFocus) {
        await _moveFocusedMarker(map, point, camera, viewport);
      } else {
        await _moveCamera(map, CameraUpdate.newCameraPosition(camera));
      }
      if (isCurrent()) _projectPosition();
    } on PlatformException {
      // The native map can detach during a camera update.
    } on MissingPluginException {
      // The platform view is no longer available.
    }
  }

  void _cancelMarkerFlight() {
    if (_markerFlightPoint == null) return;
    _markerFlightRequest++;
    _markerFlightPoint = null;
  }

  Future<void> _moveFocusedMarker(MapLibreMapController map, LatLng marker,
      CameraPosition camera, Size viewport) async {
    final previous = _focusedMarker;
    _focusedMarker = marker;
    _cancelMarkerFlight();
    final start = map.cameraPosition;
    final update = CameraUpdate.newCameraPosition(camera);
    if (previous == null ||
        previous == marker ||
        start == null ||
        _reduceMotion ||
        _themePreferences?.mapMarkerFocusTransition == false) {
      await _moveCamera(map, update);
      return;
    }

    final request = ++_markerFlightRequest;
    _markerFlightPoint = marker;
    bool isCurrent() =>
        mounted &&
        _mapVisible &&
        _map == map &&
        _styleReady &&
        request == _markerFlightRequest;
    try {
      final ratio = _mapScreenScale;
      final projected = await map.toScreenLocation(marker);
      if (!isCurrent()) return;
      final offset = mapFeedAnchorOffset(
          Offset(projected.x / ratio, projected.y / ratio),
          marker,
          start,
          viewport,
          _cameraInsets ?? EdgeInsets.zero);
      if (offset == null || (Offset.zero & viewport).contains(offset)) {
        await _moveCamera(map, update);
        return;
      }

      // Pitch is animated independently of the 3D setting and building layers.
      final flight = MapFeedMarkerFlight(start, camera, marker);
      final clock = Stopwatch()..start();
      CameraPosition? rendered;
      while (isCurrent()) {
        final elapsed = clock.elapsed;
        final next = flight.at(elapsed);
        if (next != rendered) {
          await map.moveCamera(CameraUpdate.newCameraPosition(next));
          rendered = next;
        }
        if (flight.finished(elapsed) || !isCurrent()) break;
        await SchedulerBinding.instance.endOfFrame;
      }
    } finally {
      if (request == _markerFlightRequest) {
        _markerFlightPoint = null;
        if (mounted) _refreshItems();
      }
    }
  }

  void _refreshLocationCards() {
    if (_following) {
      unawaited(_updatePosition());
    } else {
      _projectPosition();
    }
  }

  void _projectPosition() {
    if (!mounted) return;
    if (_projectingAnchors) {
      _projectAgain = true;
      return;
    }
    unawaited(_readMapPosition());
  }

  Future<void> _readMapPosition() async {
    final map = _map;
    final position = _position;
    final marker = position == null ? null : _renderedMarker;
    final destination = _destination;
    final style = _style;
    if (map == null || !_styleReady) return;
    if (marker == null) _locationOnScreen.value = null;
    if (marker == null && destination == null) return;
    _projectingAnchors = true;
    try {
      final ratio = _mapScreenScale;
      final camera = map.cameraPosition;
      final viewport = _mapViewportKey.currentContext?.size;
      final cameraInsets = _cameraInsets ?? EdgeInsets.zero;
      final anchors = [
        if (marker != null) marker,
        if (destination != null) destination.point,
      ];
      final points = anchors.length == 1
          ? [await map.toScreenLocation(anchors.single)]
          : await map.toScreenLocationBatch(anchors);
      if (!mounted || _map != map || !_styleReady || _style != style) return;

      Offset? screenOffset(Point point, LatLng anchor) {
        final offset = Offset(point.x / ratio, point.y / ratio);
        if (camera != null && viewport != null) {
          return mapFeedAnchorOffset(
              offset, anchor, camera, viewport, cameraInsets);
        }
        return offset.isFinite ? offset : null;
      }

      if (marker != null && _position == position) {
        _locationOnScreen.value = screenOffset(points.first, marker);
      }
      if (destination != null && _destination == destination) {
        _destinationOnScreen.value =
            screenOffset(points.last, destination.point);
      }
    } on PlatformException {
      // Wait for the next camera or location event if the map is changing style.
    } on MissingPluginException {
      // The native view can detach with a projection request in flight.
    } finally {
      _projectingAnchors = false;
      if (mounted && _projectAgain) {
        _projectAgain = false;
        _projectPosition();
      }
    }
  }

  void _refreshClock() {
    final now = widget.now();
    final preferences = ThemeScope.maybeOf(context);
    _themePreferences = preferences;
    _dayNightCycle = preferences?.mapDayNightCycle ?? false;
    final locationMarker3D = preferences?.mapLocationMarker3D ?? false;
    if (_locationMarker3D != locationMarker3D) {
      _locationMarker3D = locationMarker3D;
      final map = _map;
      if (_styleReady && map != null && _is3D) {
        unawaited(_applyLocationMarkerPreference(map));
      }
    }
    if (_styleReady && _is3D) unawaited(_syncBuildingVisibility());
    final brightness = mapFeedBrightness(Theme.of(context).brightness, now,
        source: _dayNightCycle
            ? MapFeedThemeSource.localTime
            : MapFeedThemeSource.appTheme);
    final variant =
        (themeId: preferences?.mapFeedTheme?.info.id, brightness: brightness);
    if (_requestedStyle != variant) unawaited(_loadStyle(variant));

    _clockTimer?.cancel();
    if (_dayNightCycle && _mapVisible) {
      _clockTimer =
          Timer(nextMapFeedThemeChange(now).difference(now), _refreshClock);
    }
  }

  Future<void> _loadStyle(_StyleVariant variant) async {
    final request = ++_styleRequest;
    _requestedStyle = variant;
    final retry = _styleFailed;
    if (retry) setState(() => _styleFailed = false);
    try {
      final theme = ThemeScope.maybeOf(context)?.mapFeedTheme;
      final style = _styles[variant] ??
          await loadMapFeedStyle(variant.brightness, theme: theme);
      if (!mounted || request != _styleRequest) return;
      _styles[variant] = style;
      if (retry && style == _style && !_styleReady) {
        await _onStyleLoaded(style);
      } else {
        _applyRequestedStyle();
      }
    } on Exception {
      if (mounted && request == _styleRequest) {
        setState(() => _styleFailed = true);
      }
    }
  }

  void _applyRequestedStyle() {
    final style = _styles[_requestedStyle];
    if (style == null || style == _style || _changingDimension) return;
    _cancelMarkerFlight();
    setState(() {
      _style = style;
      _styleReady = false;
      _visibleBuildingsLayer = null;
      _buildingsStyleRevision++;
    });
  }

  Future<void> _syncBuildingVisibility() async {
    final revision = _buildingsStyleRevision;
    final pending = _buildingLayerUpdate;
    if (pending != null) await pending;
    if (!mounted || revision != _buildingsStyleRevision) return;
    return _buildingLayerUpdate ??= _updateBuildingVisibility(revision)
        .whenComplete(() => _buildingLayerUpdate = null);
  }

  Future<void> _updateBuildingVisibility(int revision) async {
    final map = _map;
    if (map == null) return;
    bool isCurrent() =>
        mounted && _map == map && _buildingsStyleRevision == revision;

    try {
      while (isCurrent()) {
        final transparent = _directions.guiding &&
            (_themePreferences?.mapBuildingTransparency ?? true);
        final desiredLayer = !_is3D
            ? null
            : transparent
                ? mapFeedTransparentBuildingsLayer
                : mapFeedBuildingsLayer;
        final visibleLayer = _visibleBuildingsLayer;
        if (desiredLayer == visibleLayer) return;
        if (visibleLayer != null) {
          await map.setLayerVisibility(visibleLayer, false);
          if (isCurrent()) _visibleBuildingsLayer = null;
        } else {
          await map.setLayerVisibility(desiredLayer!, true);
          if (isCurrent()) _visibleBuildingsLayer = desiredLayer;
        }
      }
    } on PlatformException {
      // A new native style can replace the layers while switching visibility.
    } on MissingPluginException {
      // The map can detach while an update is pending.
    }
  }

  Future<void> _applyLocationMarkerPreference(MapLibreMapController map) async {
    try {
      await map.setLayerVisibility(
          mapFeedLocationSource, !_showFloatingLocationPin);
      if (mounted && _map == map) await _updatePosition();
    } on PlatformException {
      // The next style load applies the current marker preference.
    } on MissingPluginException {
      // The map can detach while the preference is being applied.
    }
  }

  Future<void> _onStyleLoaded(String style) async {
    final map = _map;
    if (!mounted || map == null || style != _style) return;
    try {
      if (_is3D) {
        await map.setLayerVisibility(
            mapFeedLocationSource, !_showFloatingLocationPin);
        await _syncBuildingVisibility();
      }
      if (mounted && _map == map && style == _style) {
        final restoredCamera = _mapResumeCamera != null;
        setState(() {
          _mapResumeCamera = null;
          _styleReady = true;
        });
        _refreshItems(invalidate: true);
        await _openLinkedMapEvent();
        if (!mounted || _map != map || style != _style) return;
        if (_directions.destination != null) {
          unawaited(_drawDirections());
          _projectPosition();
          if (_directions.previewing && !restoredCamera) _scheduleRouteFit();
        } else if (!restoredCamera) {
          await _showCachedLocation();
        }
        if (_position != null || _cameraInsets != EdgeInsets.zero) {
          unawaited(_updatePosition());
        }
      }
    } on PlatformException {
      if (mounted && _map == map && style == _style) {
        setState(() => _styleFailed = true);
      }
    }
  }

  Future<void> _toggleDimension() async {
    final map = _map;
    if (map == null || !_styleReady || _changingDimension) return;
    _cancelMarkerFlight();
    final enable = !_is3D;
    setState(() => _changingDimension = true);
    if (_following) {
      _locationMotion.stop();
      _followTarget = null;
    }
    try {
      if (enable) {
        // Show buildings before tilting up and hide them once back overhead.
        setState(() => _is3D = true);
        if (_locationMarker3D) {
          await map.setLayerVisibility(mapFeedLocationSource, false);
          if (!mounted) return;
        }
        await _syncBuildingVisibility();
        if (!mounted) return;
      }
      final tilt = enable ? mapFeedDefault3DTilt : 0.0;
      await _moveCamera(map, CameraUpdate.tiltTo(tilt),
          finishIfInterrupted: true);
      if (!mounted) return;
      if (_following) {
        // The native transition already changed pitch. Resume Follow from
        // that pitch so its first frame cannot restore the old angle.
        final previous =
            _renderedFollowCamera ?? map.cameraPosition ?? _initialCamera;
        _renderedFollowCamera = CameraPosition(
          target: previous.target,
          zoom: previous.zoom,
          bearing: previous.bearing,
          tilt: tilt,
        );
      }
      if (enable) {
        _show3DGestureHint();
      } else {
        setState(() => _is3D = false);
        if (_locationMarker3D) {
          await map.setLayerVisibility(mapFeedLocationSource, true);
          if (!mounted) return;
        }
        await _syncBuildingVisibility();
      }
    } on PlatformException {
      // The style or map can be replaced while a camera operation is pending.
    } finally {
      if (mounted) {
        setState(() => _changingDimension = false);
        _applyRequestedStyle();
        if (_position != null || _cameraInsets != EdgeInsets.zero) {
          unawaited(_updatePosition());
        }
        if (_fitAfterDimensionChange || _directions.previewing) {
          _fitAfterDimensionChange = false;
          _scheduleRouteFit();
        }
      }
    }
  }

  void _show3DGestureHint() {
    if (!_is3D || _lockGestures || _hasShown3DGestureHint) return;
    _hasShown3DGestureHint = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _is3D && !_lockGestures) {
        _dimensionTooltip.currentState?.ensureTooltipVisible();
      }
    });
  }

  @override
  void dispose() {
    _cancelMarkerFlight();
    _eventRefresh?.cancel();
    _viewportFitTimer?.cancel();
    _tabBarProgress?.removeStatusListener(_onTabAnimation);
    _keepScreenOn(false);
    _stopNavigationAudio();
    _location?.position.removeListener(_onPositionChanged);
    _directions.dispose();
    unawaited(_itemAccountChanges.cancel());
    _items.dispose();
    _locationMotion.dispose();
    _locationOnScreen.dispose();
    _destinationOnScreen.dispose();
    _clockTimer?.cancel();
    _autoFocusTimer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tabBarProgress = widget.scopeHandle == null
        ? MapFeedTabBar.progressOf(context)
        : const AlwaysStoppedAnimation(0.0);
    final appTheme = Theme.of(context);
    final brightness = _requestedStyle?.brightness ?? appTheme.brightness;
    return Theme(
      data: brightness == appTheme.brightness
          ? appTheme
          : brightness == Brightness.light
              ? _lightMapTheme
              : _darkMapTheme,
      child: AnimatedBuilder(
        animation: tabBarProgress,
        builder: (context, _) => _buildMap(context, tabBarProgress.value),
      ),
    );
  }

  Widget _buildMap(BuildContext context, double tabBarProgress) {
    final palette = cl(context);
    final style = _style;
    final safeInsets = MediaQuery.paddingOf(context);
    final rightInset = safeInsets.right + _controlsMargin;
    // Keep bottom controls accessible above the bar in either toggle state.
    final bottomControlInset =
        safeInsets.bottom + MapFeedTabBar.barHeight * tabBarProgress;
    final portraitPanel =
        _directionsLayout.landscape ? 0.0 : _directionsLayout.height;
    final panelLift =
        math.max(0.0, portraitPanel - safeInsets.bottom * (1 - tabBarProgress));
    final themeButtonBottom = bottomControlInset + panelLift + 8;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screen = MediaQuery.sizeOf(context);
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final landscapeDirectionsWidth = landscape
        ? MapFeedDirectionsView.landscapeWidth(
            screen.width - safeInsets.horizontal - 24)
        : 0.0;
    final controlsTop = safeInsets.top +
        _controlsMargin +
        (_directions.guiding && !landscape ? 80 : 0);
    final controlsBottom = math.min(
      themeButtonBottom + _controlSize + _controlSpacing,
      math.max(0.0, screen.height - safeInsets.top - 100),
    );
    final portraitControlsHeight = _controlSize * 4 +
        _controlSpacing * 3 +
        (_driving ? _controlSize + _controlSpacing : 0) +
        (_directions.guiding ? 0 : _controlSize + _controlSpacing);
    final rightControlsLeft = screen.width - rightInset - _controlSize;
    final controlsAxis = landscape ? Axis.horizontal : Axis.vertical;
    final themeButton = _control(
      palette,
      _dayNightCycle
          ? 'Day and Night cycle is on'
          : isDark
              ? 'Switch to light theme'
              : 'Switch to dark theme',
      _dayNightCycle ? null : () => ThemeScope.of(context).toggle(),
      Icon(isDark ? Icons.light_mode : Icons.dark_mode, size: 21),
      active: isDark,
    );
    final location = _location;
    final destination = _destination;
    final item = _items.selected;
    final eventPin = _items.selectedEvent;
    final routeEvent = _items.routeEvent;
    final mapKey = _mapViewportKey;
    final itemAccount = _itemAccount;
    final showDestinationMarker = _directions.showsDestinationMarker;
    final ownBookmark = _items.ownBookmark(destination?.placeId, itemAccount);
    final communityBookmark = _items.communityBookmark(destination?.placeId);
    final resolvedPlace = destination?.placeId != null
        ? _items.resolvePlace(item?.sharedPlace ?? destination!)
        : null;
    final bookmark = item ?? communityBookmark ?? ownBookmark;
    final savedName = bookmark?.place.name.trim();
    final bookmarkHeading = resolvedPlace != null &&
            savedName != null &&
            savedName.isNotEmpty &&
            savedName != resolvedPlace.name.trim()
        ? (name: savedName, placeName: resolvedPlace.name)
        : null;
    final editableBookmark = item ??
        (communityBookmark?.canEdit == true ? communityBookmark : ownBookmark);
    final sharedDetails = item == null ||
            item.source.isRealm ||
            resolvedPlace?.isSavedByViewer == true ||
            resolvedPlace?.realmBookmarks != null ||
            resolvedPlace?.connectionBookmarks != null
        ? resolvedPlace
        : null;
    final showBookmarkDetails = sharedDetails != null &&
        (sharedDetails.isSavedByViewer ||
            sharedDetails.realmBookmarks?.people.isNotEmpty == true ||
            sharedDetails.connectionBookmarks?.people.isNotEmpty == true);
    final showItemSource = sharedDetails == null &&
        item != null &&
        (item.source.isRealm || !item.canEdit);
    final showItemPanel = (_savingPlace && destination != null) || _itemsOpen;
    final locationEnabled = location?.enabled ?? false;
    final viewportInsets = EdgeInsets.fromLTRB(
      safeInsets.left +
          (landscape && _directionsLayout.landscape
              ? landscapeDirectionsWidth + _controlsMargin
              : 0),
      safeInsets.top +
          _controlsMargin +
          (_directions.guiding && !landscape ? 80 : _controlSize),
      safeInsets.right,
      bottomControlInset + panelLift,
    );
    final rightControls = [
      if (!landscape && !_savingPlace) ...[
        Rect.fromLTWH(
          rightControlsLeft,
          controlsTop,
          _controlSize,
          math.min(portraitControlsHeight,
              math.max(0.0, screen.height - controlsTop - controlsBottom)),
        ),
        Rect.fromLTWH(
          rightControlsLeft,
          screen.height - themeButtonBottom - _controlSize,
          _controlSize,
          _controlSize,
        ),
      ],
    ];
    final savedDestinationIcon = destination?.itemIcon;
    final destinationArt = savedDestinationIcon != null
        ? MapItemArt(savedDestinationIcon, size: 19, color: palette.brand)
        : destination != null && destination.type != MapPlaceType.unknown
            ? MapPlaceIcon(
                type: destination.type, size: 19, color: palette.brand)
            : null;
    final (locationLabel, locationIcon) = switch (location) {
      DeviceLocationController(backgroundEnabled: true) => (
          'Background location on. Tap to turn off location.',
          Icons.pin_drop,
        ),
      DeviceLocationController(enabled: true) => (
          'Location on. Tap to enable background location.',
          Icons.location_on,
        ),
      _ => ('Enable location', Icons.location_off),
    };
    final canUseLocation = locationEnabled && _styleReady;
    final (focusLabel, focusIcon) = switch (_focusMode) {
      _FocusMode.freeRoam => (
          'Free Roam. Tap to follow.',
          Icons.location_searching
        ),
      _FocusMode.follow => ('Follow. Tap for Auto Focus.', Icons.my_location),
      _FocusMode.autoFocus => (
          'Auto Focus. Tap for Free Roam.',
          Icons.center_focus_strong
        ),
    };
    return ColoredBox(
      color: palette.bg,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (style != null)
            Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _mapPointerDown,
              onPointerMove: _mapPointerMove,
              onPointerUp: _mapPointerEnd,
              onPointerCancel: _mapPointerEnd,
              onPointerSignal: (event) {
                if (event is PointerScrollEvent) {
                  _cancelMarkerFlight();
                  _pauseAutoFocus();
                }
              },
              child: MapFeedPinGesture(
                enabled: _styleReady &&
                    !_changingDimension &&
                    !_directionsLayout.searching,
                onPin: (offset) => unawaited(_dropMapPin(offset)),
                onSecondPressChanged: (holding) => _pinSecondPress = holding,
                child: NotificationListener<SizeChangedLayoutNotification>(
                  onNotification: (_) {
                    if (_directions.previewing && !_directions.searching) {
                      _viewportFitTimer?.cancel();
                      _viewportFitTimer = Timer(
                          const Duration(milliseconds: 120), _scheduleRouteFit);
                    }
                    return false;
                  },
                  child: SizeChangedLayoutNotifier(
                      child: MapLibreMap(
                    key: mapKey,
                    initialCameraPosition: _mapResumeCamera ??
                        (_cachedLocation == null
                            ? _initialCamera
                            : CameraPosition(
                                target: _cachedLocation!,
                                zoom: _initialCamera.zoom)),
                    styleString: style,
                    onMapCreated: (map) {
                      if (!mounted || mapKey != _mapViewportKey) return;
                      _cancelMarkerFlight();
                      _map = map;
                      _cameraInsets = EdgeInsets.zero;
                      _visibleBuildingsLayer = null;
                      _buildingsStyleRevision++;
                    },
                    onMapClick: (point, _) => unawaited(_selectMapRoute(point)),
                    onStyleLoadedCallback: () {
                      if (mapKey == _mapViewportKey) {
                        unawaited(_onStyleLoaded(style));
                      }
                    },
                    myLocationEnabled: false,
                    compassEnabled: false,
                    tiltGesturesEnabled:
                        _is3D && !_lockGestures && !_changingDimension,
                    rotateGesturesEnabled:
                        !_lockGestures && !_changingDimension,
                    scrollGesturesEnabled:
                        !_lockGestures && !_changingDimension,
                    zoomGesturesEnabled: !_lockGestures && !_changingDimension,
                    trackCameraPosition: true,
                    onCameraMove: (_) {
                      if (_autoFocusPaused && _mapPointers.isEmpty) {
                        _scheduleAutoFocus();
                      }
                      _projectPosition();
                      _projectItems();
                    },
                    onCameraIdle: () {
                      _projectPosition();
                      _projectItems();
                      _refreshItems();
                    },
                    onMapIdle: _retryRoadMatch,
                    attributionButtonPosition:
                        AttributionButtonPosition.bottomLeft,
                    attributionButtonMargins: Point(
                        8 +
                            safeInsets.left +
                            (_directionsLayout.landscape
                                ? landscapeDirectionsWidth + _controlsMargin
                                : 0),
                        8 + bottomControlInset + panelLift),
                  )),
                ),
              ),
            ),
          if (_styleReady)
            Positioned.fill(
                child: MapPlacePins(
              controller: _items,
              viewportInsets: viewportInsets,
              rightControls: rightControls,
              focused: showDestinationMarker ? destination : null,
              onTap: (place, edge) {
                if (eventPin != null) setState(() => _items.selectEvent(null));
                if (_directions.guiding || edge) {
                  _inspectMapPoint(place.point, viewportInsets, minZoom: 16);
                } else {
                  _directions.selectPlace(place);
                }
              },
            )),
          if (_styleReady)
            Positioned.fill(
                child: MapEventPins(
                    controller: _items,
                    insets: viewportInsets,
                    rightControls: rightControls,
                    onTap: _openMapEvent)),
          if (_styleReady)
            Positioned.fill(
                child: MapItemPins(
                    controller: _items,
                    viewportInsets: viewportInsets,
                    rightControls: rightControls,
                    destinationId: item == null && showDestinationMarker
                        ? destination?.itemId
                        : null,
                    focusedPlaceId:
                        showDestinationMarker ? destination?.placeId : null,
                    onTap: (pin, edge) {
                      if (_directions.guiding || (edge && pin.id == item?.id)) {
                        _inspectMapPoint(pin.place.point, viewportInsets,
                            minZoom: 16);
                      } else {
                        _selectItem(pin);
                      }
                    })),
          if (_styleReady &&
              showDestinationMarker &&
              destination != null &&
              routeEvent == null &&
              destination.placeId == null &&
              (_directions.preferVenueMarker ||
                  !_items.hasEventAt(destination)) &&
              item == null &&
              !_directionsLayout.searching)
            Positioned.fill(
              child: MapFeedDestinationOverlay(
                point: _destinationOnScreen,
                name: destination.name,
                address: destination.isDroppedPin ? '' : destination.address,
                showDetails: _showDestinationDetails,
                viewportInsets: viewportInsets,
                isDroppedPin: destination.isDroppedPin,
                icon: destinationArt,
              ),
            ),
          if (location != null)
            Positioned.fill(
              child: ValueListenableBuilder<Position?>(
                valueListenable: location.position,
                builder: (context, position, _) {
                  final showCards = _styleReady && position != null;
                  return MapFeedLocationOverlays(
                    point: _locationOnScreen,
                    user: appStore.state.userAuth.user,
                    speedKmh: _locationSpeed(position),
                    showProfile: showCards && _showProfile,
                    showSpeed: showCards && _showSpeed,
                    showFloatingPin: showCards && _showFloatingLocationPin,
                  );
                },
              ),
            ),
          if (_styleReady &&
              !_directionsLayout.searching &&
              (destination != null || locationEnabled))
            Positioned.fill(
              child: MapFeedEdgeMarkers(
                viewportInsets: viewportInsets,
                rightControls: rightControls,
                destination: item == null &&
                        routeEvent == null &&
                        destination?.placeId == null &&
                        showDestinationMarker
                    ? destination
                    : null,
                destinationIcon: destinationArt,
                destinationPoint: _destinationOnScreen,
                onDestinationTap: destination == null
                    ? null
                    : () => _focusEdgeDestination(viewportInsets),
                locationPoint: _locationOnScreen,
                user: appStore.state.userAuth.user,
                onLocationTap: locationEnabled
                    ? () => _focusEdgeLocation(viewportInsets)
                    : null,
              ),
            ),
          if (_styleFailed)
            Center(
              child: Material(
                color: palette.surface,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('Couldn’t load the map.'),
                      const SizedBox(height: 8),
                      CLBtn(
                        label: 'Retry',
                        onPressed: () =>
                            unawaited(_loadStyle(_requestedStyle!)),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else if (style == null)
            const Center(child: CircularProgressIndicator.adaptive()),
          if ((!_directionsLayout.searching && !_savingPlace) || landscape)
            Positioned(
              top: controlsTop,
              left: landscape
                  ? safeInsets.left +
                      _controlsMargin +
                      landscapeDirectionsWidth +
                      _controlSpacing
                  : null,
              right: rightInset,
              bottom: landscape ? null : controlsBottom,
              child: Align(
                alignment: Alignment.topRight,
                child: SingleChildScrollView(
                  scrollDirection: controlsAxis,
                  child: Flex(
                    direction: controlsAxis,
                    mainAxisSize: MainAxisSize.min,
                    spacing: _controlSpacing,
                    children: [
                      _control(
                        palette,
                        _is3D && !_lockGestures
                            ? 'Switch to 2D map\nDrag up or down with two fingers to tilt. Twist to rotate.'
                            : _is3D
                                ? 'Switch to 2D map'
                                : 'Switch to 3D map',
                        _styleReady && !_changingDimension && !_styleFailed
                            ? _toggleDimension
                            : null,
                        Text(_is3D ? '3D' : '2D'),
                        active: _is3D,
                        tooltipKey: _dimensionTooltip,
                      ),
                      _control(
                        palette,
                        locationLabel,
                        location == null || !location.supported || location.busy
                            ? null
                            : () {
                                if (location.enabled &&
                                    !location.backgroundEnabled) {
                                  unawaited(
                                      location.setBackgroundEnabled(true));
                                } else {
                                  unawaited(
                                      location.setEnabled(!location.enabled));
                                }
                              },
                        location?.busy == true
                            ? const SizedBox.square(
                                dimension: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2))
                            : Icon(locationIcon, size: 21),
                        active: locationEnabled,
                      ),
                      _control(
                          palette,
                          focusLabel,
                          canUseLocation ? _cycleFocus : null,
                          Icon(focusIcon, size: 21),
                          active: _following),
                      _control(
                          palette,
                          _showProfile ? 'Hide profile' : 'Show profile',
                          canUseLocation
                              ? () {
                                  setState(() => _showProfile = !_showProfile);
                                  _refreshLocationCards();
                                }
                              : null,
                          Icon(
                              _showProfile
                                  ? Icons.account_circle
                                  : Icons.account_circle_outlined,
                              size: 21),
                          active: _showProfile),
                      if (_driving)
                        _control(
                            palette,
                            _showSpeed ? 'Hide speed' : 'Show speed',
                            canUseLocation
                                ? () {
                                    setState(
                                        () => _speedEnabled = !_speedEnabled);
                                    _refreshLocationCards();
                                  }
                                : null,
                            const Icon(Icons.speed, size: 21),
                            active: _showSpeed),
                      if (!_directions.guiding)
                        _control(palette, 'Map Items', () {
                          _directions.closeSearch();
                          setState(() {
                            _savingPlace = false;
                            _items.selectEvent(null);
                            _itemsOpen = !_itemsOpen;
                          });
                        }, const Icon(Icons.bookmarks_rounded, size: 21),
                            active: _itemsOpen),
                      if (landscape) themeButton,
                    ],
                  ),
                ),
              ),
            ),
          if (!landscape && !_directionsLayout.searching && !_savingPlace)
            Positioned(
              right: rightInset,
              bottom: themeButtonBottom,
              child: themeButton,
            ),
          Positioned.fill(
              key: const ValueKey('map-feed-directions'),
              child: MapFeedDirectionsView(
                directions: _directions,
                mode: _mode,
                tabProgress: tabBarProgress,
                onModeChanged: _setMapMode,
                onStart: _startGuidance,
                onEnableLocation: () {
                  final controller = _location;
                  if (controller != null && !controller.enabled) {
                    unawaited(controller.setEnabled(true));
                  }
                },
                onLayout: _onDirectionsLayout,
                onBack: widget.scopeHandle == null
                    ? null
                    : () {
                        if (context.canPop()) {
                          context.pop();
                        } else {
                          context.go('/map');
                        }
                      },
                onCloseItems: eventPin != null
                    ? _closeEventPanel
                    : showItemPanel
                        ? _closeItems
                        : null,
                eventPanel: eventPin == null
                    ? null
                    : MapEventPanel(
                        pin: eventPin,
                        onOpen: (event) => unawaited(_openEventDetails(event)),
                        onClose: _closeEventPanel,
                        onDirections: _directions.guiding
                            ? null
                            : () => _openEventDirections(eventPin),
                        onPlace: eventPin.placeId != null &&
                                !_directions.guiding
                            ? () =>
                                unawaited(_openEventPlace(eventPin.placeId!))
                            : null,
                      ),
                savingPlace: _savingPlace,
                itemIcon: resolvedPlace == null
                    ? destinationArt
                    : Stack(clipBehavior: Clip.none, children: [
                        Positioned.fill(
                          child: MapPlaceIcon(
                              type: resolvedPlace.type,
                              bookmarkIcon: resolvedPlace.bookmarkIcon),
                        ),
                        if (resolvedPlace.isSavedByViewer)
                          const Positioned(
                              top: -4, left: -4, child: PlaceBookmarkBadge()),
                      ]),
                bookmarkHeading: bookmarkHeading,
                savePlaceLabel: editableBookmark?.place.placeId != null
                    ? 'Edit bookmark'
                    : null,
                onSavePlace: item == null || item.canEdit
                    ? () {
                        if (item == null && editableBookmark != null) {
                          _selectItem(editableBookmark);
                        }
                        setState(() {
                          _itemsOpen = false;
                          _savingPlace = true;
                        });
                      }
                    : null,
                editingItem: item != null,
                placeMetadata: resolvedPlace == null
                    ? null
                    : PlaceMetadata(resolvedPlace,
                        includeAddress: bookmarkHeading != null),
                placeDetails: showBookmarkDetails
                    ? PlaceBookmarkDetails(sharedDetails,
                        api: _items.api, handle: widget.scopeHandle)
                    : null,
                itemDetails: item != null &&
                        (item.description.isNotEmpty || showItemSource)
                    ? MapItemDetails(
                        item: item,
                        hideSource: !showItemSource,
                        onSource: item.source.isRealm &&
                                item.source.handle != widget.scopeHandle
                            ? () => _openItemSource(item.source)
                            : null,
                      )
                    : null,
                itemsPanel: _savingPlace && destination != null
                    ? SaveMapPlacePanel(
                        key: ValueKey(item?.id ?? destination),
                        api: _items.api,
                        place: destination,
                        item: item,
                        handle: widget.scopeHandle,
                        onClose: _closeItems,
                        onSaved: (saved) {
                          if (mounted && _itemAccount == itemAccount) {
                            _applySavedItem(saved, destination);
                          }
                        },
                        onDeleted: () {
                          if (mounted &&
                              _itemAccount == itemAccount &&
                              item != null) {
                            _removeSavedItem(item);
                          }
                        },
                      )
                    : _itemsOpen
                        ? MapItemsPanel(
                            api: _items.api,
                            handle: widget.scopeHandle,
                            source: _items.source,
                            selectedId: item?.id,
                            onSelect: (item) =>
                                _selectItem(item, fromSavedList: true),
                            onClose: _closeItems,
                            onAddPin: _addItemAtMapCenter,
                          )
                        : null,
              )),
        ],
      ),
    );
  }

  Widget _control(
      CLPalette palette, String label, VoidCallback? onTap, Widget child,
      {required bool active, GlobalKey<TooltipState>? tooltipKey}) {
    final color = onTap == null
        ? palette.text3
        : active
            ? palette.green
            : palette.gold;
    final duration =
        _reduceMotion ? Duration.zero : const Duration(milliseconds: 180);
    return Material(
      color: palette.surface,
      elevation: 2,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: Tooltip(
        key: tooltipKey,
        message: label,
        preferBelow: true,
        child: InkWell(
          onTap: onTap,
          child: SizedBox.square(
            dimension: _controlSize,
            child: Center(
              child: TweenAnimationBuilder<Color?>(
                tween: ColorTween(end: color),
                duration: duration,
                builder: (context, tint, content) => IconTheme.merge(
                  data: IconThemeData(color: tint),
                  child: DefaultTextStyle.merge(
                    style: TextStyle(color: tint, fontWeight: FontWeight.w700),
                    child: content!,
                  ),
                ),
                child: AnimatedSwitcher(
                  duration: duration,
                  child: KeyedSubtree(
                    key: ValueKey(switch (child) {
                      Icon icon => icon.icon,
                      Text text => text.data,
                      _ => child.runtimeType,
                    }),
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
