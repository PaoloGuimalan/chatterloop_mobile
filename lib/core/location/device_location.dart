import 'dart:async';

import 'package:chatterloop_app/core/ui/cl_alerts.dart';
import 'package:chatterloop_app/core/utils/map_feed_prefs.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:geolocator/geolocator.dart';

enum _LocationBlock { servicesOff, denied, deniedForever, unavailable }

/// Owns the authenticated app's location stream. The saved value
/// records consent. The native permission and service state determine access.
class DeviceLocationController extends ChangeNotifier {
  DeviceLocationController() {
    if (!supported) return;
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state != AppLifecycleState.hidden &&
        state != AppLifecycleState.paused &&
        state != AppLifecycleState.detached;
    _lifecycle = AppLifecycleListener(
      onResume: _resume,
      onHide: _pause,
      onDetach: _detach,
    );
    _serviceChanges = Geolocator.getServiceStatusStream().listen(
      (status) {
        if (status == ServiceStatus.disabled && _wanted) {
          unawaited(setEnabled(false));
        }
      },
      onError: (Object _) {},
    );
  }

  static const notificationId = 54731;
  static const notificationCategory = 'background_location';
  static const stopNotificationAction = 'stop_location';
  static const _androidBackground =
      EventChannel('chatterloop/background_location');

  final bool supported = !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  final _position = ValueNotifier<Position?>(null);
  ValueListenable<Position?> get position => _position;

  AppLifecycleListener? _lifecycle;
  StreamSubscription<ServiceStatus>? _serviceChanges;
  StreamSubscription<Position>? _locationUpdates;
  StreamSubscription<dynamic>? _androidBackgroundUpdates;
  Future<void> _stoppingUpdates = Future<void>.value();
  String? _account;
  _LocationBlock? _returningFromSettings;
  int _request = 0;
  bool _foreground = true;
  bool _wanted = false;
  bool _enabled = false;
  bool _busy = false;
  bool _backgroundEnabled = false;

  bool get enabled => _enabled;
  bool get busy => _busy;
  bool get backgroundEnabled => _backgroundEnabled;
  String? get account => _account;
  DateTime? _lastCachedFix;

  void setAccount(String? account) {
    if (!supported || _account == account) return;
    final request = ++_request;
    _account = account;
    _lastCachedFix = null;
    _returningFromSettings = null;
    _wanted = false;
    _stopUpdates();
    _setState(enabled: false, busy: account != null);
    if (account != null) unawaited(_restore(account, request));
  }

  Future<void> _restore(String account, int request) async {
    try {
      final wanted = await MapFeedPrefs.readEnable(account);
      if (request != _request) return;
      _wanted = wanted;
      if (wanted && _foreground) {
        await _enable(account, request, askPermission: false);
      } else {
        _setState(enabled: false, busy: false);
      }
    } on Exception {
      if (request == _request) _setState(enabled: false, busy: false);
    }
  }

  Future<void> setEnabled(bool value) async {
    final account = _account;
    if (account == null || (value && (_busy || _enabled))) return;
    final request = ++_request;
    _returningFromSettings = null;
    if (value) {
      await _enable(account, request, askPermission: true, showFeedback: true);
    } else {
      await _disable(account);
    }
  }

  Future<void> setBackgroundEnabled(bool value) async {
    if (!_foreground || !_enabled || _busy || value == _backgroundEnabled) {
      return;
    }
    final request = ++_request;
    _stopUpdates(clearPosition: false);
    _setState(enabled: true, busy: true);
    await _stoppingUpdates;
    if (request != _request) return;
    if (_foreground) _startUpdates(request, background: value);
    _setState(
        enabled: _foreground, busy: false, background: _foreground && value);
  }

