import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' show Point;

import 'package:chatterloop_app/core/design/theme_provider.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/location/device_location.dart';
import 'package:chatterloop_app/core/location/map_navigation_audio.dart';
import 'package:chatterloop_app/core/requests/event_api.dart';
import 'package:chatterloop_app/core/requests/map_directions_api.dart';
import 'package:chatterloop_app/core/requests/map_items_api.dart';
import 'package:chatterloop_app/core/utils/map_feed_prefs.dart';
import 'package:chatterloop_app/core/utils/map_theme_store.dart';
import 'package:chatterloop_app/models/map_theme.dart';
import 'package:chatterloop_app/models/user_models/user_auth_model.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_destination_overlay.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_directions_view.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_items_controller.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_items_widgets.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_location_overlays.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_road_snap.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_style.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_view.dart';
import 'package:chatterloop_app/views/shell/map_feed_tab_bar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _LocationPlatform extends GeolocatorPlatform {
  final positions = StreamController<Position>.broadcast();
  final services = StreamController<ServiceStatus>.broadcast();
  LocationPermission permission = LocationPermission.denied;
  bool serviceEnabled = true;
  int permissionRequests = 0;

  @override
  Future<LocationPermission> checkPermission() async => permission;

  @override
  Future<LocationPermission> requestPermission() async {
    permissionRequests++;
    return permission = LocationPermission.whileInUse;
  }

  @override
  Future<bool> isLocationServiceEnabled() async => serviceEnabled;

  @override
  Stream<ServiceStatus> getServiceStatusStream() => services.stream;

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      positions.stream;
}

class _MapPlatform extends MapLibreMethodChannel {
  bool _created = false;

  @override
  Widget buildView(
    Map<String, dynamic> params,
    OnPlatformViewCreatedCallback onCreated,
    Set<Factory<OneSequenceGestureRecognizer>>? recognizers,
  ) {
    if (!_created) {
      _created = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => onCreated(0));
    }
    return const SizedBox.expand();
  }
}

class _RecordingNavigationAudio extends MapNavigationAudio {
  final prompts = <String>[];

  @override
  bool get loaded => true;

  @override
  Future<bool> playGuidance(String instruction) async {
    prompts.add(instruction);
    return true;
  }
}

class _EditableMapItems extends MapItemsApi {
  _EditableMapItems() : super(client: Dio());

  static const source =
      MapItemSource('maya', 'Maya Santos', 'maya', null, false, true, false);
  static const cafe = MapItemIcon('cafe', 'Café', 'local_cafe', null);
  static const mountain = MapItemIcon('mountain', 'Mountain', 'terrain', null);

  MapItem? item = const MapItem(
    'pin-a',
    MapPlace('Old stop', 'Manila', LatLng(14.6, 121)),
    'Old description',
    cafe,
    MapItemAudience.private,
    source,
    true,
  );
  bool failNextSave = true;
  bool delayViewport = false;
  List<MapPlace> places = const [];
  List<MapEventPin> events = const [];
  final viewportReply = Completer<MapItemsViewport>();

  @override
  Future<MapItemSources> sources(CancelToken cancel) async =>
      (personal: source, realms: <MapItemSource>[]);

  @override
  Future<List<MapItemIcon>> icons(CancelToken cancel) async => [cafe, mountain];

  @override
  Future<MapItemPage> list(
          Map<String, Object> filter, int page, CancelToken cancel) async =>
      (items: [if (item case final value?) value], more: false);

  @override
  Future<MapItemsViewport> viewport(
      LatLngBounds bounds, double zoom, String? handle, CancelToken cancel,
      {List<LatLng>? footprint, bool includeEvents = false}) async {
    if (delayViewport) return viewportReply.future;
    return (
      items: [if (item case final value?) value],
      places: places,
      events: events,
      source: source
    );
  }

  @override
  Future<MapItem> save({
    required MapPlace place,
    required String requestId,
    required String name,
    required String description,
    required String icon,
    bool? useCustomPlaceIcon,
    required MapItemAudience audience,
    MapItemPriority priority = MapItemPriority.low,
    String? owner,
    MapItem? existing,
  }) async {
    if (failNextSave) {
      failNextSave = false;
      throw StateError('Simulated save failure');
    }
    return item = MapItem(
      existing!.id,
      MapPlace(name, place.address, place.point),
      description,
      icon == mountain.key ? mountain : cafe,
      audience,
      source,
      true,
      priority: priority,
    );
  }

