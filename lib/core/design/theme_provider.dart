// Theme provider — persists light/dark choice in shared_preferences.
// Mirrors webapp/src/reusables/design/ThemeProvider.tsx (key: cl_theme).

import 'package:chatterloop_app/core/utils/map_theme_store.dart';
import 'package:chatterloop_app/models/map_theme.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _kThemeKey = 'cl_theme';
const _mapFeedThemeKey = 'cl_map_feed_theme';
const _mapDayNightCycleKey = 'cl_map_feed_day_night_cycle';
const _mapBuildingTransparencyKey = 'cl_map_feed_building_transparency';
const _mapLocationMarker3DKey = 'cl_map_feed_location_marker_3d';
const _mapMarkerFocusTransitionKey = 'cl_map_feed_marker_focus_transition';

class ThemeController extends ChangeNotifier {
  ThemeController({this.mapThemeStore = const MapThemeStore()});

  final MapThemeStore mapThemeStore;
  ThemeMode _mode = ThemeMode.light;
  ThemeMode get mode => _mode;
  DownloadedMapTheme? _mapFeedTheme;
  DownloadedMapTheme? get mapFeedTheme => _mapFeedTheme;
  bool _mapDayNightCycle = false;
  bool get mapDayNightCycle => _mapDayNightCycle;
  bool _mapBuildingTransparency = true;
  bool get mapBuildingTransparency => _mapBuildingTransparency;
  bool _mapLocationMarker3D = false;
  bool get mapLocationMarker3D => _mapLocationMarker3D;
  bool _mapMarkerFocusTransition = false;
  bool get mapMarkerFocusTransition => _mapMarkerFocusTransition;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kThemeKey);
    _mode = raw == 'dark' ? ThemeMode.dark : ThemeMode.light;
    final themeId = int.tryParse(prefs.getString(_mapFeedThemeKey) ?? '');
    _mapDayNightCycle = prefs.getBool(_mapDayNightCycleKey) ?? false;
    _mapBuildingTransparency =
        prefs.getBool(_mapBuildingTransparencyKey) ?? true;
    _mapLocationMarker3D = prefs.getBool(_mapLocationMarker3DKey) ?? false;
    _mapMarkerFocusTransition =
        prefs.getBool(_mapMarkerFocusTransitionKey) ?? false;
    if (themeId != null) {
      try {
        _mapFeedTheme = await mapThemeStore.load(themeId);
      } on Exception {
        _mapFeedTheme = null;
      }
    } else {
      _mapFeedTheme = null;
    }
    notifyListeners();
  }

  Future<void> setMapFeedTheme(int? id) async {
    if (id == _mapFeedTheme?.info.id) return;
    final theme = id == null ? null : await mapThemeStore.load(id);
    if (id != null && theme == null) {
      throw Exception('Download the map theme first.');
    }
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(
        _mapFeedThemeKey, id?.toString() ?? 'standard')) {
      await prefs.reload();
      throw Exception('Couldn’t save the map theme.');
    }
    _mapFeedTheme = theme;
    notifyListeners();
  }

  Future<void> setMode(ThemeMode mode) async {
    _mode = mode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _kThemeKey, mode == ThemeMode.dark ? 'dark' : 'light');
  }

  Future<void> setMapDayNightCycle(bool enabled) async {
    if (_mapDayNightCycle == enabled) return;
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(_mapDayNightCycleKey, enabled)) {
      await prefs.reload();
      throw Exception('Couldn’t save the day and night cycle.');
    }
    _mapDayNightCycle = enabled;
    notifyListeners();
  }

  Future<void> setMapBuildingTransparency(bool enabled) async {
    if (_mapBuildingTransparency == enabled) return;
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(_mapBuildingTransparencyKey, enabled)) {
      await prefs.reload();
      throw Exception('Couldn’t save building transparency.');
    }
    _mapBuildingTransparency = enabled;
    notifyListeners();
  }

  Future<void> setMapLocationMarker3D(bool enabled) async {
    if (_mapLocationMarker3D == enabled) return;
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(_mapLocationMarker3DKey, enabled)) {
      await prefs.reload();
      throw Exception('Couldn’t save the 3D location marker setting.');
    }
    _mapLocationMarker3D = enabled;
    notifyListeners();
  }

  Future<void> setMapMarkerFocusTransition(bool enabled) async {
    if (_mapMarkerFocusTransition == enabled) return;
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(_mapMarkerFocusTransitionKey, enabled)) {
      await prefs.reload();
      throw Exception('Couldn’t save the marker focus transition setting.');
    }
    _mapMarkerFocusTransition = enabled;
    notifyListeners();
  }

  Future<void> toggle() async {
    await setMode(_mode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark);
  }
}

class ThemeScope extends InheritedNotifier<ThemeController> {
  const ThemeScope({
    super.key,
    required ThemeController super.notifier,
    required super.child,
  });

  static ThemeController of(BuildContext context) {
    final controller = maybeOf(context);
    assert(controller != null,
        'ThemeScope missing — wrap your app in ThemeScope.');
    return controller!;
  }

  static ThemeController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ThemeScope>()?.notifier;
}
