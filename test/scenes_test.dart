import 'dart:async';

import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/media/composition.dart';
import 'package:chatterloop_app/core/requests/api_client.dart';
import 'package:chatterloop_app/core/requests/jwt_codec.dart';
import 'package:chatterloop_app/core/requests/newsfeed_api.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_card.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_comments.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_composer.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_composer_screen.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_item.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_share.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/scene_item.dart';
import 'package:chatterloop_app/core/utils/upload_limits.dart';
import 'package:chatterloop_app/models/post_models/post_preview_model.dart';
import 'package:chatterloop_app/models/user_models/community_model.dart';
import 'package:chatterloop_app/views/moments/create_moment_screen.dart';
import 'package:chatterloop_app/views/moments/moment_shared_post_card.dart';
import 'package:chatterloop_app/views/search/post_preview_view.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
// The platform interface lets this test hold the real publish flow in preparation.
// ignore: depend_on_referenced_packages
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:visibility_detector/visibility_detector.dart';

const _scene = <String, dynamic>{
  'post_id': 'trail',
  'content_type': 'scene',
  'caption': 'A morning on the trail',
  'entity': {
    'id': 'author',
    'type': 'user',
    'details': {'first_name': 'Anya', 'last_name': 'Reyes', 'username': 'anya'},
  },
  'references': [
    {
      'reference': 'https://example.test/a.mp4',
      'reference_media_type': 'video/mp4'
    },
  ],
  'details': {'has_audio': true, 'duration_ms': 462000},
  'saves_count': 36,
  'score': {'shares_count': 16, 'comments_count': 12},
};

void _serve(Dio dio, Interceptor interceptor) {
  dio.interceptors.insert(0, interceptor);
  addTearDown(() => dio.interceptors.remove(interceptor));
}

class _SceneProcessingStorage extends TestFlutterSecureStoragePlatform {
  _SceneProcessingStorage() : super({});

  Completer<String?>? pending;

  @override
  Future<String?> read(
          {required String key, required Map<String, String> options}) =>
      pending?.future ?? super.read(key: key, options: options);
}

