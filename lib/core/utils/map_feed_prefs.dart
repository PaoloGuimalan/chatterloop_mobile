import 'package:shared_preferences/shared_preferences.dart';

/// Local consent preferences. Device permission is always checked separately.
class MapFeedPrefs {
  static String _enableKey(String entityId) => 'map_feed_enable_$entityId';
  static String _shareKey(String entityId) => 'map_feed_share_$entityId';

  static Future<List<double>?> readLastLocation(String account) async {
    final prefs = await SharedPreferences.getInstance();
    final data = prefs.getStringList('map_feed_last_location_$account');
    if (data == null || data.length != 2) return null;
    final latitude = double.tryParse(data[0]);
    final longitude = double.tryParse(data[1]);
    if (latitude == null ||
        longitude == null ||
        !latitude.isFinite ||
        !longitude.isFinite ||
        latitude.abs() > 90 ||
        longitude.abs() > 180) {
      return null;
    }
    return [latitude, longitude];
  }

  static Future<void> saveLastLocation(
      String account, double latitude, double longitude) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('map_feed_last_location_$account', [
      latitude.toString(),
      longitude.toString(),
    ]);
  }

  static Future<String?> readTrip(String account) async =>
      (await SharedPreferences.getInstance())
          .getString('map_feed_trip_$account');

  static Future<void> saveTrip(String account, String? snapshot) async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'map_feed_trip_$account';
    if (snapshot == null) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, snapshot);
    }
  }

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
