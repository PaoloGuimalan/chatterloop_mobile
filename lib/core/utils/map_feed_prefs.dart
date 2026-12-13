import 'package:shared_preferences/shared_preferences.dart';

/// Local consent preferences. Device permission is always checked separately.
class MapFeedPrefs {
  static String _enableKey(String entityId) => 'map_feed_enable_$entityId';
  static String _shareKey(String entityId) => 'map_feed_share_$entityId';

  static Future<bool> readEnable(String entityId) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_enableKey(entityId)) ?? false;
  }

  static Future<bool> readShare(String entityId) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_shareKey(entityId)) ?? false;
  }

  static Future<void> setEnable(String entityId, bool value) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(_enableKey(entityId), value)) {
      throw Exception('Couldn’t save the location preference');
    }
  }

  static Future<void> setShare(String entityId, bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_shareKey(entityId), value);
  }
}
