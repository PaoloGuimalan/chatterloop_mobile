import 'package:flutter/material.dart';

enum MapFeedThemeSource { appTheme, localTime }

Brightness mapFeedBrightness(Brightness appBrightness, DateTime localTime,
    {MapFeedThemeSource source = MapFeedThemeSource.appTheme}) {
  if (source == MapFeedThemeSource.appTheme) return appBrightness;
  return localTime.hour >= 6 && localTime.hour < 18
      ? Brightness.light
      : Brightness.dark;
}

DateTime nextMapFeedThemeChange(DateTime localTime) {
  final (year, month, day) = (localTime.year, localTime.month, localTime.day);
  if (localTime.hour < 6) return DateTime(year, month, day, 6);
  if (localTime.hour < 18) return DateTime(year, month, day, 18);
  return DateTime(year, month, day + 1, 6);
}
