import 'dart:async';
import 'dart:math' show Point;

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/location/device_location.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart' show Position;
import 'package:maplibre_gl/maplibre_gl.dart';

import 'map_feed_location_overlays.dart';
import 'map_feed_style.dart';
import 'map_feed_theme.dart';

class MapFeedView extends StatefulWidget {
  const MapFeedView({super.key});

  @override
  State<MapFeedView> createState() => _MapFeedViewState();
}

class _MapFeedViewState extends State<MapFeedView> {
  static const _default3DTilt = 45.0;
  static const _initialCamera = CameraPosition(
    target: LatLng(14.5995, 120.9842),
    zoom: 16,
  );

  final _styles = <Brightness, String>{};
  final _dimensionTooltip = GlobalKey<TooltipState>();
  DeviceLocationController? _location;
  Offset? _locationOnScreen;
  bool _projectingLocation = false;
  bool _projectAgain = false;
  bool _following = true;
  bool _showProfile = true;
  bool _showSpeed = false;
  MapLibreMapController? _map;
  Brightness? _requestedBrightness;
  String? _style;
  Timer? _clockTimer;
  AppLifecycleListener? _clockLifecycle;
  int _styleRequest = 0;
  bool _styleReady = false;
  bool _styleFailed = false;
  bool _is3D = false;
  bool _changingDimension = false;
  bool _hasShown3DGestureHint = false;