  @override
  Future<void> delete(MapItem value) async => item = null;
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
      'Event venue keeps its marker until chosen from search or bookmarks',
      (tester) async {
    final original = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = _MapPlatform.new;
    addTearDown(() => MapLibrePlatform.createInstance = original);
    const channel = MethodChannel('plugins.flutter.io/maplibre_gl_0');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      return switch (call.method) {
        'map#getVisibleRegion' => {
            'sw': [14.58, 120.98],
            'ne': [14.62, 121.02]
          },
        'map#toScreenLocationBatch' => Float64List.fromList([
            for (var i = 0;
                i < (call.arguments['coordinates'] as Float64List).length;
                i += 2) ...[190.0, 365.0],
          ]),
        _ => null,
      };
    });
    addTearDown(() =>
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

    const venue =
        MapPlace('Harbor Coffee', 'Manila', LatLng(14.6, 121), placeId: 'cafe');
    const host = EventHost(name: 'Maya Santos', type: 'user');
    const pin = MapEventPin(
        id: 'cafe',
        point: LatLng(14.6, 121),
        placeId: 'cafe',
        host: host,
        main: true,
        events: [
          CalendarEvent(
              id: 'event', title: 'Morning ride', host: host, joined: true)
        ]);
    final api = _EditableMapItems()
      ..places = [venue]
      ..events = [pin];
    final items = MapFeedItemsController(api, null);
    addTearDown(items.dispose);
    late MapLibreMapController map;
    const size = Size(390, 840);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: MapLibreMap(
      initialCameraPosition:
          const CameraPosition(target: LatLng(14.6, 121), zoom: 17),
      onMapCreated: (controller) => map = controller,
    ))));
    await tester.pumpAndSettle();
    items.refresh(map, () {});
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();

    items.project(map, size, 1, EdgeInsets.zero, focusedPlace: venue);
    await tester.pumpAndSettle();
    expect(items.projectedEvents.value.single.pin.id, pin.id);
    expect(items.projectedEvents.value.single.atEdge, isTrue);
    expect(items.projectedPlaces.value, isEmpty);
    expect(items.projected.value, isEmpty);

    items.project(map, size, 1, EdgeInsets.zero,
        focusedPlace: venue, preferVenueMarker: true);
    await tester.pumpAndSettle();
    expect(items.projectedEvents.value, isEmpty);
    expect(items.projectedPlaces.value.single.place.placeId, 'cafe');
    expect(items.projected.value, isEmpty);

    items.selected = api.item;
    items.project(map, size, 1, EdgeInsets.zero,
        focusedPlace: api.item!.destination, preferVenueMarker: true);
    await tester.pumpAndSettle();
    expect(items.projectedEvents.value, isEmpty);
    expect(items.projectedPlaces.value, isEmpty);
    expect(items.projected.value.single.item.id, api.item!.id);
  });

  testWidgets('a saved edit replaces the focused pin and closes the editor',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 850);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final original = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = _MapPlatform.new;
    addTearDown(() => MapLibrePlatform.createInstance = original);
    final api = _EditableMapItems();
    const channel = MethodChannel('plugins.flutter.io/maplibre_gl_0');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      return switch (call.method) {
        'map#update' => {
            'bearing': 0.0,
            'tilt': 0.0,
            'zoom': 17.0,
            'target': [14.6, 121.0]
          },
        'map#getVisibleRegion' => {
            'sw': [14.58, 120.98],
            'ne': [14.62, 121.02]
          },
        'map#toScreenLocation' => {'x': 190.0, 'y': 365.0},
        'map#toScreenLocationBatch' => Float64List.fromList([
            for (var i = 0;
                i < (call.arguments['coordinates'] as Float64List).length;
                i += 2) ...[190.0, 365.0],
          ]),
        _ => null,
      };
    });
    addTearDown(() =>
        binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(
        theme: buildCLTheme(Brightness.light),
        home: MapFeedView(itemsApi: api, scopeHandle: 'maya'),
      ));
      await tester.pumpAndSettle();
      tester
          .widget<MapLibreMap>(find.byType(MapLibreMap))
          .onStyleLoadedCallback!();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Old stop'));
      await tester.pumpAndSettle();
      final oldPin = find.byTooltip('Old stop');
      expect(oldPin, findsOneWidget);
      await tester.tap(find.text('Edit place'));
      await tester.pumpAndSettle();
      final editor = find.byType(SaveMapPlacePanel);
      final fields =
          find.descendant(of: editor, matching: find.byType(TextField));
      await tester.enterText(fields.first, 'Updated stop');
      await tester.enterText(fields.last, 'Updated description');
      await tester.tap(find.byTooltip('Mountain'));
      await tester.pumpAndSettle();
      final save = find.text('Save changes');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(editor, findsOneWidget);
      expect(find.text('Couldn’t save this place.'), findsOneWidget);
      expect(oldPin, findsOneWidget);

      api.delayViewport = true;
      await tester.ensureVisible(save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(editor, findsNothing);
      expect(find.text('Updated stop'), findsOneWidget);
      expect(find.text('Updated description'), findsOneWidget);
      final newPin = find.byTooltip('Updated stop');
      expect(find.descendant(of: newPin, matching: find.byIcon(Icons.terrain)),
          findsOneWidget);
      expect(oldPin, findsNothing);

      await tester.tap(find.text('Edit place'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextField, 'Updated stop'), findsOneWidget);
      final delete = find.text('Delete place');
      await tester.ensureVisible(delete);
      await tester.tap(delete);
      await tester.pumpAndSettle();
      final confirm = find.text('Delete');
      await tester.ensureVisible(confirm);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(newPin, findsNothing);
      expect(editor, findsNothing);
      api.viewportReply
          .complete((items: <MapItem>[], places: const <MapPlace>[], events: const <MapEventPin>[], source: _EditableMapItems.source));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
        () => MockClient((_) async =>
            http.Response('{"version":8,"sources":{},"layers":[]}', 200)));
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  test('restores only valid permission and clears location when disabled',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    SharedPreferences.setMockInitialValues({'map_feed_enable_tester': true});
    final previous = GeolocatorPlatform.instance;
    final platform = _LocationPlatform();
    GeolocatorPlatform.instance = platform;
    final location = DeviceLocationController()..setAccount('tester');
    addTearDown(() async {
      location.dispose();
      await platform.positions.close();
      await platform.services.close();
      GeolocatorPlatform.instance = previous;
      debugDefaultTargetPlatformOverride = null;
    });

    await Future<void>.delayed(Duration.zero);
    expect(location.enabled, isFalse);
    expect(await MapFeedPrefs.readEnable('tester'), isFalse);
    expect(platform.permissionRequests, 0);

    await location.setEnabled(true);
    expect(platform.permissionRequests, 1);
    expect(location.enabled, isTrue);
    platform.positions.add(Position(
      latitude: 14.6,
      longitude: 121,
      timestamp: DateTime.now(),
      accuracy: 8,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 12,
      speedAccuracy: 0,
    ));
    await Future<void>.delayed(Duration.zero);
    expect(location.position.value?.latitude, 14.6);
    expect(await MapFeedPrefs.readLastLocation('tester'), [14.6, 121]);

    platform.serviceEnabled = false;
    platform.services.add(ServiceStatus.disabled);
    await Future<void>.delayed(Duration.zero);
    expect(location.enabled, isFalse);
    expect(location.position.value, isNull);
    expect(await MapFeedPrefs.readEnable('tester'), isFalse);

    platform.serviceEnabled = true;
    await location.setEnabled(true);
    expect(location.enabled, isTrue);
    expect(platform.permissionRequests, 1);
    await location.setEnabled(false);
    expect(platform.positions.hasListener, isFalse);
  });

  test('follow zoom changes gradually and keeps road detail at highway speed',
      () {
    expect(mapFeedSpeedKmh(-1), isNull);
    expect(mapFeedSpeedKmh(10), 36);
    expect([null, 0.0, 5.0, 25.0, 100.0, 105.0, 150.0].map(mapFeedFollowZoom),
        [17.0, 18.0, 18.0, 17.75, 16.8125, 16.75, 16.75]);
    expect(
        mapFeedFollowZoom(24) - mapFeedFollowZoom(26), closeTo(0.025, 0.001));
  });

  test('driving snaps only to nearby roads compatible with the GPS heading',
      () {
    final fix = Position(
      latitude: 14.5995,
      longitude: 120.9842,
      timestamp: DateTime(2026),
      accuracy: 8,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 90,
      headingAccuracy: 2,
      speed: 12,
      speedAccuracy: 1,
      hasHeading: true,
      hasSpeed: true,
    );
    Map<String, Object> road(double latitude, String kind, {int oneWay = 0}) =>
        {
          'geometry': {
            'type': 'LineString',
            'coordinates': [
              [120.98, latitude],
              [120.99, latitude]
            ],
          },
          'properties': {'class': kind, 'oneway': oneWay},
        };
    final footpath = road(14.5995, 'path');
    final opposite = road(14.59952, 'primary', oneWay: -1);
    final distant = road(14.6005, 'primary');
    expect(matchMapFeedRoad(fix, [footpath, opposite, distant]), isNull);
    final selected = matchMapFeedRoad(
      fix,
      [footpath, opposite, distant, road(14.59958, 'primary', oneWay: 1)],
    );
    expect(selected?.latitude, closeTo(14.59958, .0000001));
    expect(selected?.longitude, closeTo(120.9842, .0000001));
  });

  test('background session survives Home and the notification stops it',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({'map_feed_enable_tester': true});
    final previous = GeolocatorPlatform.instance;
    final platform = _LocationPlatform()
      ..permission = LocationPermission.whileInUse;
    GeolocatorPlatform.instance = platform;
    final messenger = binding.defaultBinaryMessenger;
    const channel = MethodChannel('chatterloop/background_location');
    final serviceCalls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      serviceCalls.add(call.method);
      return null;
    });
    Future<void> lifecycle(AppLifecycleState state) =>
        messenger.handlePlatformMessage('flutter/lifecycle',
            const StringCodec().encodeMessage('$state'), (_) {});
    await lifecycle(AppLifecycleState.resumed);
    final location = DeviceLocationController()..setAccount('tester');
    addTearDown(() async {
      location.dispose();
      await platform.positions.close();
      await platform.services.close();
      GeolocatorPlatform.instance = previous;
      debugDefaultTargetPlatformOverride = null;
      await lifecycle(AppLifecycleState.resumed);
    });

    await Future<void>.delayed(Duration.zero);
    expect(location.enabled, isTrue);
    expect(location.backgroundEnabled, isFalse);
    expect(serviceCalls, isEmpty);

    await location.setBackgroundEnabled(true);
    await messenger.handlePlatformMessage(channel.name,
        const StandardMethodCodec().encodeSuccessEnvelope(true), (_) {});
    await lifecycle(AppLifecycleState.paused);
    final fix = Position(
      latitude: 14.6,
      longitude: 121,
      timestamp: DateTime.now(),
      accuracy: 8,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );
    platform.positions.add(fix);
    await Future<void>.delayed(Duration.zero);
    expect(location.position.value, fix);

    await lifecycle(AppLifecycleState.resumed);
    await Future<void>.delayed(Duration.zero);
    expect(serviceCalls, ['listen']);
    expect(location.position.value, fix);

    await lifecycle(AppLifecycleState.paused);
    await messenger.handlePlatformMessage(channel.name,
        const StandardMethodCodec().encodeSuccessEnvelope(false), (_) {});
    await Future<void>.delayed(Duration.zero);
    expect(location.enabled, isFalse);
    expect(location.backgroundEnabled, isFalse);
    expect(location.position.value, isNull);
    expect(serviceCalls, ['listen', 'cancel']);
    expect(await MapFeedPrefs.readEnable('tester'), isFalse);
    expect(platform.positions.hasListener, isFalse);
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('follow framing reserves space for the visible location cards', () {
    expect(mapFeedFollowInsets(showProfile: false, showSpeed: false),
        EdgeInsets.zero);
    expect(mapFeedFollowInsets(showProfile: true, showSpeed: false),
        const EdgeInsets.only(right: 190, bottom: 110));
    expect(mapFeedFollowInsets(showProfile: false, showSpeed: true),
        const EdgeInsets.only(left: 112, top: 44));
    expect(mapFeedFollowInsets(showProfile: true, showSpeed: true),
        const EdgeInsets.only(right: 78, bottom: 66));
    expect(
        mapFeedFollowInsets(
            showProfile: true, showSpeed: true, floatingPin: true),
        const EdgeInsets.only(top: 46, right: 78, bottom: 66));
  });

  testWidgets('map tab bar starts visible and slides over a fixed viewport',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(280, 300);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'map_feed_enable_tester': true});
    final previousLocationPlatform = GeolocatorPlatform.instance;
    final previousMapPlatform = MapLibrePlatform.createInstance;
    final platform = _LocationPlatform()
      ..permission = LocationPermission.whileInUse;
    GeolocatorPlatform.instance = platform;
    MapLibrePlatform.createInstance = _MapPlatform.new;
    final mapCalls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/maplibre_gl_0'),
      (call) async {
        mapCalls.add(call);
        if (call.method == 'layer#setProperties' &&
            call.arguments['layerId'] == mapFeedBuildingsLayer) {
          throw PlatformException(code: 'UNSUPPORTED_LAYER_TYPE');
        }
        return null;
      },
    );
    const backgroundChannel = MethodChannel('chatterloop/background_location');
    final backgroundCalls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      backgroundChannel,
      (call) async {
        backgroundCalls.add(call.method);
        return null;
      },
    );
    final screenWakeCalls = <bool>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('chatterloop/map_display'),
      (call) async => screenWakeCalls.add(call.arguments as bool),
    );
    final location = DeviceLocationController()..setAccount('tester');
    final themeFiles = Directory.systemTemp.createTempSync('map-theme-frame-');
    addTearDown(() => themeFiles.deleteSync(recursive: true));
    final theme = ThemeController(
        mapThemeStore: MapThemeStore(supportDirectory: () async => themeFiles));
    var localTime = DateTime(2026, 12, 14, 17, 59, 58);
    var homeTaps = 0;
    addTearDown(() {
      location.dispose();
      theme.dispose();
      unawaited(platform.positions.close());
      unawaited(platform.services.close());
      GeolocatorPlatform.instance = previousLocationPlatform;
      MapLibrePlatform.createInstance = previousMapPlatform;
    });

    await http.runWithClient(() async {
      await tester.pumpWidget(ThemeScope(
        notifier: theme,
        child: DeviceLocationScope(
          notifier: location,
          child: AnimatedBuilder(
            animation: theme,
            builder: (context, _) => MaterialApp(
              theme: buildCLTheme(Brightness.light),
              darkTheme: buildCLTheme(Brightness.dark),
              themeMode: theme.mode,
              home: MapFeedTabBar(
                content: MapFeedView(now: () => localTime),
                bar: Material(
                  child: SizedBox(
                    height: MapFeedTabBar.barHeight,
                    child: IconButton(
                      icon: const Icon(Icons.home),
                      onPressed: () => homeTaps++,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(screenWakeCalls, [true]);
      await tester.tap(find.text('Search for a place'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'Alabang');
      tester.view.physicalSize = const Size(360, 280);
      await tester.pump();
      final rotatedSearch = tester.widget<TextField>(find.byType(TextField));
      expect(rotatedSearch.controller?.text, 'Alabang');
      expect(rotatedSearch.focusNode?.hasFocus, isTrue);
      await tester.tap(find.byTooltip('Close search'));
      tester.view.physicalSize = const Size(280, 300);
      await tester.pumpAndSettle();
      final map = find.byType(MapLibreMap);
      final mapView = tester.widget<MapLibreMap>(map);
      final mapState = tester.state(map);
      final viewport = tester.getRect(map);
      final portraitTheme = find.byTooltip('Switch to dark theme');
      final expandedTheme = tester.getCenter(portraitTheme);
      final expandedInfo = mapView.attributionButtonMargins!.y;
      num infoInset() =>
          tester.widget<MapLibreMap>(map).attributionButtonMargins!.y;
      final home = find.byIcon(Icons.home).hitTestable();
      expect(home, findsOneWidget);
      expect(find.byIcon(Icons.speed), findsNothing);
      await tester.tap(home);
      expect(homeTaps, 1);
      await tester.tap(find.byTooltip('Hide tabs'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getCenter(portraitTheme).dy,
          closeTo(expandedTheme.dy + MapFeedTabBar.barHeight / 2, .01));
      expect(infoInset(),
          closeTo(expandedInfo - MapFeedTabBar.barHeight / 2, .01));
      await tester.pumpAndSettle();
      expect(home, findsNothing);
      expect(tester.getRect(map), viewport);
      expect(tester.state(map), same(mapState));
      expect(tester.widget<MapLibreMap>(map).styleString, mapView.styleString);
      expect(tester.getCenter(portraitTheme).dy,
          expandedTheme.dy + MapFeedTabBar.barHeight);
      expect(infoInset(), expandedInfo - MapFeedTabBar.barHeight);
      await tester.tap(find.byTooltip('Show tabs'));
      await tester.pumpAndSettle();
      expect(home, findsOneWidget);
      expect(tester.getRect(map), viewport);
      expect(tester.state(map), same(mapState));
      expect(tester.getCenter(portraitTheme), expandedTheme);
      expect(infoInset(), expandedInfo);
      final building = (jsonDecode(mapView.styleString)['layers'] as List)
          .singleWhere((layer) => layer['id'] == mapFeedBuildingsLayer);
      expect(building['layout']['visibility'], 'none');
      expect(building['paint']['fill-extrusion-opacity'], isNot(0));
      tester
          .widget<MapLibreMap>(find.byType(MapLibreMap))
          .onStyleLoadedCallback!();
      await tester.pumpAndSettle();
      await tester.tap(find.text('2D'));
      await tester.pumpAndSettle();
      expect(find.text('3D'), findsOneWidget);
      final visibility = mapCalls.where((call) =>
          call.method == 'layer#setVisibility' &&
          call.arguments['layerId'] == mapFeedBuildingsLayer);
      expect(visibility.single.arguments, {
        'layerId': mapFeedBuildingsLayer,
        'visible': true,
      });
      expect(
          mapCalls
              .where((call) => call.method == 'camera#animate')
              .single
              .arguments['duration'],
          450);
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      expect(find.text('2D'), findsOneWidget);
      expect(
          visibility.map((call) => call.arguments['visible']), [true, false]);
      expect(
          mapCalls
              .where((call) => call.method == 'camera#animate')
              .map((call) => call.arguments['cameraUpdate']),
          [
            ['tiltTo', 60.0],
            ['tiltTo', 0.0],
          ]);

      // The same map button cycles through both location modes and off.
      Future<void> tapLocation(IconData icon) async {
        await tester.runAsync(() async {
          await tester.tap(find.byIcon(icon));
          await Future<void>.delayed(Duration.zero);
        });
        await tester.pumpAndSettle();
      }

      await tapLocation(Icons.location_on);
      expect(location.backgroundEnabled, isTrue);
      expect(find.byIcon(Icons.pin_drop), findsOneWidget);
      expect(backgroundCalls, ['listen']);

      await tapLocation(Icons.pin_drop);
      expect(location.enabled, isFalse);
      expect(find.byIcon(Icons.location_off), findsOneWidget);
      expect(backgroundCalls, ['listen', 'cancel']);

      await tapLocation(Icons.location_off);
      expect(location.enabled, isTrue);
      expect(location.backgroundEnabled, isFalse);
      expect(find.byIcon(Icons.location_on), findsOneWidget);

      final rail = find.byType(SingleChildScrollView);
      final scroller =
          find.descendant(of: rail, matching: find.byType(Scrollable));
      final themePosition = tester.getCenter(portraitTheme);
      expect(tester.widget<SingleChildScrollView>(rail).scrollDirection,
          Axis.vertical);
      expect(tester.state<ScrollableState>(scroller).position.maxScrollExtent,
          greaterThan(0));
      await tester.drag(rail, const Offset(0, -100));
      await tester.pumpAndSettle();
      expect(tester.state<ScrollableState>(scroller).position.pixels,
          greaterThan(0));
      expect(tester.getCenter(portraitTheme), themePosition);
      expect(
          tester.getRect(portraitTheme).bottom, 292 - MapFeedTabBar.barHeight);
      final margins = tester
          .widget<MapLibreMap>(find.byType(MapLibreMap))
          .attributionButtonMargins!;
      expect(margins.x, 8);
      expect(margins.y, 8 + MapFeedTabBar.barHeight);
      expect(tester.widget<MapLibreMap>(map).attributionButtonPosition,
          AttributionButtonPosition.bottomLeft);

      tester.view.physicalSize = const Size(270, 240);
      await tester.pumpAndSettle();
      expect(tester.widget<SingleChildScrollView>(rail).scrollDirection,
          Axis.horizontal);
      final landscapeTheme = tester.getCenter(portraitTheme);
      expect(landscapeTheme.dy, tester.getCenter(find.text('2D')).dy);
      expect(tester.state<ScrollableState>(scroller).position.maxScrollExtent,
          greaterThan(0));
      await tester.drag(rail, const Offset(-100, 0));
      await tester.pumpAndSettle();
      expect(tester.state<ScrollableState>(scroller).position.pixels,
          greaterThan(0));
      final scrolledTheme = tester.getCenter(portraitTheme);
      expect(scrolledTheme.dy, landscapeTheme.dy);
      expect(scrolledTheme.dx, lessThan(landscapeTheme.dx));
      final landscapeViewport = tester.getRect(map);
      await tester.tap(find.byTooltip('Hide tabs'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getCenter(portraitTheme), scrolledTheme);
      expect(infoInset(), closeTo(8 + MapFeedTabBar.barHeight / 2, .01));
      await tester.pumpAndSettle();
      expect(tester.getCenter(portraitTheme), scrolledTheme);
      expect(infoInset(), 8);
      expect(tester.getRect(map), landscapeViewport);
      expect(tester.state(map), same(mapState));
      await tester.tap(find.byTooltip('Show tabs'));
      await tester.pumpAndSettle();
      expect(tester.getCenter(portraitTheme), scrolledTheme);
      expect(infoInset(), 8 + MapFeedTabBar.barHeight);

      tester.state<ScrollableState>(scroller).position.jumpTo(0);
      await tester.pumpAndSettle();
      await tester.tap(find.text('2D'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(portraitTheme);
      await tester.pumpAndSettle();
      await tester.tap(portraitTheme);
      await tester.pumpAndSettle();
      expect(theme.mode, ThemeMode.dark);
      expect(find.byTooltip('Switch to light theme'), findsOneWidget);
      tester
          .widget<MapLibreMap>(find.byType(MapLibreMap))
          .onStyleLoadedCallback!();
      await tester.pumpAndSettle();
      expect(find.text('3D'), findsOneWidget);
      expect(visibility.map((call) => call.arguments['visible']),
          [true, false, true, true]);
      await tester.runAsync(() async {
        await theme.mapThemeStore.save(DownloadedMapTheme.fromJson({
          'id': 1,
          'name': 'Local Theme',
          'description': 'A downloaded theme',
          'light_style': {
            'version': 8,
            'name': 'Local Day',
            'sources': {},
            'layers': []
          },
          'dark_style': {
            'version': 8,
            'name': 'Local Night',
            'sources': {},
            'layers': []
          },
        }));
        await theme.setMapFeedTheme(1);
      });
      await tester.pumpAndSettle();
      final localStyle = tester.widget<MapLibreMap>(map);
      expect(jsonDecode(localStyle.styleString)['name'], 'Local Night');
      expect(tester.state(map), same(mapState));
      localStyle.onStyleLoadedCallback!();
      await tester.pumpAndSettle();
      expect(find.text('3D'), findsOneWidget);
      expect(visibility.map((call) => call.arguments['visible']),
          [true, false, true, true, true]);

      await theme.setMapDayNightCycle(true);
      await tester.pumpAndSettle();
      expect(jsonDecode(tester.widget<MapLibreMap>(map).styleString)['name'],
          'Local Day');
      final disabledTheme = find.byTooltip('Day and Night cycle is on');
      expect(disabledTheme, findsOneWidget);
      expect(
          Theme.of(tester.element(disabledTheme)).brightness, Brightness.light);
      expect(Theme.of(tester.element(find.byType(MapFeedTabBar))).brightness,
          Brightness.dark);
      await tester.tap(disabledTheme);
      await tester.pumpAndSettle();
      expect(theme.mode, ThemeMode.dark);
      localTime = DateTime(2026, 12, 14, 18);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(jsonDecode(tester.widget<MapLibreMap>(map).styleString)['name'],
          'Local Night');
      await theme.setMapDayNightCycle(false);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Switch to light theme'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(screenWakeCalls, [true, false]);
    },
        () => MockClient((_) async =>
            http.Response('{"version":8,"sources":{},"layers":[]}', 200)));
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets(
      'GPS fixes glide the marker and follow camera together without rebuilding the map',
      (tester) async {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(420, 700);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'map_feed_enable_tester': true});
    final previousLocationPlatform = GeolocatorPlatform.instance;
    final previousMapPlatform = MapLibrePlatform.createInstance;
    final platform = _LocationPlatform()
      ..permission = LocationPermission.whileInUse;
    GeolocatorPlatform.instance = platform;
    MapLibrePlatform.createInstance = _MapPlatform.new;
    final calls = <MethodCall>[];
    var roads = <String>[];
    var locationProjection = const Offset(180, 200);
    var destinationProjection = const Offset(260, 320);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/maplibre_gl_0'),
      (call) async {
        calls.add(call);
        return switch (call.method) {
          'map#toScreenLocation' => {
              'x': locationProjection.dx,
              'y': locationProjection.dy,
            },
          'map#toScreenLocationBatch' => Float64List.fromList([
              locationProjection.dx,
              locationProjection.dy,
              destinationProjection.dx,
              destinationProjection.dy,
            ]),
          'map#toLatLng' => {'latitude': 14.5512, 'longitude': 121.0519},
          'map#queryRenderedFeatures' => {'features': roads},
          _ => null,
        };
      },
    );
    final location = DeviceLocationController()..setAccount('tester');
    final theme = ThemeController();
    final navigationAudio = _RecordingNavigationAudio();
    addTearDown(navigationAudio.dispose);
    addTearDown(() {
      location.dispose();
      theme.dispose();
      unawaited(platform.positions.close());
      unawaited(platform.services.close());
      GeolocatorPlatform.instance = previousLocationPlatform;
      MapLibrePlatform.createInstance = previousMapPlatform;
    });

    await http.runWithClient(() async {
      await tester.pumpWidget(ThemeScope(
        notifier: theme,
        child: DeviceLocationScope(
          notifier: location,
          child: MaterialApp(
            theme: buildCLTheme(Brightness.light),
            home: MapNavigationAudioScope(
              notifier: navigationAudio,
              child: const MapFeedView(),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final mapFinder = find.byType(MapLibreMap);
      expect(tester.widget<MapLibreMap>(mapFinder).initialCameraPosition.zoom, 17);
      tester.widget<MapLibreMap>(mapFinder).onStyleLoadedCallback!();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Auto Focus. Tap for Free Roam.'), findsOneWidget);
      expect(
          tester.widget<MapLibreMap>(mapFinder).scrollGesturesEnabled, isTrue);
      await tester.tap(find.text('2D'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.speed), findsNothing);
      await tester.tap(find.byTooltip('Map mode. Casual'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Driving'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Show speed'));
      await tester.pumpAndSettle();
      LatLng? previousTarget;
      ({double zoom, double heading, double tilt})? previousCamera;

      Map<String, dynamic> markerData() => jsonDecode(calls
          .lastWhere((call) => call.method == 'source#setGeoJson')
          .arguments['geojson']);

      for (final (speed, longitude, heading, zoom, tilt, following) in [
        (25, 120.9842, 42.0, 17.75, 60.0, true),
        (110, 120.9852, 51.0, 16.75, 60.0, true),
        (0, 120.9857, 53.0, 18.0, 60.0, true),
        (25, 120.9862, 54.0, 17.75, 60.0, false),
      ]) {
        if (!following) {
          await tester.tap(find.byTooltip('Auto Focus. Tap for Free Roam.'));
          await tester.pumpAndSettle();
          expect(tester.widget<MapLibreMap>(mapFinder).tiltGesturesEnabled,
              isTrue);
        }
        final mapBeforeFix = tester.widget<MapLibreMap>(mapFinder);
        const latitude = 14.5995;
        final target = LatLng(latitude, longitude);
        calls.clear();
        platform.positions.add(Position(
          latitude: latitude,
          longitude: longitude,
          timestamp: DateTime.now(),
          accuracy: 6,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: heading,
          headingAccuracy: 2,
          hasHeading: true,
          speed: speed / 3.6,
          speedAccuracy: 1,
          hasSpeed: true,
        ));
        if (previousTarget != null) {
          await tester.pump();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 225));

          final halfway =
              markerData()['features'].single['geometry']['coordinates'][0];
          expect(
              halfway,
              closeTo(
                  (previousTarget.longitude + target.longitude) / 2, 0.000001));
          final projection =
              calls.lastWhere((call) => call.method == 'map#toScreenLocation');
          expect(projection.arguments['longitude'], closeTo(halfway, 0.000001));
          if (following) {
            final camera =
                calls.lastWhere((call) => call.method == 'camera#move');
            final frame = camera.arguments['cameraUpdate'][1];
            final previous = previousCamera!;
            expect(frame['target'][1], closeTo(halfway, 0.000001));
            expect(
                frame['zoom'], closeTo((previous.zoom + zoom) / 2, 0.000001));
            expect(frame['bearing'],
                closeTo((previous.heading + heading) / 2, 0.000001));
            expect(
                frame['tilt'], closeTo((previous.tilt + tilt) / 2, 0.000001));
          }
        }
        await tester.pumpAndSettle();
        expect(tester.widget<MapLibreMap>(mapFinder), same(mapBeforeFix));
        expect(find.text('$speed km/h'), findsOneWidget);
        expect(
            markerData(),
            mapFeedLocationData(
                latitude: latitude,
                longitude: target.longitude,
                following: following));
        if (following) {
          final camera =
              calls.lastWhere((call) => call.method == 'camera#move');
          expect(camera.arguments['cameraUpdate'], [
            'newCameraPosition',
            {
              'target': target.toJson(),
              'bearing': heading,
              'tilt': tilt,
              'zoom': zoom,
            }
          ]);
        } else {
          expect(calls.where((call) => call.method.startsWith('camera#')),
              isEmpty);
        }
        if (speed == 25 && following) {
          // Once the native tilt finishes, Follow must continue from that
          // pitch instead of replaying the transition from its previous pose.
          for (final (button, pitch) in [('3D', 0.0), ('2D', tilt)]) {
            calls.clear();
            await tester.tap(find.text(button));
            await tester.pumpAndSettle();
            expect(
              calls
                  .where((call) => call.method == 'camera#animate')
                  .map((call) => call.arguments['cameraUpdate']),
              [
                ['tiltTo', pitch]
              ],
            );
            expect(
              calls
                  .where((call) => call.method == 'camera#move')
                  .map((call) => call.arguments['cameraUpdate'][1]['tilt']),
              everyElement(closeTo(pitch, .000001)),
            );
          }
        }
        previousTarget = target;
        previousCamera = (zoom: zoom, heading: heading, tilt: tilt);
      }

      // Auto Focus leaves map gestures enabled. The timer alone never moves
      // the camera, and a new gesture restarts the countdown.
      await tester.tap(find.byTooltip('Free Roam. Tap to follow.'));
      await tester.pumpAndSettle();
      expect(
          tester.widget<MapLibreMap>(mapFinder).scrollGesturesEnabled, isFalse);
      await tester.tap(find.byTooltip('Follow. Tap for Auto Focus.'));
      await tester.pumpAndSettle();
      expect(
          tester.widget<MapLibreMap>(mapFinder).scrollGesturesEnabled, isTrue);
      final mapCenter = tester.getCenter(mapFinder);
      await tester.dragFrom(mapCenter, const Offset(0, -60));
      await tester.pump(const Duration(seconds: 3));
      await tester.dragFrom(mapCenter, const Offset(0, 60));
      calls.clear();

      Future<void> fix(double longitude) async {
        platform.positions.add(Position(
          latitude: 14.5995,
          longitude: longitude,
          timestamp: DateTime.now(),
          accuracy: 6,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 54,
          headingAccuracy: 2,
          speed: 6,
          speedAccuracy: 1,
          hasSpeed: true,
        ));
        await tester.pumpAndSettle();
      }

      await tester.pump(const Duration(seconds: 3));
      await fix(120.9872);
      expect(calls.where((call) => call.method == 'camera#move'), isEmpty);
      await tester.pump(const Duration(seconds: 2));
      expect(calls.where((call) => call.method == 'camera#move'), isEmpty);
      await fix(120.9882);
      final lastFrame = calls.lastWhere((call) => call.method == 'camera#move');
      expect(lastFrame.arguments['cameraUpdate'][1]['target'],
          [14.5995, 120.9882]);
      expect(
          tester.widget<MapLibreMap>(mapFinder).scrollGesturesEnabled, isTrue);

      roads = [
        jsonEncode({
          'properties': {'class': 'minor'},
          'geometry': {
            'type': 'LineString',
            'coordinates': [
              [120.98, 14.59954],
              [121, 14.59954]
            ],
          },
        })
      ];
      await fix(120.98825);
      expect(markerData()['features'].single['geometry']['coordinates'][1],
          closeTo(14.59954, .0000001));
      expect(
          calls
              .lastWhere((call) => call.method == 'camera#move')
              .arguments['cameraUpdate'][1]['target'][0],
          closeTo(14.59954, .0000001));
      calls.clear();
      await tester.tap(find.byTooltip('Map mode. Driving'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Casual'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.speed), findsNothing);
      expect(markerData()['features'].single['geometry']['coordinates'][1],
          14.5995);
      expect(calls.where((call) => call.method == 'map#queryRenderedFeatures'),
          isEmpty);

      final directions = tester
          .widget<MapFeedDirectionsView>(find.byType(MapFeedDirectionsView))
          .directions;
      Map<dynamic, dynamic> lastOverview() => calls
          .lastWhere((call) => call.method == 'camera#animate')
          .arguments['cameraUpdate'][1] as Map;
      directions.selectPlace(
          const MapPlace('Alabang', 'Muntinlupa', LatLng(14.42, 121.04)));
      await tester.pumpAndSettle();
      expect(lastOverview()['tilt'], mapFeedDefault3DTilt);
      expect(find.byIcon(Icons.flag_rounded), findsOneWidget);
      final overlays = tester
          .widgetList<Stack>(find.ancestor(
            of: find.byType(MapFeedDestinationOverlay),
            matching: find.byType(Stack),
          ))
          .firstWhere((stack) => stack.children.any((child) =>
              child is Positioned && child.child is MapFeedDestinationOverlay));
      expect(
        overlays.children
            .map((child) => child is Positioned ? child.child : child),
        containsAllInOrder([
          isA<MapFeedDestinationOverlay>(),
          isA<ValueListenableBuilder<Position?>>(),
        ]),
      );
      expect(
          find.descendant(
            of: find.byType(MapFeedDestinationOverlay),
            matching: find.text('Muntinlupa'),
          ),
          findsOneWidget);
      final destinationOverlay = find.byType(MapFeedDestinationOverlay);
      final destinationCard = find.descendant(
          of: destinationOverlay, matching: find.byType(Material));
      final destinationEdge = find.byTooltip('Focus destination');
      final locationEdge = find.byTooltip('Focus my location');
      final edgeCard = find.descendant(
          of: destinationEdge, matching: find.byType(MapFeedDestinationCard));
      final placeDetails = find.descendant(
          of: destinationOverlay, matching: find.text('Muntinlupa'));
      final mapRect = tester.getRect(mapFinder);
      for (final projected in [
        const Offset(-500, 310),
        const Offset(900, 320),
        const Offset(900, 80),
        const Offset(210, -500),
        const Offset(210, 900),
        const Offset(260, 320),
      ]) {
        destinationProjection = projected;
        tester
            .widget<MapLibreMap>(mapFinder)
            .onCameraMove!(const CameraPosition(target: LatLng(14.42, 121.04)));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.flag_rounded), findsOneWidget);
        if (mapRect.contains(projected)) {
          expect(destinationEdge, findsNothing);
          expect(placeDetails, findsOneWidget);
          expect(tester.getRect(destinationCard).bottomCenter,
              projected - const Offset(0, 7));
        } else {
          expect(placeDetails, findsNothing);
          final card = tester.getRect(edgeCard);
          expect(card.size, const Size(35, 35));
          expect(mapRect.contains(card.center), isTrue);
          if (projected.dx < 0 || projected.dx > mapRect.right) {
            expect(card.center.dx < mapRect.center.dx, projected.dx < 0);
          } else {
            expect(card.center.dy < mapRect.center.dy, projected.dy < 0);
          }
        }
      }
      for (final (zoom, y) in [(18.0, 4367.2078), (19.0, -1237.4020)]) {
        destinationProjection = Offset(210, y);
        final camera = CameraPosition(
            target: const LatLng(14.423, 121.04), zoom: zoom, tilt: 60);
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'plugins.flutter.io/maplibre_gl_0',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('camera#onMove', {'position': camera.toMap()}),
          ),
          (_) {},
        );
        await tester.pumpAndSettle();
        expect(tester.getCenter(destinationEdge).dy,
            greaterThan(mapRect.center.dy));
      }
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'plugins.flutter.io/maplibre_gl_0',
        const StandardMethodCodec()
            .encodeMethodCall(MethodCall('camera#onIdle', {
          'position':
              const CameraPosition(target: LatLng(14.42, 121.04), zoom: 16)
                  .toMap(),
        })),
        (_) {},
      );
      destinationProjection = locationProjection = const Offset(-500, 310);
      tester
          .widget<MapLibreMap>(mapFinder)
          .onCameraMove!(const CameraPosition(target: LatLng(14.42, 121.04)));
      await tester.pumpAndSettle();
      expect(tester.getRect(destinationEdge), tester.getRect(locationEdge));
      for (final marker in [destinationEdge, locationEdge]) {
        expect(
          find.descendant(
              of: marker,
              matching: find.byWidgetPredicate(
                  (widget) => widget is Opacity && widget.opacity == .7)),
          findsOneWidget,
        );
      }
      expect(
        find.descendant(
            of: locationEdge, matching: find.byIcon(Icons.person_outline)),
        findsOneWidget,
      );
      calls.clear();
      await tester.tap(locationEdge);
      await tester.pumpAndSettle();
      expect(lastOverview()['target'], [
        closeTo(14.5995, .005),
        closeTo(120.98825, .005),
      ]);
      locationProjection = const Offset(180, 200);
      tester
          .widget<MapLibreMap>(mapFinder)
          .onCameraMove!(const CameraPosition(target: LatLng(14.42, 121.04)));
      await tester.pumpAndSettle();
      calls.clear();
      await tester.tap(destinationEdge);
      await tester.pumpAndSettle();
      expect(lastOverview()['target'], [
        closeTo(14.42, .005),
        closeTo(121.04, .005),
      ]);
      destinationProjection = const Offset(260, 320);
      locationProjection = const Offset(180, 200);
      tester.widget<MapLibreMap>(mapFinder).onCameraMove!(
          const CameraPosition(target: LatLng(14.5995, 120.98825)));
      await tester.pumpAndSettle();
      expect(locationEdge, findsNothing);
      expect(destinationEdge, findsNothing);
      directions.routes = const [
        MapRoute(
          points: [LatLng(14.5995, 120.9883), LatLng(14.42, 121.04)],
          steps: [],
          meters: 22000,
          seconds: 2500,
          label: 'Recommended',
          reason: '',
          hasTolls: false,
          usesFerry: false,
        ),
      ];
      directions.selectRoute(0);
      await tester.pumpAndSettle();
      final autoFocusOverview = lastOverview();
      expect(autoFocusOverview['tilt'], mapFeedDefault3DTilt);
      expect(autoFocusOverview['bearing'], 0);
      await tester.tap(find.byTooltip('Auto Focus. Tap for Free Roam.'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Free Roam. Tap to follow.'));
      await tester.pumpAndSettle();
      calls.clear();
      directions.selectRoute(0);
      await tester.pumpAndSettle();
      expect(lastOverview(), autoFocusOverview);
      calls.clear();
      await fix(120.9883);
      expect(calls.where((call) => call.method.startsWith('camera#')), isEmpty);

      Iterable<(String, bool)> layerVisibility() => calls
          .where((call) => call.method == 'layer#setVisibility')
          .map((call) => (
                call.arguments['layerId'] as String,
                call.arguments['visible'] as bool,
              ));
      Iterable<(String, bool)> buildingVisibility() =>
          layerVisibility().where((change) => change.$1 != mapFeedLocationSource);
      const showTransparent = [
        (mapFeedBuildingsLayer, false),
        (mapFeedTransparentBuildingsLayer, true),
      ];
      const showOpaque = [
        (mapFeedTransparentBuildingsLayer, false),
        (mapFeedBuildingsLayer, true),
      ];
      expect(buildingVisibility(), isEmpty);
      final style = tester.widget<MapLibreMap>(mapFinder).styleString;
      directions.directionsRequested = true;
      tester
          .widget<MapFeedDirectionsView>(find.byType(MapFeedDirectionsView))
          .onStart();
      await tester.pumpAndSettle();
      expect(directions.guiding, isTrue);
      expect(find.byTooltip('Auto Focus. Tap for Free Roam.'), findsOneWidget);
      expect(
          tester.widget<MapLibreMap>(mapFinder).scrollGesturesEnabled, isTrue);
      expect(placeDetails, findsNothing);
      expect(tester.getSize(destinationCard), const Size(35, 35));
      expect(buildingVisibility(), showTransparent);
      expect(tester.widget<MapLibreMap>(mapFinder).styleString, same(style));
      calls.clear();
      directions.endGuidance();
      await tester.pumpAndSettle();
      expect(buildingVisibility(), showOpaque);

      calls.clear();
      await theme.setMapBuildingTransparency(false);
      directions.startGuidance();
      await tester.pumpAndSettle();
      expect(buildingVisibility(), isEmpty);
      await theme.setMapBuildingTransparency(true);
      await tester.pumpAndSettle();
      expect(buildingVisibility(), showTransparent);

      calls.clear();
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      expect(buildingVisibility(), [(mapFeedTransparentBuildingsLayer, false)]);
      final floatingPin = find.byKey(const ValueKey('floating-location-pin'));
      expect(floatingPin, findsNothing);
      calls.clear();
      await tester.tap(find.text('2D'));
      await tester.pumpAndSettle();
      expect(buildingVisibility(), [(mapFeedTransparentBuildingsLayer, true)]);
      expect(layerVisibility(), isNot(contains((mapFeedLocationSource, false))));
      expect(floatingPin, findsNothing);

      calls.clear();
      await theme.setMapLocationMarker3D(true);
      await tester.pumpAndSettle();
      expect(layerVisibility(), contains((mapFeedLocationSource, false)));
      expect(floatingPin, findsOneWidget);
      expect(tester.getBottomLeft(floatingPin) + const Offset(14, 0),
          tester.getTopLeft(mapFinder) + locationProjection);
      expect(tester.widget<MapLibreMap>(mapFinder).styleString, same(style));

      calls.clear();
      await theme.setMapLocationMarker3D(false);
      await tester.pumpAndSettle();
      expect(layerVisibility(), contains((mapFeedLocationSource, true)));
      expect(floatingPin, findsNothing);

      await theme.setMapLocationMarker3D(true);
      await tester.pumpAndSettle();
      calls.clear();
      await tester.tap(find.text('3D'));
      await tester.pumpAndSettle();
      expect(layerVisibility(), contains((mapFeedLocationSource, true)));
      expect(floatingPin, findsNothing);
      await tester.tap(find.text('2D'));
      await tester.pumpAndSettle();

      calls.clear();
      final destination = directions.destination!.point;
      directions.updatePosition(
        Position(
          latitude: destination.latitude,
          longitude: destination.longitude,
          timestamp: DateTime.now(),
          accuracy: 5,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 0,
          speedAccuracy: 0,
        ),
        foreground: true,
      );
      await tester.pumpAndSettle();
      expect(directions.arrived, isTrue);
      expect(buildingVisibility(), showOpaque);

      final previousRoutes = directions.routes;
      directions.selectPlace(directions.destination!);
      directions.routes = previousRoutes;
      directions.selectRoute(0);
      await tester.pumpAndSettle();
      final pinPoint = tester.getCenter(mapFinder);
      final first = await tester.createGesture();
      await first.down(pinPoint, timeStamp: const Duration(seconds: 1));
      await first.up(timeStamp: const Duration(milliseconds: 1040));
      final second = await tester.createGesture();
      await second.down(pinPoint,
          timeStamp: const Duration(milliseconds: 1140));
      calls.clear();
      tester.widget<MapLibreMap>(mapFinder).onMapClick!(
          Point(pinPoint.dx, pinPoint.dy), const LatLng(14.5512, 121.0519));
      await tester.pump();
      expect(calls.where((call) => call.method == 'map#queryRenderedFeatures'),
          isEmpty);
      await second.up(timeStamp: const Duration(milliseconds: 1720));
      await tester.pumpAndSettle();
      expect(directions.destination?.isDroppedPin, isTrue);
      expect(directions.destination?.point, const LatLng(14.5512, 121.0519));
      expect(directions.directionsRequested, isFalse);
      expect(find.byIcon(Icons.push_pin_rounded), findsOneWidget);

      final droppedPin = directions.destination!.point;
      directions.directionsRequested = true;
      directions.routes = [
        MapRoute(
          points: [const LatLng(14.5995, 120.9883), droppedPin],
          steps: const [],
          meters: 10000,
          seconds: 1800,
          label: 'Recommended',
          reason: '',
          hasTolls: false,
          usesFerry: false,
        ),
      ];
      tester
          .widget<MapFeedDirectionsView>(find.byType(MapFeedDirectionsView))
          .onStart();
      await tester.pumpAndSettle();
      expect(directions.guiding, isTrue);
      for (final projected in [
        const Offset(-500, 310),
        const Offset(260, 320)
      ]) {
        destinationProjection = projected;
        tester
            .widget<MapLibreMap>(mapFinder)
            .onCameraMove!(CameraPosition(target: droppedPin));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.push_pin_rounded), findsOneWidget);
        expect(
            find.descendant(
                of: destinationOverlay, matching: find.byType(Text)),
            findsNothing);
        final card =
            tester.getRect(projected.dx < 0 ? edgeCard : destinationCard);
        expect(card.size, const Size(35, 35));
        if (projected.dx < 0) {
          expect(card.left, closeTo(12.5, .01));
          calls.clear();
          await tester.tap(destinationEdge);
          await tester.pumpAndSettle();
          expect(lastOverview()['target'], [
            closeTo(droppedPin.latitude, .005),
            closeTo(droppedPin.longitude, .005),
          ]);
          expect(directions.guiding, isTrue);
        } else {
          expect(card.bottomCenter, projected - const Offset(0, 7));
        }
      }

      const finish = LatLng(14.5995, 120.9901);
      directions.selectPlace(const MapPlace('Finish', '', finish));
      directions.routes = const [
        MapRoute(
          points: [LatLng(14.5995, 120.9883), LatLng(14.5995, 120.989), finish],
          steps: [
            MapRouteStep('Walk east.', 'depart', 0, 1),
            MapRouteStep('Turn right onto Fifth Avenue.', 'turn_right', 1, 2),
          ],
          meters: 200,
          seconds: 150,
          label: 'Recommended',
          reason: '',
          hasTolls: false,
          usesFerry: false,
        ),
      ];
      directions.startGuidance();
      await fix(120.9884);
      expect(navigationAudio.prompts, isEmpty);
      await fix(120.9888);
      expect(navigationAudio.prompts, [
        endsWith('Turn right onto Fifth Avenue.'),
      ]);
      await fix(120.98882);
      expect(navigationAudio.prompts, hasLength(1));

      await fix(120.9895);
      await fix(finish.longitude);
      expect(directions.arrived, isTrue);
      expect(navigationAudio.prompts, [
        endsWith('Turn right onto Fifth Avenue.'),
        'You’ve arrived at your destination.',
      ]);
      await fix(finish.longitude + .00001);
      expect(navigationAudio.prompts, hasLength(2));

      await tester.pumpWidget(const SizedBox.shrink());
    },
        () => MockClient((_) async =>
            http.Response('{"version":8,"sources":{},"layers":[]}', 200)));
  }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  testWidgets('map cards stay by the marker and retain the mounted profile',
      (tester) async {
    const start = Offset(196, 300);
    final point = ValueNotifier<Offset?>(const Offset(420, 300));
    addTearDown(point.dispose);
    Future<void> pumpMap({bool showProfile = true, bool floatingPin = false}) =>
        tester.pumpWidget(MaterialApp(
          theme: buildCLTheme(Brightness.light),
          home: Center(
            child: SizedBox(
              width: 393,
              height: 600,
              child: MapFeedLocationOverlays(
                point: point,
                user: const UserAccount('preview', 'maya', 'Maya', '', 'Santos',
                    null, true, true, null, null, null, null),
                speedKmh: 46,
                showProfile: showProfile,
                showSpeed: true,
                showFloatingPin: floatingPin,
              ),
            ),
          ),
        ));

    await pumpMap();
    final profile = find.text('Maya Santos', skipOffstage: false);
    final profileCard =
        find.byKey(const ValueKey('location-profile'), skipOffstage: false);
    expect(profile, findsNothing);

    point.value = start;
    await tester.pumpAndSettle();
    final profileElement = tester.element(profile);
    final bounds = tester.getRect(profileCard);
    final viewport = tester.getRect(find.byType(MapFeedLocationOverlays));
    final speed = tester.getCenter(find.text('46 km/h'));
    expect(bounds.topLeft, viewport.topLeft + start + const Offset(16, 14));
    expect(speed.dx, lessThan(viewport.left + start.dx));
    expect(speed.dy, lessThan(viewport.top + start.dy));

    const pan = Offset(140, 230);
    point.value = start + pan;
    await tester.pump();
    expect(tester.getRect(profileCard), bounds.shift(pan));
    expect(tester.getRect(profileCard).right, greaterThan(viewport.right));
    expect(tester.getRect(profileCard).bottom, greaterThan(viewport.bottom));
    expect(tester.getCenter(find.text('46 km/h')), speed + pan);
    expect(tester.element(profile), same(profileElement));

    await pumpMap(showProfile: false);
    await tester.pumpAndSettle();
    expect(find.text('Maya Santos'), findsNothing);
    await pumpMap();
    await tester.pumpAndSettle();
    expect(tester.element(profile), same(profileElement));

    point.value = start;
    await pumpMap(floatingPin: true);
    await tester.pumpAndSettle();
    final pin = tester.getRect(find.byKey(const ValueKey('floating-location-pin')));
    final pinHead = pin.topLeft + const Offset(14, 13);
    final profile3d = tester.getRect(profileCard);
    final speed3d = tester.getRect(find.byKey(const ValueKey('location-speed')));
    expect(profile3d.top - pinHead.dy, 14);
    expect(pinHead.dy - speed3d.bottom, 14);
    expect(profile3d.left - pinHead.dx, 24);
    expect(pinHead.dx - speed3d.right, 24);
    expect(tester.element(profile), same(profileElement));

    await pumpMap();
    point.value = const Offset(410, 300);
    await tester.pump();
    expect(find.text('Maya Santos'), findsNothing);
    expect(tester.element(profile), same(profileElement));
    expect(find.text('46 km/h'), findsOneWidget);
  });
}
