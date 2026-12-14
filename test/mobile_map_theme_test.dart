import 'dart:convert';

import 'package:chatterloop_app/core/design/theme_provider.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_style.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_theme.dart';
import 'package:chatterloop_app/views/settings/map_feed_theme_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('map follows app theme by default regardless of local time', () {
    expect(
      mapFeedBrightness(Brightness.light, DateTime(2026, 12, 13, 23)),
      Brightness.light,
    );
    expect(
      mapFeedBrightness(Brightness.dark, DateTime(2026, 12, 13, 11)),
      Brightness.dark,
    );
  });

  test('local-time mode switches at 6 AM and 6 PM', () {
    const source = MapFeedThemeSource.localTime;
    for (final (hour, expected) in [
      (5, Brightness.dark),
      (6, Brightness.light),
      (17, Brightness.light),
      (18, Brightness.dark),
    ]) {
      expect(
        mapFeedBrightness(Brightness.light, DateTime(2026, 12, 13, hour),
            source: source),
        expected,
      );
    }
  });

  testWidgets('map theme selection persists separately from app brightness',
      (tester) async {
    SharedPreferences.setMockInitialValues({'cl_theme': 'dark'});
    final theme = ThemeController();
    final restored = ThemeController();
    addTearDown(theme.dispose);
    addTearDown(restored.dispose);
    await theme.load();
    await tester.pumpWidget(ThemeScope(
      notifier: theme,
      child: MaterialApp(
        theme: buildCLTheme(Brightness.dark),
        home: const MapFeedThemeScreen(),
      ),
    ));

    final selected = find.ancestor(
      of: find.byIcon(Icons.check_circle),
      matching: find.byType(InkWell),
    );
    Finder selectedName(String name) =>
        find.descendant(of: selected, matching: find.text(name));
    expect(selectedName('Default'), findsOneWidget);
    expect(find.textContaining('original street map'), findsOneWidget);
    expect(find.textContaining('high-contrast roads'), findsOneWidget);
    final switchTile = find.byType(SwitchListTile);
    expect(tester.getBottomLeft(switchTile).dy,
        lessThan(tester.getTopLeft(find.text('Default')).dy));
    expect(tester.widget<SwitchListTile>(switchTile).value, isFalse);
    await tester.tap(find.text('Day and Night cycle'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(switchTile).value, isTrue);
    await tester.tap(find.text('Vice City'));
    await tester.pumpAndSettle();
    expect(selectedName('Vice City'), findsOneWidget);
    await restored.load();
    expect(restored.mapFeedTheme, MapFeedTheme.viceCity);
    expect(restored.mode, ThemeMode.dark);
    expect(restored.mapDayNightCycle, isTrue);
    await tester.tap(find.text('Default'));
    await tester.pumpAndSettle();
    await restored.load();
    expect(restored.mapFeedTheme, MapFeedTheme.standard);
  });

  test('Vice City applies day and night styling while preserving map layers',
      () async {
    final requestedPaths = <String>[];
    await http.runWithClient(() async {
      for (final brightness in Brightness.values) {
        final dark = brightness == Brightness.dark;
        final standard = jsonDecode(await loadMapFeedStyle(brightness));
        final vice = jsonDecode(
            await loadMapFeedStyle(brightness, theme: MapFeedTheme.viceCity));
        final layers = {
          for (final layer in vice['layers'] as List) layer['id']: layer,
        };
        expect(standard['name'], 'Original');
        expect(vice['name'], dark ? 'Vice City Night' : 'Vice City Day');
        expect(layers['Background']['paint']['background-color'],
            dark ? '#283142' : '#a8b0ae');
        expect(layers.values.map((layer) => layer['type']),
            isNot(contains('raster')));
        expect((vice['sources'] as Map).values.map((source) => source['type']),
            isNot(contains('raster')));
        expect(layers['Road casing']['paint']['line-width'][1],
            ['exponential', 2]);
        expect(layers[mapFeedBuildingsLayer]['layout']['visibility'], 'none');
        expect(
            layers[mapFeedBuildingsLayer]['paint']['fill-extrusion-color'][4],
            dark ? '#445b74' : '#7f94a4');
        expect(layers[mapFeedLocationSource]['type'], 'circle');
      }
    },
        () => MockClient((request) async {
              requestedPaths.add(request.url.path);
              return http.Response('''{
        "version": 8, "name": "Original", "sources": {}, "layers": [
          {"id": "Background", "type": "background"},
          {"id": "Road network", "type": "line", "paint": {
            "line-width": ["interpolate", ["linear", 2], ["zoom"], 12, 1, 16, 4]
          }},
          {"id": "Building", "type": "fill", "source-layer": "building"}
        ]
      }''', 200);
            }));
    expect(requestedPaths, contains('/maps/basic-v2-dark/style.json'));
    expect(requestedPaths.where((path) => path == '/maps/basic-v2/style.json'),
        hasLength(3));
  });
}
