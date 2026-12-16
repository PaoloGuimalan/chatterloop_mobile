import 'dart:async';

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/requests/map_directions_api.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_directions_controller.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_directions_view.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_mode_picker.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_style.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

const _origin = LatLng(14.48, 121.04);
const _destination =
    MapPlace('Alabang', 'Muntinlupa, Metro Manila', LatLng(14.44, 121.04));
const _primary = MapRoute(
  points: [_origin, LatLng(14.46, 121.04), LatLng(14.44, 121.04)],
  steps: [
    MapRouteStep('Drive south.', 'depart', 0, 1),
    MapRouteStep('Turn right.', 'turn_right', 1, 2),
  ],
  meters: 4900,
  seconds: 780,
  label: 'Recommended',
  reason: '',
  hasTolls: true,
  usesFerry: false,
);
const _alternative = MapRoute(
  points: [_origin, LatLng(14.46, 121.038), LatLng(14.44, 121.04)],
  steps: [],
  meters: 4700,
  seconds: 900,
  label: 'Shorter distance',
  reason: '',
  hasTolls: false,
  usesFerry: false,
);

class _Api extends MapDirectionsApi {
  _Api() : super(client: Dio());

  final searches = <({
    String query,
    CancelToken cancel,
    Completer<List<MapPlace>> result
  })>[];
  final requests =
      <({bool reroute, MapTransport transport, Set<MapAvoid> avoid})>[];

  @override
  Future<List<MapPlace>> search(String query, CancelToken cancel) {
    final result = Completer<List<MapPlace>>();
    searches.add((query: query, cancel: cancel, result: result));
    return result.future;
  }

  @override
  Future<List<MapRoute>> directions({
    required LatLng origin,
    required LatLng destination,
    required MapTransport mode,
    required Set<MapAvoid> avoid,
    required bool reroute,
    required CancelToken cancel,
  }) async {
    requests.add((reroute: reroute, transport: mode, avoid: avoid));
    return reroute || mode == MapTransport.walk
        ? [_primary]
        : [_primary, _alternative];
  }
}

Position _fix(DateTime at, LatLng point, {double accuracy = 8}) => Position(
      latitude: point.latitude,
      longitude: point.longitude,
      timestamp: at,
      accuracy: accuracy,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 6,
      speedAccuracy: 0,
    );

void main() {
  testWidgets('search debounces, cancels old work and ignores stale results',
      (tester) async {
    final api = _Api();
    final directions = MapFeedDirectionsController(api);
    addTearDown(directions.dispose);
    directions.openSearch();
    directions.typeQuery('Ala');
    await tester.pump(const Duration(milliseconds: 200));
    directions.typeQuery('Alabang');
    await tester.pump(const Duration(milliseconds: 349));
    expect(api.searches, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(api.searches.single.query, 'Alabang');
    directions.typeQuery('Festival', submit: true);
    expect(api.searches.first.cancel.isCancelled, isTrue);
    api.searches.last.result.complete([_destination]);
    await tester.pump();
    api.searches.first.result.complete([]);
    await tester.pump();
    expect(directions.places, [_destination]);
    directions.typeQuery('');
    expect(directions.searchLoading, isFalse);
    expect(directions.places, isEmpty);
    directions.closeSearch();
    expect(directions.searching, isFalse);
  });

  testWidgets(
      'reroutes only after three reliable fixes off the path for five seconds',
      (tester) async {
    var now = DateTime(2026);
    final api = _Api();
    final directions = MapFeedDirectionsController(api, now: () => now);
    addTearDown(directions.dispose);
    void update(int seconds, LatLng point, {double accuracy = 8}) {
      now = now.add(Duration(seconds: seconds));
      directions.updatePosition(_fix(now, point, accuracy: accuracy),
          foreground: true);
    }

    update(0, _origin);
    directions.setDriving(true);
    directions.selectPlace(_destination);
    await tester.pump();
    directions.startGuidance();
    const nearStart = LatLng(14.48, 121.04055);
    update(1, nearStart);
    update(3, nearStart);
    update(3, nearStart);
    expect(api.requests.length, 1);
    const distant = LatLng(14.46, 121.042);
    update(1, distant);
    update(4, distant);
    expect(api.requests.length, 1);
    update(1, distant, accuracy: 90);
    update(1, distant);
    update(2, distant);
    update(3, distant);
    expect(api.requests.where((request) => request.reroute).length, 1);
    await tester.pump();
    update(1, distant);
    update(2, distant);
    update(3, distant);
    expect(api.requests.where((request) => request.reroute).length, 1);
  });

  test('route overlay keeps alternate geometry and highlights the selection',
      () {
    final routes = [_primary, _alternative];
    final features = mapFeedRouteData(routes, 1)['features'] as List;
    expect((features[0] as Map)['properties'], {'route': 0, 'selected': false});
    expect((features[1] as Map)['properties'], {'route': 1, 'selected': true});
    expect(
        mapFeedRouteData(routes, 1, guiding: true)['features'], hasLength(2));
  });

  testWidgets(
      'Casual transport stays synchronized and route options dismiss outside',
      (tester) async {
    final api = _Api();
    final directions = MapFeedDirectionsController(api);
    addTearDown(directions.dispose);
    directions.updatePosition(_fix(DateTime.now(), _origin), foreground: true);
    directions.selectPlace(_destination);
    await tester.pumpWidget(MaterialApp(
      theme: buildCLTheme(Brightness.light),
      home: Scaffold(
          body: MapFeedDirectionsView(
        directions: directions,
        mode: MapFeedMode.casual,
        tabProgress: 0,
        onModeChanged: (_) {},
        onStart: directions.startGuidance,
        onEnableLocation: () {},
        onLayout: (_) {},
      )),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Casual transport: Walk'));
    await tester.pumpAndSettle();
    expect(find.text('You are on a'), findsOneWidget);
    await tester.tap(find.widgetWithText(MenuItemButton, 'Transit'));
    await tester.pumpAndSettle();
    expect(directions.transport, MapTransport.transit);
    await tester.tap(find.text('Hike'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Casual transport: Hike'), findsOneWidget);
    await tester.tap(find.byTooltip('Route options'));
    await tester.pumpAndSettle();
    expect(find.text('Route options'), findsOneWidget);
    await tester.tapAt(const Offset(390, 180));
    await tester.pumpAndSettle();
    expect(find.text('Route options'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
