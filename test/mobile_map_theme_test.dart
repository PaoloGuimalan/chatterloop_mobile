import 'package:chatterloop_app/views/map_feed/map_feed_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
