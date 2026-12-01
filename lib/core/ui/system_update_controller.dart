import 'package:chatterloop_app/core/requests/system_update_api.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum SystemUpdateStatus { unchecked, unavailable, permitted, required }

/// Shares one update decision between the app router and the update screen.
class SystemUpdateController extends ChangeNotifier {
  SystemUpdateController({Future<SystemUpdateInfo?> Function()? fetch})
      : _fetch = fetch ?? SystemUpdateApi().check;

  static const _skippedBuildKey = 'system_update_skipped_build';
  static const _recheckAfter = Duration(minutes: 30);

  final Future<SystemUpdateInfo?> Function() _fetch;
  Future<bool>? _inFlight;
  DateTime? _lastSuccessfulCheck;
  int? _skippedBuild;
  bool _disposed = false;
  SystemUpdateStatus _status = SystemUpdateStatus.unchecked;
  SystemUpdateInfo? _update;

  SystemUpdateStatus get status => _status;
  SystemUpdateInfo? get update => _update;

  /// Reports whether this attempt cleared app entry. A fresh retry only
  /// clears entry after a successful response, even if a prior check passed.
  Future<bool> check() {
    if (_disposed || _status == SystemUpdateStatus.required) {
      return Future.value(false);
    }
    return _inFlight ??= _check().whenComplete(() => _inFlight = null);
  }

  Future<void> checkOnResume() async {
    final last = _lastSuccessfulCheck;
    if (last == null || DateTime.now().difference(last) >= _recheckAfter) {
      await check();
    }
  }

  Future<bool> _check() async {
    SystemUpdateInfo? offer;
    try {
      offer = await _fetch();
    } catch (error) {
      if (kDebugMode) debugPrint('Update check failed: $error');
      if (!_disposed && _status == SystemUpdateStatus.unchecked) {
        _setDecision(SystemUpdateStatus.unavailable, null);
      }
      // Keep a previously cleared, active session usable on a failed
      // background check. A recovery retry still receives false.
      return false;
    }
    if (_disposed) return false;

    _lastSuccessfulCheck = DateTime.now();
    if (offer?.required == true) {
      _setDecision(SystemUpdateStatus.required, offer);
      return false;
    }

    if (offer != null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (prefs.getInt(_skippedBuildKey) == offer.build) offer = null;
      } catch (_) {
        // A preference read failure only affects the optional prompt.
      }
    }
    if (_disposed) return false;
    if (offer != null && offer.build == _skippedBuild) offer = null;
    _setDecision(SystemUpdateStatus.permitted, offer);
    return true;
  }

  Future<void> skipOptional() async {
    final offer = _update;
    if (offer == null || offer.required) return;
    _skippedBuild = offer.build;
    _setDecision(SystemUpdateStatus.permitted, null);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_skippedBuildKey, offer.build);
    } catch (_) {
      // Keep the optional prompt dismissed in this session.
    }
  }

  void _setDecision(SystemUpdateStatus status, SystemUpdateInfo? offer) {
    if (_status == status && identical(_update, offer)) return;
    _status = status;
    _update = offer;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
