// Theme provider — persists light/dark choice in shared_preferences.
// Mirrors webapp/src/reusables/design/ThemeProvider.tsx (key: cl_theme).

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _kThemeKey = 'cl_theme';
const _mapFeedThemeKey = 'cl_map_feed_theme';
const _mapDayNightCycleKey = 'cl_map_feed_day_night_cycle';

enum MapFeedTheme {
  standard('Default'),
  viceCity('Vice City');

  const MapFeedTheme(this.label);

  final String label;
}

class ThemeController extends ChangeNotifier {
  ThemeMode _mode = ThemeMode.light;
  ThemeMode get mode => _mode;
  MapFeedTheme _mapFeedTheme = MapFeedTheme.standard;
  MapFeedTheme get mapFeedTheme => _mapFeedTheme;
  bool _mapDayNightCycle = false;
  bool get mapDayNightCycle => _mapDayNightCycle;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kThemeKey);
    _mode = raw == 'dark' ? ThemeMode.dark : ThemeMode.light;
    final mapTheme = prefs.getString(_mapFeedThemeKey);
    _mapFeedTheme = MapFeedTheme.values.firstWhere(
      (theme) => theme.name == mapTheme,
      orElse: () => MapFeedTheme.standard,
    );
    _mapDayNightCycle = prefs.getBool(_mapDayNightCycleKey) ?? false;
    notifyListeners();
  }

  Future<void> setMapFeedTheme(MapFeedTheme theme) async {
    if (theme == _mapFeedTheme) return;
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_mapFeedThemeKey, theme.name)) {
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
