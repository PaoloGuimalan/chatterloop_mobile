import 'dart:async';

import 'package:chatterloop_app/core/auth/auth_controller.dart';
import 'package:chatterloop_app/core/design/theme_provider.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/redux/state.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/core/requests/api_client.dart';
import 'package:chatterloop_app/core/requests/jwt_codec.dart';
import 'package:chatterloop_app/core/routes/app_router.dart';
import 'package:chatterloop_app/core/ui/system_update_controller.dart';
import 'package:chatterloop_app/core/ui/system_update_host.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_redux/flutter_redux.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:redux/redux.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const retryResponses = <String, Map<String, Object?>?>{
    'required update': {
      'status': true,
      'data': {'severity': 'required', 'build': 2, 'version': '1.0.1'},
    },
    'up-to-date build': {'status': true, 'data': null},
    'unavailable update service': null,
  };

  for (final outcome in retryResponses.entries) {
    testWidgets('session recovery retry with ${outcome.key}', (tester) async {
      PackageInfo.setMockInitialValues(
        appName: 'Chatterloop',
        packageName: 'app.chatterloop',
        version: '1.0.0',
        buildNumber: '1',
        buildSignature: '',
      );
      final savedToken = JwtCodec.sign({'userID': 'fixture-account'});
      FlutterSecureStorage.setMockInitialValues({
        'token': savedToken,
        'device_token': 'fixture-device',
      });
      SharedPreferences.setMockInitialValues({});

      var updateChecks = 0;
      var sessionChecks = 0;
      var authReachable = false;
      final retryResponse = Completer<Map<String, Object?>?>();
      final update = InterceptorsWrapper(onRequest: (options, handler) async {
        updateChecks++;
        if (updateChecks == 1) {
          handler.reject(DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          ));
          return;
        }
        final data = await retryResponse.future;
        if (data == null) {
          handler.reject(DioException.badResponse(
            statusCode: 503,
            requestOptions: options,
            response: Response(requestOptions: options, statusCode: 503),
          ));
          return;
        }
        handler.resolve(
            Response(requestOptions: options, statusCode: 200, data: data));
      });
      final session = InterceptorsWrapper(onRequest: (options, handler) {
        sessionChecks++;
        if (!authReachable) {
          handler.reject(DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          ));
          return;
        }
        handler
            .resolve(Response(requestOptions: options, statusCode: 200, data: {
          'status': true,
          'result': {
            'usertoken': JwtCodec.sign({
              '_id': 'fixture-account',
              'userID': 'fixture',
              'isVerified': true,
              'isComplete': true,
            }),
          },
        }));
      });
      ApiClient.userService.dio.interceptors.insert(0, update);
      ApiClient.instance.dio.interceptors.insert(0, session);
      addTearDown(() {
        ApiClient.userService.dio.interceptors.remove(update);
        ApiClient.instance.dio.interceptors.remove(session);
      });

      final store = Store<AppState>(appReducer, initialState: AppState());
      final auth = AuthController(store);
      final updates = SystemUpdateController();
      final router = buildAppRouter(auth, updates);
      final theme = ThemeController();
      addTearDown(theme.dispose);
      addTearDown(auth.dispose);
      addTearDown(updates.dispose);
      addTearDown(router.dispose);
      await tester.runAsync(auth.resolve);
      await tester.pumpWidget(
        StoreProvider<AppState>(
          store: store,
          child: ThemeScope(
            notifier: theme,
            child: MaterialApp.router(
              theme: buildCLTheme(Brightness.light),
              routerConfig: router,
              builder: (_, child) =>
                  SystemUpdateHost(controller: updates, child: child!),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('We couldn’t connect'), findsOneWidget);
      expect(updateChecks, 1);

      authReachable = true;
      await tester.tap(find.text('Try again'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(updateChecks, 2);
      expect(sessionChecks, 1);
      expect(find.text('We couldn’t connect'), findsOneWidget);

      retryResponse.complete(outcome.value);
      await tester.pumpAndSettle();

      final path = router.routeInformationProvider.value.uri.path;
      switch (outcome.key) {
        case 'required update':
          expect(sessionChecks, 1);
          expect(find.text('Update required'), findsOneWidget);
          expect(find.text('Not now'), findsNothing);
          expect(path, '/splash');
          expect(await updates.check(), isFalse);
          expect(updateChecks, 2);
        case 'up-to-date build':
          expect(sessionChecks, 2);
          expect(auth.status, AuthStatus.authenticated);
          expect(find.text('We couldn’t connect'), findsNothing);
          expect(path, '/verify-email');
        case 'unavailable update service':
          expect(sessionChecks, 1);
          expect(find.text('We couldn’t connect'), findsOneWidget);
          expect(path, '/session-recovery');
      }
      expect(await ApiClient.instance.readToken(), savedToken);
    });
  }
}
