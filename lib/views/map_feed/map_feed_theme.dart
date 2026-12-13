import 'package:flutter/material.dart';

enum MapFeedThemeSource { appTheme, localTime }

const mapFeedThemeSource = MapFeedThemeSource.appTheme;

Brightness mapFeedBrightness(Brightness appBrightness, DateTime localTime,
    {MapFeedThemeSource source = mapFeedThemeSource}) {
  if (source == MapFeedThemeSource.appTheme) return appBrightness;
  return localTime.hour >= 6 && localTime.hour < 18
      ? Brightness.light
      : Brightness.dark;
}
