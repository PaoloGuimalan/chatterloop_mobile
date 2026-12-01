import 'dart:async';

import 'package:chatterloop_app/core/auth/consent_prefs.dart';
import 'package:chatterloop_app/core/auth/logout_user.dart';
import 'package:chatterloop_app/core/redux/state.dart';
import 'package:chatterloop_app/core/redux/types.dart';
import 'package:chatterloop_app/core/requests/api_client.dart';
import 'package:chatterloop_app/core/requests/auth_api.dart';
import 'package:chatterloop_app/core/requests/jwt_codec.dart';
import 'package:chatterloop_app/models/redux_models/dispatch_model.dart';
import 'package:chatterloop_app/models/user_models/user_auth_model.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:redux/redux.dart';

enum AuthStatus { unknown, unavailable, authenticated, unauthenticated }

class AuthController extends ChangeNotifier {
  AuthController(this._store) {
    _storeSubscription = _store.onChange.listen(_onStoreChange);
  }

  final Store<AppState> _store;
  late final StreamSubscription<AppState> _storeSubscription;
  CancelToken? _restoreAttempt;
  bool _discardingSavedSession = false;
  bool _disposed = false;

  AuthStatus status = AuthStatus.unknown;
  bool get discardingSavedSession => _discardingSavedSession;

  void _onStoreChange(AppState state) {
    final authenticated = state.userAuth.auth;
    if (authenticated == null) return;
    _setStatus(
        authenticated ? AuthStatus.authenticated : AuthStatus.unauthenticated);
  }

  void _setStatus(AuthStatus resolved) {
    if (resolved != status) {
      status = resolved;
      notifyListeners();
    }
  }

  /// Runs at startup and when the user retries from the recovery screen.
  Future<void> resolve({Future<bool> Function()? beforeRestore}) async {
    if (_restoreAttempt != null || _discardingSavedSession) return;
    final attempt = _restoreAttempt = CancelToken();
    try {
      if (beforeRestore != null) {
        if (!await beforeRestore() || attempt.isCancelled) return;
        if (status == AuthStatus.authenticated) return;
      }
      await _restoreSession(attempt);
    } finally {
      _restoreAttempt = null;
    }
  }

  Future<void> _restoreSession(CancelToken attempt) async {
    final token = await ApiClient.instance.readToken();
    if (attempt.isCancelled) return;
    if (token == null || token.isEmpty) {
      _store.dispatch(
          DispatchModel(setUserAuthT, UserAuth(false, UserAccount.empty)));
      return;
    }

    UserAccount? account;
    try {
      final response =
          await AuthApi().jwtCheckerRequest(restoreAttempt: attempt);
      if (response != null) {
        final payload = JwtCodec.decode(response.usertoken);
        if (payload == null) {
          throw const FormatException('Missing user profile');
        }
        final restored = UserAccount.fromNodeJwt(payload,
            allowedModules: response.allowedModules,
            activeEntity: response.activeEntity,
            personalEntityId: response.personalEntityId);
        // The Node token reports profile completeness but omits consent state.
        final pending = await ConsentPrefs.read();
        account = pending.isEmpty
            ? restored
            : restored.copyWith(pendingConsents: pending, isComplete: false);
      }
    } catch (error) {
      final statusCode =
          error is DioException ? error.response?.statusCode : null;
      if (statusCode != 401 && statusCode != 403) {
        if (await _ownsToken(token, attempt)) {
          _setStatus(AuthStatus.unavailable);
        }
        return;
      }
    }

    // Realm recovery or sign-out may have changed the token during the check.
    if (!await _ownsToken(token, attempt)) return;
    if (account != null) {
      _store.dispatch(DispatchModel(setUserAuthT, UserAuth(true, account)));
      return;
    }
    await ApiClient.instance.clearToken();
    if (!attempt.isCancelled) {
      _store.dispatch(
          DispatchModel(setUserAuthT, UserAuth(false, UserAccount.empty)));
    }
  }

  Future<bool> _ownsToken(String token, CancelToken attempt) async =>
      await ApiClient.instance.readToken() == token && !attempt.isCancelled;

  Future<void> discardSavedSession() async {
    if (_discardingSavedSession) return;
    _discardingSavedSession = true;
    _restoreAttempt?.cancel();
    notifyListeners();
    try {
      await clearLocalSession(_store);
    } finally {
      _discardingSavedSession = false;
      if (!_disposed) {
        _onStoreChange(_store.state);
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _restoreAttempt?.cancel();
    _storeSubscription.cancel();
    super.dispose();
  }
}
