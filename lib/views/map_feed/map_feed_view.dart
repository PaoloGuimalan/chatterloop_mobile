import 'dart:async';
import 'dart:math' show Point;

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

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
    zoom: 17,
  );

  final _styles = <Brightness, String>{};
  final _dimensionTooltip = GlobalKey<TooltipState>();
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
      if (mounted && style == _style) setState(() => _styleReady = true);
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
    _clockTimer?.cancel();
    _clockLifecycle?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    final style = _style;
    final safeInsets = MediaQuery.paddingOf(context);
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
              attributionButtonMargins:
                  defaultTargetPlatform == TargetPlatform.android
                      ? Point(8 + safeInsets.right, 8)
                      : null,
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
          if (style != null)
            Positioned(
              top: safeInsets.top + 12,
              right: safeInsets.right + 12,
              child: Material(
                color: palette.surface,
                elevation: 2,
                borderRadius: BorderRadius.circular(10),
                clipBehavior: Clip.antiAlias,
                child: Tooltip(
                  key: _dimensionTooltip,
                  message: _is3D
                      ? 'Switch to 2D map\n'
                          'Drag up or down with two fingers to tilt. Twist to rotate.'
                      : 'Switch to 3D map',
                  preferBelow: true,
                  child: InkWell(
                    onTap: _styleReady && !_changingDimension && !_styleFailed
                        ? _toggleDimension
                        : null,
                    child: SizedBox.square(
                      dimension: 44,
                      child: Center(
                        child: Text(
                          _is3D ? '3D' : '2D',
                          style: TextStyle(
                            color: _is3D ? palette.brand : palette.text,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
