import 'package:chatterloop_app/core/design/theme_provider.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_camera.dart';
import 'package:chatterloop_app/views/settings/map_animations_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Marker focus transition defaults on and remembers being off',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = ThemeController();
    final restored = ThemeController();
    addTearDown(preferences.dispose);
    addTearDown(restored.dispose);
    await preferences.load();

    await tester.pumpWidget(ThemeScope(
      notifier: preferences,
      child: MaterialApp(
        theme: buildCLTheme(Brightness.light),
        home: const MapAnimationsScreen(),
      ),
    ));
    final toggle = find.byType(SwitchListTile);
    expect(find.text('Marker focus transition'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);

    await restored.load();
    expect(restored.mapMarkerFocusTransition, isFalse);
  });

  for (final tilt in [0.0, 60.0]) {
    test('marker flight keeps the approved rhythm at ${tilt.toInt()}°', () {
      const startPoint = LatLng(14.6, 120.98);
      const endPoint = LatLng(15.6, 121.20);
      final start = CameraPosition(target: startPoint, zoom: 17, tilt: tilt);
      final end = CameraPosition(target: endPoint, zoom: 16, tilt: tilt);
      final flight = MapFeedMarkerFlight(start, end, endPoint);
      final flatAt = tilt == 0 ? 0 : 340;
      final outAt = flatAt + 250;
      final glideAt = outAt + 1090;
      final inAt = glideAt + 900;
      final tiltAt = inAt + 1090;
      final endAt = tiltAt + (tilt > 0 ? 250 : 0);
      CameraPosition at(int ms) => flight.at(Duration(milliseconds: ms));

      expect(at(flatAt).tilt, 0);
      expect(at(outAt - 1).zoom, 17);
      expect(at(outAt + 1).zoom, lessThan(17));
      for (final beginning in [outAt, inAt]) {
        for (final beat in [0, 380]) {
          final pauseAt = beginning + beat + 330;
          expect(at(pauseAt).zoom, at(pauseAt + 49).zoom);
          expect(at(pauseAt).zoom, isNot(at(pauseAt + 51).zoom));
        }
      }
      expect(at(glideAt + 450).target.latitude,
          closeTo((startPoint.latitude + endPoint.latitude) / 2, .00001));
      expect(at(glideAt + 1).zoom, at(inAt - 1).zoom);
      expect(at(tiltAt).tilt, 0);
      expect(flight.finished(Duration(milliseconds: endAt - 1)), isFalse);
      expect(at(endAt), end);
    });
  }
}