void main() {
  testWidgets('the feed composer exposes the three media destinations',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProfileComposerCard.forActingEntity(
          placeholder: 'Share your thoughts…',
          showMoment: true,
          onPosted: () {},
        ),
      ),
    ));
    expect(find.text('Photos/Videos'), findsOneWidget);
    expect(find.text('Moments'), findsOneWidget);
    expect(find.text('Scenes'), findsOneWidget);
  });

  testWidgets('the community composer offers Scenes but leaves out Moments',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProfileComposerCard.forActingEntity(
          placeholder: 'Share your thoughts…',
          community: const Community(
            realmId: 'realm',
            entityId: 'community',
            name: 'Community',
          ),
          showMoment: true,
          onPosted: () {},
        ),
      ),
    ));
    expect(find.text('Scenes'), findsOneWidget);
    expect(find.text('Moments'), findsNothing);
  });

  testWidgets('a feed Scene opens its fullscreen viewer and stock comments',
      (tester) async {
    final botScene = {
      ..._scene,
      'entity': {
        'id': 'author',
        'type': 'bot',
        'details': {
          'first_name': 'Anya',
          'last_name': 'Reyes',
          'username': 'anya'
        },
      },
    };
    final sceneAuthor = find.byWidgetPredicate((widget) {
      if (widget is! Text || widget.textSpan == null) return false;
      final byline =
          widget.textSpan!.toPlainText(includeSemanticsLabels: false);
      return byline.startsWith('Anya Reyes') &&
          byline.contains(String.fromCharCode(Icons.smart_toy.codePoint));
    });
    await tester.binding.setSurfaceSize(const Size(390, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    FlutterSecureStorage.setMockInitialValues({});
    _serve(ApiClient.userService.dio, InterceptorsWrapper(
      onRequest: (options, handler) {
        final body = options.path.contains('/preview/trail/')
            ? botScene
            : {'results': [], 'count': 0};
        handler.resolve(Response(requestOptions: options, data: body));
      },
    ));
    final router = GoRouter(routes: [
      GoRoute(
        path: '/',
        builder: (_, state) =>
            Scaffold(body: PostCard(post: PostPreview.fromJson(botScene))),
      ),
      GoRoute(
        path: '/scenes/:id',
        builder: (_, state) => PostPreviewScreen(
          postId: state.pathParameters['id']!,
          sceneViewer: true,
          sceneStart: state.extra as SceneViewerState?,
          openComments: state.uri.queryParameters['comments'] == '1',
        ),
      ),
      GoRoute(
        path: '/post/:id',
        builder: (_, state) =>
            PostPreviewScreen(postId: state.pathParameters['id']!),
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    expect(find.text('36'), findsOneWidget);
    expect(find.text('16'), findsOneWidget);
    expect(find.byTooltip('Interaction identity'), findsNothing);
    expect(find.byTooltip('Unmute Scene'), findsOneWidget);
    expect(find.byTooltip('Back'), findsNothing);
    void expectAuthorAboveCaption() {
      final caption = find.text('A morning on the trail', findRichText: true);
      expect(tester.getBottomLeft(sceneAuthor).dy,
          lessThan(tester.getTopLeft(caption).dy));
      expect(tester.getTopLeft(find.byTooltip('Post options')).dy,
          lessThan(tester.getTopLeft(sceneAuthor).dy));
    }

    final cardTop = tester.getTopLeft(find.byType(SceneItem)).dy;
    expect(tester.getTopLeft(sceneAuthor).dy, lessThan(cardTop + 35));
    await tester.tapAt(const Offset(160, 155));
    await tester.pumpAndSettle();
    final screen =
        tester.widget<PostPreviewScreen>(find.byType(PostPreviewScreen));
    expect(screen.sceneViewer, isTrue);
    expect(screen.postId, 'trail');
    expect(find.byTooltip('Mute Scene'), findsOneWidget);
    expect(find.byType(AppBar), findsNothing);
    expect(find.byTooltip('Back'), findsOneWidget);
    expectAuthorAboveCaption();
    expect(tester.getSize(find.byType(SceneItem)).height, closeTo(760, 1));

    await tester.tap(find.text('12'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(tester.getSize(find.byType(SceneItem)).height,
        inExclusiveRange(228, 760));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(SceneItem)).height, closeTo(228, 1));
    expect(find.byType(PostComments), findsOneWidget);
    expect(find.byType(CommentComposer), findsOneWidget);
    await tester.tap(find.text('12'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(tester.getSize(find.byType(SceneItem)).height,
        inExclusiveRange(228, 760));
    await tester.pumpAndSettle();
    expect(find.byType(PostComments), findsNothing);
    expect(tester.getSize(find.byType(SceneItem)).height, closeTo(760, 1));

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.byType(PostPreviewScreen), findsNothing);
    router.go('/post/trail');
    await tester.pumpAndSettle();
    expect(find.byType(SceneItem), findsOneWidget);
    expect(find.byType(AppBar), findsNothing);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('12'));
    final openedScene = find.descendant(
      of: find.byType(PostPreviewScreen),
      matching: find.byType(SceneItem),
    );
    for (var i = 0; i < 10 && openedScene.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(openedScene, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 90));
    expect(tester.getSize(openedScene).height, inExclusiveRange(228, 760));
    await tester.pumpAndSettle();
    expect(tester.getSize(openedScene).height, closeTo(228, 1));
  });

  testWidgets(
      'the Scene interaction chevron overlaps the avatar without presence',
      (tester) async {
    final scene = PostPreview.fromJson({
      ..._scene,
      'approval': 1,
      'community': {'realm_id': 'club', 'name': 'Club', 'is_member': true},
    });
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(child: SizedBox(width: 300, child: PostCard(post: scene))),
      ),
    ));
    final identity = find.byTooltip('Interaction identity');
    final avatar =
        find.descendant(of: identity, matching: find.byType(CLAvatar));
    final chevron = find.descendant(
        of: identity, matching: find.byIcon(Icons.expand_more_rounded));
    expect(tester.widget<CLAvatar>(avatar).entityId, isNull);
    expect(tester.getRect(avatar).overlaps(tester.getRect(chevron)), isTrue);
    await tester.tap(identity);
    await tester.pumpAndSettle();
    expect(find.text('Anonymous member'), findsOneWidget);
  });

  testWidgets('long Scene captions only expand and scroll in the viewer',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final stops = List.generate(36, (i) => 'Trail stop ${i + 1}');
    final caption = stops.join('\n\n');
    Future<void> showScene(String caption, {required bool fullscreen}) =>
        tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: PostCard(
              post: PostPreview.fromJson({
                ..._scene,
                'caption': caption,
                'references': [],
              }),
              sceneFullscreen: fullscreen,
            ),
          ),
        ));
    final captionText = find.text(stops.join(' '));
    final captionScroll = find.descendant(
      of: find.byType(SceneItem),
      matching: find.byType(Scrollable),
    );
    final captionScrollbar = find.descendant(
      of: find.byType(SceneItem),
      matching: find.byType(RawScrollbar),
    );
    void expectCollapsedCaption() {
      final text = tester.widget<Text>(captionText);
      expect(text.maxLines, 2);
      expect(text.overflow, TextOverflow.ellipsis);
      expect(captionScroll, findsNothing);
      expect(captionScrollbar, findsNothing);
    }

    await showScene(caption, fullscreen: false);
    expectCollapsedCaption();
    expect(find.text('See more'), findsNothing);
    expect(find.text('More'), findsNothing);

    await showScene(caption, fullscreen: true);
    expectCollapsedCaption();
    await tester.tap(find.text('See more'));
    await tester.pumpAndSettle();
    expect(find.text(caption), findsOneWidget);
    expect(
        tester.widget<RawScrollbar>(captionScrollbar).thumbVisibility, isTrue);
    final position = tester.state<ScrollableState>(captionScroll).position;
    expect(position.maxScrollExtent, greaterThan(0));
    await tester.drag(captionScroll, const Offset(0, -90));
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));

    await tester.tap(find.text('See less'));
    await tester.pumpAndSettle();
    expectCollapsedCaption();
    expect(find.text('See more'), findsOneWidget);

    const shortLines = 'One\nTwo\nThree';
    await showScene(shortLines, fullscreen: true);
    expect(find.text('One Two Three'), findsOneWidget);
    expect(find.text('See more'), findsOneWidget);
    await tester.tap(find.text('See more'));
    await tester.pumpAndSettle();
    expect(find.text(shortLines), findsOneWidget);
  });

  testWidgets('a shared Scene uses a regular post with a nested Scene',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final detector = VisibilityDetectorController.instance;
    final interval = detector.updateInterval;
    detector.updateInterval = Duration.zero;
    addTearDown(() => detector.updateInterval = interval);
    _serve(
        ApiClient.userService.dio,
        InterceptorsWrapper(
          onRequest: (options, handler) => handler.resolve(
            Response(requestOptions: options, data: _scene),
          ),
        ));
    final share = PostPreview.fromJson({
      'post_id': 'repost',
      'content_type': 'shared_post',
      'file_type': 'shared_post',
      'caption': 'Look at this trail',
      'is_shared': true,
      'references': [
        {'reference': 'trail', 'reference_media_type': 'shared_post'},
      ],
    });
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: PostItem(post: share))),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Look at this trail', findRichText: true), findsOneWidget);
    final cards = tester.widgetList<PostCard>(find.byType(PostCard)).toList();
    expect(cards.map((card) => card.post.isScene), [false, true]);
    expect(find.byType(SceneItem), findsOneWidget);
    final outlinedContainers = find.ancestor(
      of: find.byType(SceneItem),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.decoration is BoxDecoration &&
            (widget.decoration! as BoxDecoration).border != null,
      ),
    );
    expect(outlinedContainers, findsOneWidget);
  });

  testWidgets('the existing share composer previews the original Scene',
      (tester) async {
    final router = GoRouter(routes: [
      GoRoute(
        path: '/',
        builder: (context, _) => Scaffold(
          body: TextButton(
            onPressed: () =>
                showSharePostSheet(context, post: PostPreview.fromJson(_scene)),
            child: const Text('Open share composer'),
          ),
        ),
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.tap(find.text('Open share composer'));
    await tester.pumpAndSettle();

    expect(find.byType(PostComposerScreen), findsOneWidget);
    expect(find.byType(SceneItem), findsOneWidget);
  });

  testWidgets('a Scene shared as a Moment offers inline Scene playback',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: 280,
            child: MomentSharedPostCard(post: PostPreview.fromJson(_scene)),
          ),
        ),
      ),
    ));
    expect(find.text('Shared Scene'), findsOneWidget);
    expect(find.byType(SceneItem), findsOneWidget);
    expect(find.byTooltip('Play Scene'), findsOneWidget);
  });

  testWidgets('Scene details are a separate step and preserve caption and tags',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    const community = Community(
      realmId: 'realm-1',
      entityId: 'community-1',
      name: 'Weekend Trails',
      isMember: true,
      isPrivate: true,
    );
    _serve(
        ApiClient.userService.dio,
        InterceptorsWrapper(
          onRequest: (options, handler) => handler.resolve(
            Response(requestOptions: options, data: {
              'results': options.queryParameters['joined'] == 'true'
                  ? [
                      {
                        'realm_id': community.realmId,
                        'entity_id': community.entityId,
                        'name': community.name,
                        'is_member': community.isMember,
                        'is_private': community.isPrivate,
                      },
                    ]
                  : [
                      {
                        'entity_id': 'user-1',
                        'type': 'user',
                        'display_name': 'Mia Walker',
                        'handle': 'mia',
                      },
                    ],
            }),
          ),
        ));
    await tester.binding.setSurfaceSize(const Size(390, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final edit = Composition(clips: [
      MediaLayer(
        source: MediaSource(
          path: '/fixtures/scene.jpg',
          kind: MediaKind.image,
          duration: const Duration(seconds: 5),
          width: 1080,
          height: 1920,
        ),
      ),
    ]);
    await tester.pumpWidget(MaterialApp(
      home: CreateMomentScreen(
        isScene: true,
        initialEdit: edit,
        sceneCommunity: community,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Tags'), findsNothing);
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.byType(PostComposerScreen), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);
    final destination =
        find.widgetWithText(PostComposerChoice, 'Weekend Trails');
    expect(tester.widget<PostComposerChoice>(destination).selected, isTrue);
    expect(find.text('Members only'), findsOneWidget);
    final anonymous = find.text('Post anonymously');
    expect(
        find.ancestor(
            of: anonymous, matching: find.byType(SingleChildScrollView)),
        findsOneWidget);
    final anonymousSwitch = find.widgetWithText(ListTile, 'Post anonymously');
    await tester.ensureVisible(anonymousSwitch);
    await tester.tap(anonymousSwitch);
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<Switch>(find.descendant(
                of: anonymousSwitch, matching: find.byType(Switch)))
            .value,
        isTrue);
    final timeline = find.widgetWithText(PostComposerChoice, 'Your timeline');
    await tester.ensureVisible(timeline);
    await tester.tap(timeline);
    await tester.pumpAndSettle();
    expect(anonymous, findsNothing);
    final private = find.widgetWithText(PostComposerChoice, 'Only me');
    await tester.ensureVisible(private);
    await tester.tap(private);
    await tester.pumpAndSettle();
    expect(tester.widget<PostComposerChoice>(private).selected, isTrue);
    final caption = find.widgetWithText(TextField, 'Add a caption (optional)');
    await tester.ensureVisible(caption);
    await tester.enterText(caption, 'Afternoon on the trail');
    final tagSearch =
        find.widgetWithText(TextField, 'Search people, pages, or bots');
    await tester.ensureVisible(tagSearch);
    await tester.enterText(tagSearch, 'Mia');
    await tester.pumpAndSettle();
    final result = find.byKey(const ValueKey('post-tag-result-user-1'));
    await tester.ensureVisible(result);
    await tester.tap(result);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('post-tag-user-1')), findsOneWidget);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Next'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.byKey(const ValueKey('post-tag-user-1')), findsOneWidget);
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Afternoon on the trail'), findsOneWidget);
    expect(tester.widget<PostComposerChoice>(timeline).selected, isTrue);
    expect(tester.widget<PostComposerChoice>(private).selected, isTrue);
    final removeTag = find.byTooltip('Remove Mia Walker');
    await tester.ensureVisible(removeTag);
    await tester.tap(removeTag);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('post-tag-user-1')), findsNothing);
  });

  testWidgets('Scene processing replaces Share with Cancel and disables Back',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final storage = _SceneProcessingStorage();
    final previous = FlutterSecureStoragePlatform.instance;
    FlutterSecureStoragePlatform.instance = storage;
    addTearDown(() => FlutterSecureStoragePlatform.instance = previous);
    _serve(
        ApiClient.userService.dio,
        InterceptorsWrapper(
          onRequest: (options, handler) => handler.resolve(
            Response(
                requestOptions: options, data: {'results': [], 'count': 0}),
          ),
        ));
    const edit = Composition(clips: [
      MediaLayer(
        source: MediaSource(
          path: '/fixtures/scene.jpg',
          kind: MediaKind.image,
          width: 1080,
          height: 1920,
        ),
      ),
    ]);
    await tester.pumpWidget(const MaterialApp(
      home: CreateMomentScreen(isScene: true, initialEdit: edit),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();

    storage.pending = Completer<String?>();
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();

    final header = find.byType(AppBar);
    final cancel = find.widgetWithText(CLBtn, 'Cancel');
    expect(find.descendant(of: header, matching: cancel), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Share'), findsNothing);
    expect(find.text('Preparing video… 0%'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    final back = find.descendant(
      of: header,
      matching: find.widgetWithIcon(IconButton, Icons.arrow_back),
    );
    expect(tester.widget<IconButton>(back).onPressed, isNull);
    await tester.tapAt(tester.getCenter(back));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Scene details'), findsOneWidget);

    await tester.tap(cancel);
    storage.pending!.complete(null);
    await tester.pumpAndSettle();
    expect(find.text('Scene details'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);
    expect(find.text('Cancel'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(find.text('Next'), findsOneWidget);
  });

  testWidgets('configured Scene limits gate publishing while keeping export',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(UploadLimits.reset);
    UploadLimits.applyJson({
      'limits': {
        'scene': {
          'maxMB': 240,
          'maxSeconds': 300,
          'types': ['video/mp4']
        },
        'moment': {'maxSeconds': 75},
      },
    });
    final video = Composition(clips: [
      MediaLayer(
          source: MediaSource(
        path: '/fixtures/scene.mp4',
        kind: MediaKind.video,
        duration: const Duration(minutes: 6),
        width: 1080,
        height: 1920,
      )),
    ]);
    await tester.pumpWidget(MaterialApp(
        home: CreateMomentScreen(isScene: true, initialEdit: video)));
    await tester.pump();
    expect(find.text('New Scene'), findsOneWidget);
    expect(find.textContaining('Over 5 minutes'), findsOneWidget);
    expect(tester.widget<CLBtn>(find.widgetWithText(CLBtn, 'Next')).onPressed,
        isNull);
    expect(
        tester
            .widget<IconButton>(find.ancestor(
                of: find.byTooltip('Save to device'),
                matching: find.byType(IconButton)))
            .onPressed,
        isNotNull);
    expect(UploadLimits.of(UploadFeature.scene).maxMB, 240);
    expect(UploadLimits.of(UploadFeature.moment).maxDuration,
        const Duration(seconds: 75));
  });

  test('publishing a community Scene uses the signed create contract',
      () async {
    RequestOptions? request;
    _serve(ApiClient.instance.dio, InterceptorsWrapper(
      onRequest: (options, handler) {
        request = options;
        handler.resolve(Response(requestOptions: options, data: {
          'status': true,
          'result': {'post_id': 'trail', 'approval': 1},
        }));
      },
    ));
    final approval =
        await NewsfeedApi(authToken: 'test-actor').createSceneRequest(
      mediaUrl: 'https://example.test/a.mp4',
      posterUrl: 'https://example.test/a.jpg',
      caption: 'A morning on the trail',
      privacy: 'public',
      taggedEntityIds: ['tagged-entity'],
      communityEntityId: 'hikers',
      isAnonymous: true,
    );
    expect(approval, 1);
    expect(request?.path, '/posts/scenes/create');
    expect(request?.extra['authToken'], 'test-actor');
    expect(
        JwtCodec.decode(request!.data['token'] as String),
        containsPair('content', {
          'reference': {
            'reference': 'https://example.test/a.mp4',
            'referenceMediaType': 'video/mp4',
          },
          'data': 'A morning on the trail',
        }));
    final payload = JwtCodec.decode(request!.data['token'] as String);
    expect(payload, containsPair('community_entity_id', 'hikers'));
    expect(payload, containsPair('is_anonymous', true));
    expect(
        payload,
        containsPair('tagging', {
          'isTagged': true,
          'users': ['tagged-entity'],
        }));
    expect(
        payload, containsPair('poster', {'url': 'https://example.test/a.jpg'}));
  });
}
