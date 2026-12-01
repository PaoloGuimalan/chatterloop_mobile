import 'dart:async';
import 'dart:typed_data';

import 'package:chatterloop_app/core/auth/auth_controller.dart';
import 'package:chatterloop_app/core/design/theme_provider.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/redux/state.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/core/requests/api_client.dart';
import 'package:chatterloop_app/core/requests/jwt_codec.dart';
import 'package:chatterloop_app/core/routes/app_router.dart';
import 'package:chatterloop_app/core/ui/system_update_controller.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redux/redux.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final client = ApiClient.instance;
  late Store<AppState> store;
  late AuthController controller;
  late String token;
  late HttpClientAdapter originalAdapter;

  setUp(() {
    originalAdapter = client.dio.httpClientAdapter;
    store = Store<AppState>(appReducer, initialState: AppState());
    controller = AuthController(store);
    token = JwtCodec.sign({'userID': 'account'});
    FlutterSecureStorage.setMockInitialValues({
      'token': token,
      'device_token': 'fixture-device',
    });
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    controller.dispose();
    client.dio.httpClientAdapter = originalAdapter;
  });

  for (final type in [
    DioExceptionType.connectionError,
    DioExceptionType.receiveTimeout,
  ]) {
    test('startup preserves the token after ${type.name}', () async {
      client.dio.httpClientAdapter = _SessionAdapter((options) async {
        throw DioException(requestOptions: options, type: type);
      });

      await controller.resolve();

      expect(await client.readToken(), token);
      expect(store.state.userAuth.auth, isNull);
      expect(controller.status, AuthStatus.unavailable);
    });
  }

  test('a 503 preserves the token so reopening can restore the session',
      () async {
    client.dio.httpClientAdapter =
        _SessionAdapter((_) async => _json(503, '{"status":false}'));

    await controller.resolve();

    expect(await client.readToken(), token);
    expect(controller.status, AuthStatus.unavailable);

    final reopenedStore = Store<AppState>(appReducer, initialState: AppState());
    final reopened = AuthController(reopenedStore);
    addTearDown(reopened.dispose);
    client.dio.httpClientAdapter =
        _SessionAdapter((_) async => _validSession());

    await reopened.resolve();

    expect(await client.readToken(), token);
    expect(reopenedStore.state.userAuth.auth, isTrue);
    expect(reopened.status, AuthStatus.authenticated);
  });

  test('retry restores the session when the server comes back', () async {
    client.dio.httpClientAdapter =
        _SessionAdapter((_) async => _json(502, 'null'));
    await controller.resolve();
    expect(controller.status, AuthStatus.unavailable);

    client.dio.httpClientAdapter =
        _SessionAdapter((_) async => _validSession());
    final restored =
        store.onChange.firstWhere((state) => state.userAuth.auth == true);
    await controller.resolve();
    await restored;

    expect(controller.status, AuthStatus.authenticated);
    expect(await client.readToken(), token);
  });

  test('logging out cancels an in-flight retry and clears the local session',
      () async {
    client.dio.httpClientAdapter =
        _SessionAdapter((_) async => _json(503, '{"status":false}'));
    await controller.resolve();

    final requested = Completer<void>();
    final response = Completer<ResponseBody>();
    client.dio.httpClientAdapter = _SessionAdapter((_) {
      requested.complete();
      return response.future;
    });
    final pending = controller.resolve();
    await requested.future;

    await controller.discardSavedSession();
    response.complete(_validSession());
    await pending;

    expect(await client.readToken(), isNull);
    expect(store.state.userAuth.auth, isFalse);
    expect(controller.status, AuthStatus.unauthenticated);
  });

  testWidgets('outage routes to the themed recovery screen and logout to Login',
      (tester) async {
    client.dio.httpClientAdapter =
        _SessionAdapter((_) async => _json(503, '{"status":false}'));
    await tester.runAsync(controller.resolve);
    await tester.binding.setSurfaceSize(const Size(390, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final updates = SystemUpdateController(fetch: () async => null);
    final router = buildAppRouter(controller, updates);
    final themeController = ThemeController();
    addTearDown(updates.dispose);
    addTearDown(router.dispose);
    addTearDown(themeController.dispose);
    await tester.pumpWidget(
      ThemeScope(
        notifier: themeController,
        child: ListenableBuilder(
          listenable: themeController,
          builder: (_, __) => MaterialApp.router(
            routerConfig: router,
            theme: buildCLTheme(Brightness.light),
            darkTheme: buildCLTheme(Brightness.dark),
            themeMode: themeController.mode,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final title = find.text('We couldn’t connect');
    expect(title, findsOneWidget);
    expect(Theme.of(tester.element(title)).brightness, Brightness.light);
    await tester.tap(find.byTooltip('Switch to dark mode'));
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(title)).brightness, Brightness.dark);
    expect(find.text('Check your connection or try again in a moment.'),
        findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);

    await tester.tap(find.text('Log out'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome back'), findsOneWidget);
    expect(await client.readToken(), isNull);
  });

  for (final status in [200, 401, 403]) {
    test('a rejected session ($status) removes the saved token', () async {
      client.dio.httpClientAdapter =
          _SessionAdapter((_) async => _json(status, '{"status":false}'));

      await controller.resolve();

      expect(await client.readToken(), isNull);
      expect(store.state.userAuth.auth, isFalse);
      expect(controller.status, AuthStatus.unauthenticated);
    });
  }
}

class _SessionAdapter implements HttpClientAdapter {
  _SessionAdapter(this.respond);

  final Future<ResponseBody> Function(RequestOptions) respond;

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) {
    expect(options.path, '/auth/jwtchecker');
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, String body) => ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType]
      },
    );

ResponseBody _validSession() {
  final userToken = JwtCodec.sign({
    '_id': 'account',
    'userID': 'example',
    'isVerified': true,
    'isComplete': true,
  });
  return _json(200, '{"status":true,"result":{"usertoken":"$userToken"}}');
}
