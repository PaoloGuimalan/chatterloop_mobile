import 'dart:async';
import 'dart:math' show Point;

import 'package:chatterloop_app/core/design/theme_provider.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/location/device_location.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/views/shell/map_feed_tab_bar.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart' show Position;
import 'package:maplibre_gl/maplibre_gl.dart';

import 'map_feed_location_overlays.dart';
import 'map_feed_style.dart';
import 'map_feed_theme.dart';

typedef _StyleVariant = ({MapFeedTheme theme, Brightness brightness});

class MapFeedView extends StatefulWidget {
  const MapFeedView({super.key});

  @override
  State<MapFeedView> createState() => _MapFeedViewState();
}

class _MapFeedViewState extends State<MapFeedView>
    with SingleTickerProviderStateMixin {
  static const _default3DTilt = 45.0;
  static const _controlSize = 44.0;
  static const _controlSpacing = 8.0;
  static const _controlsMargin = 12.0;
  static const _cameraDuration = Duration(milliseconds: 450);
  static const _display = MethodChannel('chatterloop/map_display');
  static const _initialCamera = CameraPosition(
    target: LatLng(14.5995, 120.9842),
    zoom: 16,
  );

  final _styles = <_StyleVariant, String>{};
  final _dimensionTooltip = GlobalKey<TooltipState>();
  DeviceLocationController? _location;
  final _locationOnScreen = ValueNotifier<Offset?>(null);
  late final AnimationController _locationMotion;
  LatLng? _markerStart;
  LatLng? _markerTarget;
  LatLng? _renderedMarker;
  CameraPosition? _followStart;
  CameraPosition? _followTarget;
  CameraPosition? _renderedFollowCamera;
  bool _renderingLocationFrame = false;
  bool _locationFramePending = false;
  bool _projectingLocation = false;
  bool _projectAgain = false;
  bool _following = true;
  bool _showProfile = true;
  bool _showSpeed = false;
  MapLibreMapController? _map;
  EdgeInsets? _cameraInsets = EdgeInsets.zero;
  Future<void>? _insetAnimation;
  EdgeInsets _followControlsInsets = EdgeInsets.zero;
  int _positionRequest = 0;
  _StyleVariant? _requestedStyle;
  String? _style;
  Timer? _clockTimer;
  late final AppLifecycleListener _lifecycle;
  bool _mapVisible = false;
  bool _screenAwake = false;
  int _styleRequest = 0;
  bool _styleReady = false;
  bool _styleFailed = false;
  bool _is3D = false;
  bool _changingDimension = false;
  bool _hasShown3DGestureHint = false;

  @override
  void initState() {
    super.initState();
    _locationMotion =
        AnimationController(vsync: this, duration: _cameraDuration)
          ..addListener(() {
            if (_locationMotion.value > 0) unawaited(_renderLocationFrame());
          });
    _lifecycle = AppLifecycleListener(onStateChange: (state) {
      _keepScreenOn(_mapVisible && state == AppLifecycleState.resumed);
      if (state == AppLifecycleState.resumed &&
          mapFeedThemeSource == MapFeedThemeSource.localTime) {
        _refreshClock();
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _mapVisible = TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true);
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
      if (_styleReady && _followLocked) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_updatePosition());
        });
      }
    }
    final location = DeviceLocationScope.maybeOf(context);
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
  bool get _followLocked => _following && (_location?.enabled ?? false);

  double? _locationSpeed(Position? position) =>
      position?.hasSpeed == true ? mapFeedSpeedKmh(position!.speed) : null;

  void _onPositionChanged() {
    if (!mounted) return;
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

  double _angleDelta(double from, double to) => (to - from + 540) % 360 - 180;

  LatLng _interpolatePoint(LatLng from, LatLng to, double progress) {
    // Cross the date line along the short path.
    return LatLng(
      from.latitude + (to.latitude - from.latitude) * progress,
      from.longitude + _angleDelta(from.longitude, to.longitude) * progress,
    );
  }

  void _animateLocation(MapLibreMapController map, Position position) {
    final target = LatLng(position.latitude, position.longitude);
    final heading = position.heading;
    final bearing = position.hasHeading && heading.isFinite && heading >= 0
        ? heading % 360
        : _renderedFollowCamera?.bearing ?? map.cameraPosition?.bearing ?? 0;
    final follow = _followLocked
        ? CameraPosition(
            target: target,
            zoom: mapFeedFollowZoom(_locationSpeed(position)),
            bearing: bearing,
            tilt: _is3D ? _default3DTilt : 0,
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
    if (!_followLocked || marker == null || end == null) return null;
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
      tilt: end.tilt,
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
            _followLocked &&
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
                following: _followLocked,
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
          _renderedFollowCamera =
              _followLocked && _markerTarget != null ? camera : null;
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
    if (_changingDimension) return;
    try {
      final insets = position != null && _followLocked
          ? mapFeedFollowInsets(
                  showProfile: _showProfile, showSpeed: _showSpeed) +
              _followControlsInsets
          : EdgeInsets.zero;
      if (insets != _cameraInsets) {
        _cameraInsets = insets;
        final animation = map.updateContentInsets(insets, !_reduceMotion);
        _insetAnimation = animation;
        try {
          await animation;
        } on PlatformException {
          if (_cameraInsets == insets) _cameraInsets = null;
          rethrow;
        } finally {
          if (_insetAnimation == animation) _insetAnimation = null;
        }
      } else {
        await _insetAnimation;
      }
      if (!mounted ||
          !_styleReady ||
          request != _positionRequest ||
          _changingDimension) {
        return;
      }
      if (position != null) {
        _animateLocation(map, position);
      } else {
        _projectPosition();
      }
    } on PlatformException {
      // The platform view can be closing or replacing its current style.
    }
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

  void _refreshLocationCards() {
    if (_followLocked) {
      unawaited(_updatePosition());
    } else {
      _projectPosition();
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
    final marker = _renderedMarker;
    final style = _style;
    if (map == null || position == null || marker == null || !_styleReady) {
      _locationOnScreen.value = null;
      return;
    }
    _projectingLocation = true;
    try {
      final ratio = defaultTargetPlatform == TargetPlatform.android
          ? MediaQuery.devicePixelRatioOf(context)
          : 1.0;
      final point = await map.toScreenLocation(marker);
      if (mounted &&
          _map == map &&
          _styleReady &&
          _style == style &&
          _position == position) {
        final offset = Offset(point.x / ratio, point.y / ratio);
        _locationOnScreen.value = offset.isFinite ? offset : null;
      }
    } on PlatformException {
      // Wait for the next camera or location event if the map is changing style.
    } on MissingPluginException {
      // The native view can detach with a projection request in flight.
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
    final theme =
        ThemeScope.maybeOf(context)?.mapFeedTheme ?? MapFeedTheme.standard;
    final variant = (theme: theme, brightness: brightness);
    if (_requestedStyle != variant) unawaited(_loadStyle(variant));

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

  Future<void> _loadStyle(_StyleVariant variant) async {
    final request = ++_styleRequest;
    _requestedStyle = variant;
    final retry = _styleFailed;
    if (retry) setState(() => _styleFailed = false);
    try {
      final style = _styles[variant] ??
          await loadMapFeedStyle(variant.brightness, theme: variant.theme);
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
    setState(() {
      _style = style;
      _styleReady = false;
    });
  }

  Future<void> _onStyleLoaded(String style) async {
    final map = _map;
    if (!mounted || map == null || style != _style) return;
    try {
      if (_is3D) {
        await map.setLayerVisibility(mapFeedBuildingsLayer, true);
      }
      if (mounted && style == _style) {
        setState(() => _styleReady = true);
        if (_position != null || _cameraInsets != EdgeInsets.zero) {
          unawaited(_updatePosition());
        }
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
      if (enable) {
        // MapLibre's runtime paint updates don't support extrusion layers.
        // Show buildings before tilting up and hide them once back overhead.
        await map.setLayerVisibility(mapFeedBuildingsLayer, true);
        if (!mounted) return;
        setState(() => _is3D = true);
      }
      final camera = CameraUpdate.tiltTo(enable ? _default3DTilt : 0);
      await _moveCamera(map, camera, finishIfInterrupted: true);
      if (!mounted) return;
      if (enable) {
        _show3DGestureHint();
      } else {
        await map.setLayerVisibility(mapFeedBuildingsLayer, false);
        if (mounted) setState(() => _is3D = false);
      }
    } on PlatformException {
      // The style or map can be replaced while a camera operation is pending.
    } finally {
      if (mounted) {
        setState(() => _changingDimension = false);
        _applyRequestedStyle();
        if (_position != null || _cameraInsets != EdgeInsets.zero) {
          _onPositionChanged();
        }
      }
    }
  }

  void _show3DGestureHint() {
    if (!_is3D || _followLocked || _hasShown3DGestureHint) return;
    _hasShown3DGestureHint = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _is3D && !_followLocked) {
        _dimensionTooltip.currentState?.ensureTooltipVisible();
      }
    });
  }

  @override
  void dispose() {
    _keepScreenOn(false);
    _location?.position.removeListener(_onPositionChanged);
    _locationMotion.dispose();
    _locationOnScreen.dispose();
    _clockTimer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tabBarProgress = MapFeedTabBar.progressOf(context);
    return AnimatedBuilder(
      animation: tabBarProgress,
      builder: (context, _) => _buildMap(context, tabBarProgress.value),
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
    final themeButtonBottom = bottomControlInset + 40;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final controlsAxis = landscape ? Axis.horizontal : Axis.vertical;
    final themeButton = _control(
      palette,
      isDark ? 'Switch to light theme' : 'Switch to dark theme',
      () => ThemeScope.of(context).toggle(),
      Icon(isDark ? Icons.light_mode : Icons.dark_mode, size: 21),
      active: isDark,
    );
    final location = _location;
    final locationEnabled = location?.enabled ?? false;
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
    final followLocked = _followLocked;
    return ColoredBox(
      color: palette.bg,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (style != null)
            MapLibreMap(
              initialCameraPosition: _initialCamera,
              styleString: style,
              onMapCreated: (map) {
                _map = map;
                _cameraInsets = EdgeInsets.zero;
              },
              onStyleLoadedCallback: () => unawaited(_onStyleLoaded(style)),
              myLocationEnabled: false,
              compassEnabled: false,
              tiltGesturesEnabled:
                  _is3D && !followLocked && !_changingDimension,
              rotateGesturesEnabled: !followLocked && !_changingDimension,
              scrollGesturesEnabled: !followLocked && !_changingDimension,
              zoomGesturesEnabled: !followLocked && !_changingDimension,
              trackCameraPosition: locationEnabled,
              onCameraMove: (_) => _projectPosition(),
              onCameraIdle: _projectPosition,
              attributionButtonMargins:
                  Point(8 + safeInsets.right, 8 + bottomControlInset),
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
                  );
                },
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
          if (style != null || location?.supported == true || landscape)
            Positioned(
              top: safeInsets.top + _controlsMargin,
              left: landscape ? safeInsets.left + _controlsMargin : null,
              right: landscape
                  ? rightInset + _controlSize + _controlSpacing
                  : rightInset,
              bottom: landscape
                  ? null
                  : themeButtonBottom + _controlSize + _controlSpacing,
              child: Align(
                alignment: Alignment.topRight,
                child: SingleChildScrollView(
                  scrollDirection: controlsAxis,
                  child: Flex(
                    direction: controlsAxis,
                    mainAxisSize: MainAxisSize.min,
                    spacing: _controlSpacing,
                    children: [
                      if (style != null)
                        _control(
                          palette,
                          _is3D && !followLocked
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
                      if (location != null && location.supported)
                        _control(
                          palette,
                          locationLabel,
                          location.busy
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
                          location.busy
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2))
                              : Icon(locationIcon, size: 21),
                          active: locationEnabled,
                        ),
                      if (locationEnabled && _styleReady) ...[
                        _control(
                            palette,
                            _following
                                ? 'Stop following'
                                : 'Follow my location', () {
                          setState(() => _following = !_following);
                          unawaited(_updatePosition());
                          if (!_following) _show3DGestureHint();
                        }, const Icon(Icons.my_location, size: 21),
                            active: _following),
                        _control(palette,
                            _showProfile ? 'Hide profile' : 'Show profile', () {
                          setState(() => _showProfile = !_showProfile);
                          _refreshLocationCards();
                        },
                            Icon(
                                _showProfile
                                    ? Icons.account_circle
                                    : Icons.account_circle_outlined,
                                size: 21),
                            active: _showProfile),
                        _control(
                            palette, _showSpeed ? 'Hide speed' : 'Show speed',
                            () {
                          setState(() => _showSpeed = !_showSpeed);
                          _refreshLocationCards();
                        }, const Icon(Icons.speed, size: 21),
                            active: _showSpeed),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          Positioned(
            right: rightInset,
            top: landscape ? safeInsets.top + _controlsMargin : null,
            bottom: landscape ? safeInsets.bottom + 40 : themeButtonBottom,
            child: landscape
                ? Align(
                    alignment: Alignment(1, 1 - 2 * tabBarProgress),
                    child: themeButton,
                  )
                : themeButton,
          ),
        ],
      ),
    );
  }

  Widget _control(
      CLPalette palette, String label, VoidCallback? onTap, Widget child,
      {required bool active, GlobalKey<TooltipState>? tooltipKey}) {
    final color = active ? palette.green : palette.gold;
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
