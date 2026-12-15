import 'package:chatterloop_app/core/requests/api_client.dart';
import 'package:chatterloop_app/models/map_theme.dart';
import 'package:dio/dio.dart';

class MapThemesApi {
  MapThemesApi({Dio? client}) : _client = client ?? ApiClient.userService.dio;

  final Dio _client;
  static const _endpoint = '/api/maps/themes/';
  static const _timeout = Duration(seconds: 12);

  Future<List<MapThemeInfo>> list() async {
    final response =
        await _client.get<List<dynamic>>(_endpoint).timeout(_timeout);
    final data = response.data;
    if (data == null) throw const FormatException('Invalid map theme catalog.');
    return data.map(MapThemeInfo.fromJson).toList();
  }

  Future<DownloadedMapTheme> download(int id) async {
    final response =
        await _client.get<Object>('$_endpoint$id/').timeout(_timeout);
    final theme = DownloadedMapTheme.fromJson(response.data);
    if (theme.info.id != id) {
      throw const FormatException('Unexpected map theme.');
    }
    return theme;
  }
}
