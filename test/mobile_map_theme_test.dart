import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chatterloop_app/core/design/theme_provider.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/map_themes_api.dart';
import 'package:chatterloop_app/core/utils/map_theme_store.dart';
import 'package:chatterloop_app/models/map_theme.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_style.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_theme.dart';
import 'package:chatterloop_app/views/settings/map_feed_theme_view.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _themeSummary = {
  'id': 9,
  'name': 'Test theme',
  'description': 'A downloadable style.'
};
const _streetLabel = {
  'id': 'Road labels',
  'type': 'symbol',
  'source-layer': 'transportation_name',
  'layout': {'text-field': '{name}'},
};
const _cityLabel = {
  'id': 'City labels',
  'type': 'symbol',
  'source-layer': 'place',
  'layout': {'text-field': '{name}'},
};
const _themeData = {
  ..._themeSummary,
  'light_style': {
    'version': 8,
    'name': 'Test Day',
    'sources': {},
    'layers': [
      {'id': 'Building footprints', 'type': 'fill', 'source-layer': 'building'},
      _streetLabel,
      _cityLabel,
    ]
  },
  'dark_style': {
    'version': 8,
    'name': 'Test Night',
    'sources': {},
    'layers': [
      {
        'id': mapFeedBuildingsLayer,
        'type': 'fill-extrusion',
        'layout': {'visibility': 'visible'},
        'paint': {'fill-extrusion-color': '#445b74'},
      },
      {'id': mapFeedLocationSource, 'type': 'circle'},
      {'id': 'Custom towers', 'type': 'fill-extrusion'},
      {
        'id': 'highway-shield',
        'type': 'symbol',
        'layout': {'icon-image': 'shield', 'text-field': '{ref}'},
      },
      _streetLabel,
      _cityLabel,
    ],
  },
};

class _MemoryThemeStore extends MapThemeStore {
  final _themes = <int, DownloadedMapTheme>{};

  @override
  Future<List<MapThemeInfo>> listSaved() async =>
      _themes.values.map((theme) => theme.info).toList();

  @override
  Future<DownloadedMapTheme?> load(int id) async => _themes[id];

