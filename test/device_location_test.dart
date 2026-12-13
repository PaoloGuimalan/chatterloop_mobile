import 'dart:async';

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/location/device_location.dart';
import 'package:chatterloop_app/core/utils/map_feed_prefs.dart';
import 'package:chatterloop_app/models/user_models/user_auth_model.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_location_overlays.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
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

  test('following uses web speed thresholds in km/h', () {
    expect(mapFeedSpeedKmh(-1), isNull);
    expect(mapFeedSpeedKmh(10), 36);
    expect([null, 0.0, 5.0, 15.0, 40.0, 80.0].map(mapFeedFollowZoom),
        [17.0, 18.0, 17.0, 16.0, 15.0, 14.0]);
  });

  testWidgets('profile and speed sit on opposite sides of the location marker',
      (tester) async {
    const point = Offset(196, 300);
    await tester.pumpWidget(MaterialApp(
      theme: buildCLTheme(Brightness.light),
      home: const Center(
        child: SizedBox(
          width: 393,
          height: 600,
          child: MapFeedLocationOverlays(
            point: point,
            user: UserAccount('preview', 'maya', 'Maya', '', 'Santos', null,
                true, true, null, null, null, null),
            speedKmh: 46,
            showProfile: true,
            showSpeed: true,
          ),
        ),
      ),
    ));

    final origin = tester.getTopLeft(find.byType(MapFeedLocationOverlays));
    final marker = origin + point;
    final profile = tester.getCenter(find.text('Maya Santos'));
    final speed = tester.getCenter(find.text('46 km/h'));
    expect(profile.dx, greaterThan(marker.dx));
    expect(profile.dy, greaterThan(marker.dy));
    expect(speed.dx, lessThan(marker.dx));
    expect(speed.dy, lessThan(marker.dy));
  });
}
