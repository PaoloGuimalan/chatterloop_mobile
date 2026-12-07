import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/redux/state.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/core/requests/api_client.dart';
import 'package:chatterloop_app/core/requests/jwt_codec.dart';
import 'package:chatterloop_app/core/requests/newsfeed_api.dart';
import 'package:chatterloop_app/core/reusables/widgets/paginated_scroll.dart';
import 'package:chatterloop_app/core/utils/view_cache.dart';
import 'package:chatterloop_app/views/newsfeed/newsfeed_view.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_redux/flutter_redux.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visibility_detector/visibility_detector.dart';

class _Request {
  final RequestOptions options;
  final RequestInterceptorHandler handler;

  _Request(this.options, this.handler);

  void reply({Object? next, List<String> ids = const []}) {
    handler.resolve(Response(
      requestOptions: options,
      data: {
        'count': ids.length,
        'next': next,
        'results': [
          for (final id in ids)
            {'post_id': id, 'caption': id, 'date_posted': '2026-10-26'},
        ],
      },
    ));
  }
}

void main() {
  late List<_Request> requests;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    ViewCache.instance.resetForTest();
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    requests = [];
    final dio = ApiClient.userService.dio;
    dio.interceptors.clear();
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      if (options.path == '/api/newsfeed/default/') {
        requests.add(_Request(options, handler));
      } else {
        handler
            .resolve(Response(requestOptions: options, data: {'results': []}));
      }
    }));
  });

  Future<void> start(WidgetTester tester) async {
    await tester.pumpWidget(StoreProvider<AppState>(
      store: appStore,
      child: MaterialApp(
        theme: buildCLTheme(Brightness.light),
        home: const Scaffold(body: NewsfeedView()),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    expect(requests, hasLength(1));
  }

  void goToFeedBottom(WidgetTester tester) {
    final controller = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView).first)
        .controller!;
    final bottom = controller.position.maxScrollExtent;
    controller.jumpTo(bottom > 0 ? bottom : 1);
  }

  test('Home never sends a viewer request with a newly switched token',
      () async {
    FlutterSecureStorage.setMockInitialValues({
      'token': JwtCodec.sign({'entity': 'other-acting-entity'}),
    });
    final dio = Dio();
    addTearDown(dio.close);
    final attempted = <RequestOptions>[];
    dio.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) {
      attempted.add(options);
      handler.resolve(Response(requestOptions: options, data: {'results': []}));
    }));
    await expectLater(
        NewsfeedApi(client: dio).getNewsfeedRequest(), throwsStateError);
    expect(attempted, isEmpty);
  });

  testWidgets('scrolling the empty interests panel requests no next page',
      (tester) async {
    await start(tester);
    requests.single.reply(next: false);
    await tester.pumpAndSettle();
    expect(find.text("You're all caught up!"), findsOneWidget);
    goToFeedBottom(tester);
    await tester.pump(const Duration(milliseconds: 400));
    expect(requests, hasLength(1));
    expect(find.byType(CLLoadMoreIndicator), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('the post footer follows the cursor and refresh starts over',
      (tester) async {
    await start(tester);
    expect(requests.single.options.queryParameters['pagination'], 'cursor');
    expect(
        requests.single.options.queryParameters.containsKey('cursor'), isFalse);
    requests.single.reply(next: 'next-token', ids: [
      for (var i = 0; i < 12; i++) 'Post $i',
    ]);
    await tester.pumpAndSettle();
    expect(find.byType(CLLoadMoreIndicator), findsNothing);
    goToFeedBottom(tester);
    await tester.pump(const Duration(milliseconds: 50));
    expect(requests, hasLength(2));
    expect(requests.last.options.queryParameters['cursor'], 'next-token');
    await tester.pump();
    expect(
        find.byType(CLLoadMoreIndicator, skipOffstage: false), findsOneWidget);

    final stale = requests.last;
    newsfeedRefreshRequests.value++;
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
    expect(requests, hasLength(3));
    expect(
        requests.last.options.queryParameters.containsKey('cursor'), isFalse);
    requests.last.reply(ids: ['Fresh post']);
    stale.reply(ids: ['Stale post']);
    await tester.pumpAndSettle();
    expect(find.text('Fresh post'), findsOneWidget);
    expect(find.text('Stale post'), findsNothing);
    expect(find.byType(CLLoadMoreIndicator), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 400));
  });
}
