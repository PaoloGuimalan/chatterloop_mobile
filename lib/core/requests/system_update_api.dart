// Asks the Django user service whether this build has an update waiting
// (core.Update, GET /api/user/system-update). Public, so it answers on
// the login screen as well as inside the app.

import 'package:chatterloop_app/core/requests/api_client.dart';
import 'package:chatterloop_app/core/utils/app_version.dart';
import 'package:chatterloop_app/core/utils/endpoints.dart';
import 'package:dio/dio.dart';

class SystemUpdateInfo {
  /// Required updates block the app; optional ones can be skipped.
  final bool required;

  /// The latest release - what the user gets by updating.
  final String version;
  final int build;
  final String title;
  final String details;

  /// Where "Update" goes. Empty when the release did not set one.
  final String storeUrl;

  const SystemUpdateInfo({
    required this.required,
    required this.version,
    required this.build,
    required this.title,
    required this.details,
    required this.storeUrl,
  });

  factory SystemUpdateInfo.fromJson(Map<String, dynamic> json) =>
      SystemUpdateInfo(
        required: json['severity'] == 'required',
        version: json['version']?.toString() ?? '',
        build: int.tryParse(json['build']?.toString() ?? '') ?? 0,
        title: json['title']?.toString() ?? '',
        details: json['details']?.toString() ?? '',
        storeUrl: json['store_url']?.toString() ?? '',
      );
}

class SystemUpdateApi {
  final _dio = ApiClient.userService.dio;
  final _endpoints = Endpoints();

  /// Returns null when there is no managed update. Request and response
  /// failures propagate so the caller can distinguish them from clearance.
  Future<SystemUpdateInfo?> check() async {
    final platform = AppVersion.platform;
    // The update service manages Android, iOS, and web releases.
    if (!{'android', 'ios', 'web'}.contains(platform)) return null;
    await AppVersion.ensureLoaded();
    final build = AppVersion.build;
    if (build < 1) throw StateError('Installed build is unavailable');
    final response = await _dio.get(
      _endpoints.systemUpdate,
      queryParameters: {'platform': platform, 'build': build},
      options: Options(
        connectTimeout: const Duration(seconds: 10),
        sendTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 15),
      ),
    );
    final body = response.data;
    if (body is! Map || body['status'] != true || !body.containsKey('data')) {
      throw const FormatException('Invalid update check response');
    }
    final data = body['data'];
    if (data == null) return null;
    if (data is! Map || !{'optional', 'required'}.contains(data['severity'])) {
      throw const FormatException('Invalid update release');
    }
    final update = SystemUpdateInfo.fromJson(Map<String, dynamic>.from(data));
    if (update.build <= build || update.version.isEmpty) {
      throw const FormatException('Invalid update version');
    }
    return update;
  }
}
