import 'package:chatterloop_app/core/auth/auth_controller.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/core/redux/types.dart';
import 'package:chatterloop_app/core/requests/api_client.dart';
import 'package:chatterloop_app/core/routes/app_router.dart';
import 'package:chatterloop_app/core/ui/system_update_controller.dart';
import 'package:chatterloop_app/models/redux_models/dispatch_model.dart';
import 'package:chatterloop_app/models/user_models/user_auth_model.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Map uses the loaded permission list without another API check',
      (tester) async {
    const permission = 'map.feed.mobile.access';
    var requestCount = 0;
    final intercept = InterceptorsWrapper(onRequest: (request, handler) {
      requestCount++;
      handler.resolve(
          Response(requestOptions: request, data: const {'status': false}));
    });
    final dio = ApiClient.instance.dio;
    dio.interceptors.insert(0, intercept);
    addTearDown(() => dio.interceptors.remove(intercept));

    final auth = AuthController(appStore);
    final updates = SystemUpdateController(fetch: () async => null);
    final router = buildAppRouter(auth, updates);
    addTearDown(auth.dispose);
    addTearDown(updates.dispose);
    addTearDown(router.dispose);
    addTearDown(() => appStore.dispatch(
        DispatchModel(resetAppStateT, UserAuth(false, UserAccount.empty))));
    await updates.check();
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    final context = tester.element(find.byType(SizedBox).first);

    Future<String> openMap(List<String> sessionPermissions) async {
      appStore.dispatch(DispatchModel(
        resetAppStateT,
        UserAuth(
          true,
          UserAccount('account', 'tester', 'Test', '', '', null, true, true,
              null, null, null, null,
              isComplete: true, allowedModules: sessionPermissions),
        ),
      ));
      await tester.pump();
      final match = await router.routeInformationParser
          .parseRouteInformationWithDependencies(
        RouteInformation(uri: Uri.parse('/map')),
        context,
      );
      return match.uri.path;
    }

    expect(await openMap([]), '/newsfeed');
    expect(await openMap([permission]), '/map');
    expect(await openMap([]), '/newsfeed');
    expect(requestCount, 0);
  });
}