  @override
  void initState() {
    super.initState();
    if (mapFeedThemeSource == MapFeedThemeSource.localTime) {
      _clockLifecycle = AppLifecycleListener(onResume: _refreshClock);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _refreshClock();
    final location = DeviceLocationScope.maybeOf(context);
    if (_location != location) {
      _location?.position.removeListener(_onPositionChanged);
      _location = location;
      _location?.position.addListener(_onPositionChanged);
      _onPositionChanged();
    }
  }

  Position? get _position => _location?.position.value;

  void _onPositionChanged() {
    if (!mounted) return;
    setState(() {
      if (_position == null) _locationOnScreen = null;
    });
    unawaited(_updatePosition());
  }

  Future<void> _updatePosition({bool moveCamera = true}) async {
    final map = _map;
    if (map == null || !_styleReady) return;
    final position = _position;
    try {
      await map.setGeoJsonSource(
          mapFeedLocationSource,
          mapFeedLocationData(
            latitude: position?.latitude,
            longitude: position?.longitude,
            following: _following,
          ));
      if (!mounted || !_styleReady || position != _position) return;
      if (moveCamera && position != null && _following && !_changingDimension) {
        await map.animateCamera(
          CameraUpdate.newLatLngZoom(
            LatLng(position.latitude, position.longitude),
            mapFeedFollowZoom(mapFeedSpeedKmh(position.speed)),
          ),
          duration: const Duration(milliseconds: 450),
        );
      }
      if (mounted) _projectPosition();
    } on PlatformException {
      // The platform view can be closing or replacing its current style.
    }
  }

  void _projectPosition() {
    if (!mounted) return;
    if (_projectingLocation) {
      _projectAgain = true;
      return;
    }
    unawaited(_readMapPosition());
  }

  Future<void> _readMapPosition() async {
    final map = _map;
    final position = _position;
    if (map == null ||
        position == null ||
        !_styleReady ||
        !(_showProfile || _showSpeed)) {
      if (mounted && _locationOnScreen != null) {
        setState(() => _locationOnScreen = null);
      }
      return;
    }
    _projectingLocation = true;
    try {
      final ratio = defaultTargetPlatform == TargetPlatform.android
          ? MediaQuery.devicePixelRatioOf(context)
          : 1.0;
      final point = await map
          .toScreenLocation(LatLng(position.latitude, position.longitude));
      if (mounted && _position == position) {
        final offset = Offset(point.x / ratio, point.y / ratio);
        setState(() => _locationOnScreen = offset.isFinite ? offset : null);
      }
    } on PlatformException {
      // Wait for the next camera or location event if the map is changing style.
    } finally {
      _projectingLocation = false;
      if (mounted && _projectAgain) {
        _projectAgain = false;
        _projectPosition();
      }
    }
  }

  void _refreshClock() {
    final now = DateTime.now();
    final brightness = mapFeedBrightness(Theme.of(context).brightness, now);
    if (_requestedBrightness != brightness) unawaited(_loadStyle(brightness));

    if (mapFeedThemeSource == MapFeedThemeSource.localTime) {
      _clockTimer?.cancel();
      final next = now.hour < 6
          ? DateTime(now.year, now.month, now.day, 6)
          : now.hour < 18
              ? DateTime(now.year, now.month, now.day, 18)
              : DateTime(now.year, now.month, now.day + 1, 6);
      _clockTimer = Timer(next.difference(now), _refreshClock);
    }
  }

  Future<void> _loadStyle(Brightness brightness) async {
    final request = ++_styleRequest;
    _requestedBrightness = brightness;
    final retry = _styleFailed;
    if (retry) setState(() => _styleFailed = false);
    try {
      final style = _styles[brightness] ?? await loadMapFeedStyle(brightness);
      if (!mounted || request != _styleRequest) return;
      _styles[brightness] = style;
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
    final style = _styles[_requestedBrightness];
    if (style == null || style == _style || _changingDimension) return;
    setState(() {
      _style = style;
      _styleReady = false;
    });
  }

  Future<void> _onStyleLoaded(String style) async {
    final map = _map;
    if (!mounted || map == null || style != _style) return;
    try {
      if (_is3D) await map.setLayerVisibility(mapFeedBuildingsLayer, true);
      if (mounted && style == _style) {
        setState(() => _styleReady = true);
        if (_position != null) _onPositionChanged();
      }
    } on PlatformException {
      if (mounted && style == _style) setState(() => _styleFailed = true);
    }
  }

  Future<void> _toggleDimension() async {
    final map = _map;
    if (map == null || !_styleReady || _changingDimension) return;
    final enable = !_is3D;
    setState(() => _changingDimension = true);
    try {
      await map.moveCamera(CameraUpdate.tiltTo(enable ? _default3DTilt : 0));
      if (!mounted) return;
      await map.setLayerVisibility(mapFeedBuildingsLayer, enable);
      if (!mounted) return;
      setState(() => _is3D = enable);
      if (enable && !_hasShown3DGestureHint) {
        _hasShown3DGestureHint = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _is3D) {
            _dimensionTooltip.currentState?.ensureTooltipVisible();
          }
        });
      }
    } on PlatformException {
      // A native map update can fail while the view is closing.
    } finally {
      if (mounted) {
        setState(() => _changingDimension = false);
        _applyRequestedStyle();
      }
    }
  }

  @override
  void dispose() {
    _location?.position.removeListener(_onPositionChanged);
    _clockTimer?.cancel();
    _clockLifecycle?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    final style = _style;
    final safeInsets = MediaQuery.paddingOf(context);
    final location = _location;
    final locationEnabled = location?.enabled ?? false;
    final position = _position;
    final followLocked = _following && position != null;
    final popup = _locationOnScreen;
    return ColoredBox(
      color: palette.bg,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (style != null)
            MapLibreMap(
              initialCameraPosition: _initialCamera,
              styleString: style,
              onMapCreated: (map) => _map = map,
              onStyleLoadedCallback: () => unawaited(_onStyleLoaded(style)),
              myLocationEnabled: false,
              compassEnabled: false,
              tiltGesturesEnabled: _is3D,
              scrollGesturesEnabled: !followLocked,
              zoomGesturesEnabled: !followLocked,
              trackCameraPosition:
                  position != null && (_showProfile || _showSpeed),
              onCameraMove: (_) => _projectPosition(),
              onCameraIdle: _projectPosition,
              attributionButtonMargins:
                  defaultTargetPlatform == TargetPlatform.android
                      ? Point(8 + safeInsets.right, 8)
                      : null,
            ),
          if (_styleReady &&
              popup != null &&
              position != null &&
              (_showProfile || _showSpeed))
            MapFeedLocationOverlays(
              point: popup,
              user: appStore.state.userAuth.user,
              speedKmh: mapFeedSpeedKmh(position.speed),
              showProfile: _showProfile,
              showSpeed: _showSpeed,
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
                            unawaited(_loadStyle(_requestedBrightness!)),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else if (style == null)
            const Center(child: CircularProgressIndicator.adaptive()),
          if (style != null || location?.supported == true)
            Positioned.fill(
              top: safeInsets.top + 12,
              right: safeInsets.right + 12,
              bottom: 10,
              child: Align(
                alignment: Alignment.topRight,
                child: SingleChildScrollView(
                  clipBehavior: Clip.none,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: [
                      if (style != null)
                        _control(
                          palette,
                          _is3D
                              ? 'Switch to 2D map\nDrag up or down with two fingers to tilt. Twist to rotate.'
                              : 'Switch to 3D map',
                          _styleReady && !_changingDimension && !_styleFailed
                              ? _toggleDimension
                              : null,
                          Text(_is3D ? '3D' : '2D',
                              style: TextStyle(
                                color: _is3D ? palette.brand : palette.text,
                                fontWeight: FontWeight.w700,
                              )),
                          tooltipKey: _dimensionTooltip,
                        ),
                      if (location != null && location.supported)
                        _control(
                          palette,
                          locationEnabled
                              ? 'Disable location'
                              : 'Enable location',
                          location.busy
                              ? null
                              : () => location.setEnabled(!locationEnabled),
                          location.busy
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2))
                              : Icon(
                                  locationEnabled
                                      ? Icons.location_on
                                      : Icons.location_off,
                                  size: 21,
                                  color: locationEnabled
                                      ? palette.brand
                                      : palette.text2),
                        ),
                      if (locationEnabled && _styleReady) ...[
                        _control(
                            palette,
                            _following
                                ? 'Stop following'
                                : 'Follow my location', () {
                          setState(() => _following = !_following);
                          unawaited(_updatePosition(moveCamera: _following));
                        },
                            Icon(Icons.my_location,
                                size: 21,
                                color:
                                    _following ? palette.green : palette.gold)),
                        _control(palette,
                            _showProfile ? 'Hide profile' : 'Show profile', () {
                          setState(() => _showProfile = !_showProfile);
                          _projectPosition();
                        },
                            Icon(
                                _showProfile
                                    ? Icons.account_circle
                                    : Icons.account_circle_outlined,
                                size: 21,
                                color: _showProfile
                                    ? palette.green
                                    : palette.text2)),
                        _control(
                            palette, _showSpeed ? 'Hide speed' : 'Show speed',
                            () {
                          setState(() => _showSpeed = !_showSpeed);
                          _projectPosition();
                        },
                            Icon(Icons.speed,
                                size: 21,
                                color:
                                    _showSpeed ? palette.gold : palette.text2)),
                      ],
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _control(
          CLPalette palette, String label, VoidCallback? onTap, Widget child,
          {GlobalKey<TooltipState>? tooltipKey}) =>
      Material(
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
            child: SizedBox.square(dimension: 44, child: Center(child: child)),
          ),
        ),
      );
}