  Future<void> _enable(String account, int request,
      {required bool askPermission, bool showFeedback = false}) async {
    _setState(enabled: false, busy: true);
    _LocationBlock? block;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        block = _LocationBlock.servicesOff;
      } else if (request == _request) {
        var permission = await Geolocator.checkPermission();
        if (request != _request) return;
        if (askPermission && permission == LocationPermission.denied) {
          permission = await Geolocator.requestPermission();
        }
        block = switch (permission) {
          LocationPermission.always || LocationPermission.whileInUse => null,
          LocationPermission.deniedForever => _LocationBlock.deniedForever,
          _ => _LocationBlock.denied,
        };
        if (block == null && !await Geolocator.isLocationServiceEnabled()) {
          block = _LocationBlock.servicesOff;
        }
      }
      if (request != _request) return;
      if (block == null) {
        _wanted = true;
        await MapFeedPrefs.setEnable(account, true);
        await _stoppingUpdates;
        if (request != _request) return;
        if (_foreground) _startUpdates(request);
        _setState(enabled: _foreground, busy: false);
        return;
      }
    } on Exception {
      block = _LocationBlock.unavailable;
    }
    if (request != _request) return;
    await _disable(account);
    if (showFeedback && request == _request) _showBlocked(block);
  }

  void _startUpdates(int request, {bool background = false}) {
    final android = defaultTargetPlatform == TargetPlatform.android;
    if (background && android) {
      _androidBackgroundUpdates =
          _androidBackground.receiveBroadcastStream().listen(
        (running) {
          if (request != _request) return;
          if (running == true && _locationUpdates == null) {
            _watchPositions(request, android: true, background: true);
          } else if (running == false) {
            unawaited(setEnabled(false));
          }
        },
        onError: (Object _) => _locationFailed(request),
      );
      return;
    }
    if (background) unawaited(_setBackgroundNotification(visible: true));
    _watchPositions(request, android: android, background: background);
  }

  void _watchPositions(int request,
      {required bool android, required bool background}) {
    _locationUpdates = Geolocator.getPositionStream(
      locationSettings: android
          ? AndroidSettings(intervalDuration: const Duration(seconds: 2))
          : AppleSettings(
              allowBackgroundLocationUpdates: background,
              showBackgroundLocationIndicator: background,
            ),
    ).listen((position) {
      if (request == _request && _enabled) {
        final account = _account;
        final previous = _lastCachedFix;
        if (account != null &&
            position.latitude.isFinite &&
            position.longitude.isFinite &&
            (previous == null ||
                position.timestamp.difference(previous).inSeconds >= 10)) {
          _lastCachedFix = position.timestamp;
          unawaited(MapFeedPrefs.saveLastLocation(
                  account, position.latitude, position.longitude)
              .onError<Object>((_, __) {}));
        }
        _position.value = position;
      }
    }, onError: (Object _) => _locationFailed(request));
  }

  void _locationFailed(int request) {
    if (request != _request) return;
    unawaited(setEnabled(false));
    if (_foreground) _showBlocked(_LocationBlock.unavailable);
  }

  Future<void> _setBackgroundNotification({required bool visible}) async {
    try {
      final notifications = FlutterLocalNotificationsPlugin();
      if (!visible) {
        await notifications.cancel(id: notificationId);
        return;
      }
      await notifications.show(
        id: notificationId,
        title: 'Location is enabled',
        body: 'Chatterloop is updating your location in the background.',
        notificationDetails: const NotificationDetails(
          iOS: DarwinNotificationDetails(
            categoryIdentifier: notificationCategory,
            presentBanner: false,
            presentList: true,
            presentSound: false,
          ),
        ),
      );
    } on Exception {
      // iOS still shows its system location indicator.
    }
  }

  Future<void> _disable(String account) async {
    _wanted = false;
    _stopUpdates();
    _setState(enabled: false, busy: false);
    try {
      await MapFeedPrefs.setEnable(account, false);
    } on Exception {
      CLAlerts.error('Couldn’t save the location setting.');
    }
  }

  void _stopUpdates({bool clearPosition = true}) {
    final updates = _locationUpdates;
    final androidBackground = _androidBackgroundUpdates;
    _locationUpdates = null;
    _androidBackgroundUpdates = null;
    if (updates != null || androidBackground != null) {
      _stoppingUpdates = Future.wait<void>([
        if (updates != null) updates.cancel(),
        if (androidBackground != null) androidBackground.cancel(),
        if (_backgroundEnabled && defaultTargetPlatform == TargetPlatform.iOS)
          _setBackgroundNotification(visible: false),
      ]);
    }
    if (clearPosition) _position.value = null;
  }

  void _pause() {
    _foreground = false;
    if (_backgroundEnabled) return;
    _stopUpdates();
    _setState(enabled: false, busy: _busy);
  }

  void _detach() {
    _foreground = false;
    _stopUpdates();
    _setState(enabled: false, busy: _busy);
  }

  void _resume() {
    _foreground = true;
    final account = _account;
    if (account == null || _busy) return;
    if (_backgroundEnabled) {
      unawaited(_recheckAccess(_request));
      return;
    }
    final returningFrom = _returningFromSettings;
    _returningFromSettings = null;
    if (_wanted || returningFrom != null) {
      _stopUpdates();
      unawaited(_enable(account, ++_request,
          askPermission: returningFrom == _LocationBlock.servicesOff));
    }
  }

  Future<void> _recheckAccess(int request) async {
    try {
      final service = await Geolocator.isLocationServiceEnabled();
      final permission = await Geolocator.checkPermission();
      if (service &&
          (permission == LocationPermission.whileInUse ||
              permission == LocationPermission.always)) {
        return;
      }
    } on Exception {
      // Stop the session if access can no longer be verified.
    }
    if (request == _request) await setEnabled(false);
  }

  void _setState(
      {required bool enabled, required bool busy, bool background = false}) {
    if (_enabled == enabled &&
        _busy == busy &&
        _backgroundEnabled == background) {
      return;
    }
    _enabled = enabled;
    _busy = busy;
    _backgroundEnabled = background;
    notifyListeners();
  }

  void _showBlocked(_LocationBlock block) {
    switch (block) {
      case _LocationBlock.servicesOff:
      case _LocationBlock.deniedForever:
        CLAlerts.info(
          block == _LocationBlock.servicesOff
              ? 'Turn on your phone’s Location Services to use your location.'
              : 'Allow Chatterloop to use your location in system settings.',
          action: CLAlertAction(
              label: 'Open settings', onPressed: () => _openSettings(block)),
        );
      case _LocationBlock.denied:
        CLAlerts.info('Allow location access to use your location.');
      case _LocationBlock.unavailable:
        CLAlerts.error('Couldn’t start location updates. Try again.');
    }
  }

  Future<void> _openSettings(_LocationBlock block) async {
    final request = _request;
    _returningFromSettings = block;
    try {
      final opened = block == _LocationBlock.servicesOff
          ? await Geolocator.openLocationSettings()
          : await Geolocator.openAppSettings();
      if (opened) return;
    } on Exception {
      // A device can have the settings screen disabled by its administrator.
    }
    if (request == _request) {
      _returningFromSettings = null;
      CLAlerts.info('Open your phone’s settings to allow location access.');
    }
  }

  @override
  void dispose() {
    ++_request;
    _lifecycle?.dispose();
    unawaited(_serviceChanges?.cancel());
    _stopUpdates();
    _position.dispose();
    super.dispose();
  }
}

class DeviceLocationScope extends InheritedNotifier<DeviceLocationController> {
  const DeviceLocationScope({
    super.key,
    required DeviceLocationController super.notifier,
    required super.child,
  });

  static DeviceLocationController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<DeviceLocationScope>()
      ?.notifier;
}