  @override
  Future<void> save(DownloadedMapTheme theme) async =>
      _themes[theme.info.id] = theme;
}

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

  testWidgets(
      'catalog download moves the theme to saved and selection persists',
      (tester) async {
    SharedPreferences.setMockInitialValues(
        {'cl_theme': 'dark', 'cl_map_feed_theme': 'viceCity'});
    final store = _MemoryThemeStore();
    final theme = ThemeController(mapThemeStore: store);
    final restored = ThemeController(mapThemeStore: store);
    addTearDown(theme.dispose);
    addTearDown(restored.dispose);
    final catalog = Completer<void>();
    final paths = <String>[];
    final client = Dio()
      ..interceptors
          .add(InterceptorsWrapper(onRequest: (options, handler) async {
        paths.add(options.path);
        await catalog.future;
        handler.resolve(Response(
            requestOptions: options,
            data: options.path.endsWith('/9/') ? _themeData : [_themeSummary]));
      }));
    addTearDown(client.close);
    await theme.load();
    await tester.pumpWidget(ThemeScope(
      notifier: theme,
      child: MaterialApp(
        theme: buildCLTheme(Brightness.dark),
        home: MapFeedThemeScreen(api: MapThemesApi(client: client)),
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
    expect(find.byType(CLSkeleton), findsWidgets);
    expect(find.text('Vice City'), findsNothing);
    catalog.complete();
    await tester.pumpAndSettle();
    expect(paths, ['/api/maps/themes/']);
    Finder setting(String label) => find.ancestor(
          of: find.text(label),
          matching: find.byType(SwitchListTile),
        );
    final cycle = setting('Day and Night cycle');
    final transparency = setting('Building transparency');
    final locationMarker = setting('3D location marker');
    expect(tester.getBottomLeft(cycle).dy,
        lessThan(tester.getTopLeft(transparency).dy));
    expect(tester.getBottomLeft(locationMarker).dy,
        lessThan(tester.getTopLeft(find.text('Default')).dy));
    expect(tester.widget<SwitchListTile>(transparency).value, isTrue);
    expect(tester.widget<SwitchListTile>(cycle).value, isFalse);
    expect(tester.widget<SwitchListTile>(locationMarker).value, isFalse);
    await tester.tap(find.text('Day and Night cycle'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(cycle).value, isTrue);
    await tester.tap(find.text('Building transparency'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(transparency).value, isFalse);
    await tester.tap(locationMarker);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(locationMarker).value, isTrue);
    await tester.ensureVisible(find.byTooltip('Download Test theme'));
    await tester.tap(find.byTooltip('Download Test theme'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Download Test theme'), findsNothing);
    expect(find.text('All available themes are saved on this device.'),
        findsOneWidget);
    expect(selectedName('Default'), findsOneWidget);
    expect(paths, ['/api/maps/themes/', '/api/maps/themes/9/']);
    await tester.tap(find.text('Test theme'));
    await tester.pumpAndSettle();
    expect(selectedName('Test theme'), findsOneWidget);
    await restored.load();
    expect(restored.mapFeedTheme?.info.id, 9);
    expect(restored.mode, ThemeMode.dark);
    expect(restored.mapDayNightCycle, isTrue);
    expect(restored.mapBuildingTransparency, isFalse);
    expect(restored.mapLocationMarker3D, isTrue);
    await tester.tap(find.text('Default'));
    await tester.pumpAndSettle();
    await restored.load();
    expect(restored.mapFeedTheme, isNull);
  });

  test('local files preserve both variants and custom 3D paint', () async {
    final dir = await Directory.systemTemp.createTemp('map-theme-store-');
    addTearDown(() => dir.delete(recursive: true));
    await MapThemeStore(supportDirectory: () async => dir)
        .save(DownloadedMapTheme.fromJson(_themeData));
    final store = MapThemeStore(supportDirectory: () async => dir);
    expect((await store.listSaved()).map((theme) => theme.id), [9]);
    final theme = (await store.load(9))!;
    await http.runWithClient(() async {
      final light =
          jsonDecode(await loadMapFeedStyle(Brightness.light, theme: theme));
      final dark =
          jsonDecode(await loadMapFeedStyle(Brightness.dark, theme: theme));
      expect(light['name'], 'Test Day');
      expect(dark['name'], 'Test Night');
      final layers = {
        for (final layer in dark['layers'] as List) layer['id']: layer
      };
      expect(layers[mapFeedBuildingsLayer]['layout']['visibility'], 'none');
      expect(layers[mapFeedBuildingsLayer]['paint']['fill-extrusion-color'],
          '#445b74');
      final transparentBuildings = layers[mapFeedTransparentBuildingsLayer];
      expect(transparentBuildings['layout']['visibility'], 'none');
      expect(transparentBuildings['paint'], {
        'fill-extrusion-color': '#445b74',
        'fill-extrusion-opacity': .75,
      });
      expect(layers[mapFeedLocationSource]['type'], 'circle');
      for (final id in [
        mapFeedDottedRouteAlternativesLayer,
        mapFeedDottedRouteSelectedLayer,
      ]) {
        expect(layers[id]['paint']['line-dasharray'], [0.1, 2]);
      }
      for (final style in [light, dark]) {
        final ids =
            (style['layers'] as List).map((layer) => layer['id']).toList();
        expect(
            ids,
            containsAllInOrder([
              mapFeedRouteAlternativesLayer,
              mapFeedDottedRouteAlternativesLayer,
              mapFeedRouteSelectedLayer,
              mapFeedDottedRouteSelectedLayer,
              'Road labels',
              mapFeedLocationSource,
              if (style == dark) 'Custom towers',
              mapFeedBuildingsLayer,
              mapFeedTransparentBuildingsLayer,
              'City labels',
            ]));
      }
    },
        () => MockClient((_) async =>
            throw StateError('A local theme needs no style request.')));
  });
}
