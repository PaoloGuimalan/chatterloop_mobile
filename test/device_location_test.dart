import 'dart:async';
import 'dart:convert';

import 'package:chatterloop_app/core/design/theme_provider.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/location/device_location.dart';
import 'package:chatterloop_app/core/utils/map_feed_prefs.dart';
import 'package:chatterloop_app/models/user_models/user_auth_model.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_location_overlays.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_style.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_view.dart';
import 'package:chatterloop_app/views/shell/map_feed_tab_bar.dart';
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

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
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
    final theme = ThemeController();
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
                content: const MapFeedView(),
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
      final visibility =
          mapCalls.where((call) => call.method == 'layer#setVisibility');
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
            ['tiltTo', 45.0],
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
          tester.getRect(portraitTheme).bottom, 260 - MapFeedTabBar.barHeight);
      final margins = tester
          .widget<MapLibreMap>(find.byType(MapLibreMap))
          .attributionButtonMargins!;
      expect(margins.x, 8);
      expect(margins.y, 8 + MapFeedTabBar.barHeight);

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
      await theme.setMapFeedTheme(MapFeedTheme.viceCity);
      await tester.pumpAndSettle();
      final viceCity = tester.widget<MapLibreMap>(map);
      expect(jsonDecode(viceCity.styleString)['name'], 'Vice City Night');
      expect(tester.state(map), same(mapState));
      viceCity.onStyleLoadedCallback!();
      await tester.pumpAndSettle();
      expect(find.text('3D'), findsOneWidget);
      expect(visibility.map((call) => call.arguments['visible']),
          [true, false, true, true, true]);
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
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/maplibre_gl_0'),
      (call) async {
        calls.add(call);
        return call.method == 'map#toScreenLocation'
            ? {'x': 180, 'y': 200}
            : null;
      },
    );
    final location = DeviceLocationController()..setAccount('tester');
    final theme = ThemeController();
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
            home: const MapFeedView(),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final mapFinder = find.byType(MapLibreMap);
      tester.widget<MapLibreMap>(mapFinder).onStyleLoadedCallback!();
      await tester.pumpAndSettle();
      await tester.tap(find.text('2D'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Show speed'));
      await tester.pumpAndSettle();
      LatLng? previousTarget;

      Map<String, dynamic> markerData() => jsonDecode(calls
          .lastWhere((call) => call.method == 'source#setGeoJson')
          .arguments['geojson']);

      for (final (speed, longitude, heading, zoom, following) in [
        (25, 120.9842, 42.0, 17.75, true),
        (110, 120.9852, 51.0, 16.75, true),
        (25, 120.9862, 54.0, 17.75, false),
      ]) {
        if (!following) {
          await tester.tap(find.byTooltip('Stop following'));
          await tester.pumpAndSettle();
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
            expect(frame['target'][1], closeTo(halfway, 0.000001));
            expect(frame['zoom'], closeTo(17.25, 0.000001));
            expect(frame['bearing'], closeTo(46.5, 0.000001));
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
              'tilt': 45.0,
              'zoom': zoom,
            }
          ]);
        } else {
          expect(calls.where((call) => call.method.startsWith('camera#')),
              isEmpty);
        }
        previousTarget = target;
      }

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
    Future<void> pumpMap({bool showProfile = true}) =>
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

    point.value = const Offset(410, 300);
    await tester.pump();
    expect(find.text('Maya Santos'), findsNothing);
    expect(tester.element(profile), same(profileElement));
    expect(find.text('46 km/h'), findsOneWidget);
  });
}
