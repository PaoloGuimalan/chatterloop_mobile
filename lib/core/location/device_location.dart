import 'dart:async';

import 'package:chatterloop_app/core/ui/cl_alerts.dart';
import 'package:chatterloop_app/core/utils/map_feed_prefs.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:geolocator/geolocator.dart';

enum _LocationBlock { servicesOff, denied, deniedForever, unavailable }

/// Owns the authenticated app's foreground location stream. The saved value
/// records consent. The native permission and service state determine access.
class DeviceLocationController extends ChangeNotifier {
  DeviceLocationController() {
    if (!supported) return;
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state != AppLifecycleState.hidden &&
        state != AppLifecycleState.paused &&
        state != AppLifecycleState.detached;
    _lifecycle = AppLifecycleListener(onResume: _resume, onHide: _pause);
    _serviceChanges = Geolocator.getServiceStatusStream().listen(
      (status) {
        if (status == ServiceStatus.disabled && _wanted) {
          unawaited(setEnabled(false));
        }
      },
      onError: (Object _) {},
    );
  }

  final bool supported = !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  final _position = ValueNotifier<Position?>(null);
  ValueListenable<Position?> get position => _position;

  AppLifecycleListener? _lifecycle;
  StreamSubscription<ServiceStatus>? _serviceChanges;
  StreamSubscription<Position>? _locationUpdates;
  Future<void> _stoppingUpdates = Future<void>.value();
  String? _account;
  _LocationBlock? _returningFromSettings;
  int _request = 0;
  bool _foreground = true;
  bool _wanted = false;
  bool _enabled = false;
  bool _busy = false;

  bool get enabled => _enabled;
  bool get busy => _busy;

  void setAccount(String? account) {
    if (!supported || _account == account) return;
    final request = ++_request;
    _account = account;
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

  void _startUpdates(int request) {
    _locationUpdates = Geolocator.getPositionStream(
      locationSettings: defaultTargetPlatform == TargetPlatform.android
          ? AndroidSettings(intervalDuration: const Duration(seconds: 2))
          : const LocationSettings(),
    ).listen((position) {
      if (request == _request && _foreground && _enabled) {
        _position.value = position;
      }
    }, onError: (Object _) {
      if (request == _request && _foreground) {
        unawaited(setEnabled(false));
      }
    });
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

  void _stopUpdates() {
    final updates = _locationUpdates;
    _locationUpdates = null;
    if (updates != null) _stoppingUpdates = updates.cancel();
    _position.value = null;
  }

  void _pause() {
    _foreground = false;
    _stopUpdates();
    _setState(enabled: false, busy: _busy);
  }

  void _resume() {
    _foreground = true;
    final account = _account;
    if (account == null || _busy) return;
    final returningFrom = _returningFromSettings;
    _returningFromSettings = null;
    if (_wanted || returningFrom != null) {
      _stopUpdates();
      unawaited(_enable(account, ++_request,
          askPermission: returningFrom == _LocationBlock.servicesOff));
    }
  }

  void _setState({required bool enabled, required bool busy}) {
    if (_enabled == enabled && _busy == busy) return;
    _enabled = enabled;
    _busy = busy;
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
