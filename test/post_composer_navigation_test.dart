import 'dart:async';

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/api_client.dart';
import 'package:chatterloop_app/core/requests/community_api.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_composer.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_composer_screen.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_share.dart';
import 'package:chatterloop_app/models/post_models/post_preview_model.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';

Finder _tab(String name) => find.byKey(ValueKey('post-composer-tab-$name'));

Future<void> _open(
  WidgetTester tester,
  Future<bool> Function(BuildContext) open, {
  Brightness brightness = Brightness.light,
}) async {
  await tester.binding.setSurfaceSize(const Size(390, 720));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(MaterialApp(
    theme: buildCLTheme(brightness),
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => open(context),
          child: const Text('Open composer'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('Open composer'));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    final font = FontLoader('Inter');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
      font.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await font.load();
  });

  testWidgets('create opens Write full-screen and keeps the draft across tabs',
      (tester) async {
    await _open(tester, showCreatePostSheet);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('Create a post'), findsOneWidget);
    expect(find.text('Add photo/video'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'A draft caption');
    await tester.tap(_tab('audience'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connections'));
    await tester.pumpAndSettle();
    await tester.tap(_tab('write'));
    await tester.pumpAndSettle();
    expect(find.text('A draft caption'), findsOneWidget);
    expect(find.text('Connections'), findsOneWidget);
    expect(tester.widget<InkWell>(_tab('location')).onTap, isNull);
  });

  testWidgets(
      'profile photo keeps Write available and disables Tags and Post in',
      (tester) async {
    await _open(
        tester,
        (context) =>
            showCreatePostSheet(context, mode: ComposerMode.profilePhoto));
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('Choose a photo'), findsOneWidget);
    expect(tester.widget<InkWell>(_tab('tags')).onTap, isNull);
    expect(tester.widget<InkWell>(_tab('destination')).onTap, isNull);
  });

  testWidgets('share opens in dark mode with the original and no upload card',
      (tester) async {
    final post = PostPreview.fromJson({
      'post_id': 'share-source',
      'caption': 'Original caption',
      'entity': {
        'entity_id': 'author',
        'name': 'Jules Cruz',
        'entity_type': 'user',
      },
    });
    await _open(tester, (context) => showSharePostSheet(context, post: post),
        brightness: Brightness.dark);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('Post to share'), findsOneWidget);
    expect(find.text('Original caption'), findsOneWidget);
    expect(find.text('Add photo/video'), findsNothing);
    expect(Theme.of(tester.element(_tab('write'))).brightness, Brightness.dark);
  });

  testWidgets('the photo shortcut stacks attachments and ends with an add card',
      (tester) async {
    final previous = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance = _FixtureGallery();
    addTearDown(() => ImagePickerPlatform.instance = previous);
    await _open(
        tester, (context) => showCreatePostSheet(context, withMedia: true));

    final tiles = find.byType(PostMediaPreviewTile);
    await tester.runAsync(() async {
      final deadline = DateTime.now().add(const Duration(seconds: 3));
      while (
          tiles.evaluate().length != 4 && DateTime.now().isBefore(deadline)) {
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
    expect(tiles, findsNWidgets(4));
    final add = find
        .ancestor(
            of: find.text('Add photo/video'), matching: find.byType(InkWell))
        .first;
    expect(tester.getSize(add), tester.getSize(tiles.at(0)));
    expect(tester.getTopLeft(tiles.at(3)).dy,
        greaterThan(tester.getTopLeft(tiles.at(0)).dy));
    expect(tester.getTopLeft(add).dy, tester.getTopLeft(tiles.at(3)).dy);
    expect(tester.getTopLeft(add).dx,
        greaterThan(tester.getTopLeft(tiles.at(3)).dx));
    await tester.tap(find.byTooltip('Remove photo').first);
    await tester.pumpAndSettle();
    expect(tiles, findsNWidgets(3));
  });

  final tagSearchTextScales = ValueVariant<double>({1.0, 1.6});
  testWidgets(
      'Tags use avatars and standard entity markers in results and chips',
      (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue =
        tagSearchTextScales.currentValue!;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    Object? requestedTypes;
    final searchResponse = Completer<void>();
    final request = InterceptorsWrapper(onRequest: (options, handler) async {
      requestedTypes = options.queryParameters['types'];
      await searchResponse.future;
      handler.resolve(Response(requestOptions: options, data: {
        'results': [
          {
            'entity_id': 'page-1',
            'handle': 'trailjournal',
            'display_name': 'Trail Journal',
            'type': 'realm',
            'realm_type': 'page',
            'is_verified': true,
            'profile': 'assets/images/default.png',
          },
          {
            'entity_id': 'user-1',
            'handle': 'trailmia',
            'display_name': 'Mia Walker',
            'type': 'user',
          },
          {
            'entity_id': 'bot-1',
            'handle': 'trailplanner',
            'display_name': 'Trail Planner',
            'type': 'bot',
          },
        ],
      }));
    });
    final dio = ApiClient.userService.dio;
    dio.interceptors.insert(0, request);
    addTearDown(() => dio.interceptors.remove(request));
    await _open(tester, showCreatePostSheet);
    await tester.tap(_tab('tags'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'trail');
    await tester.pump(const Duration(milliseconds: 100));
    final placeholder = find.byKey(const ValueKey('post-tag-skeleton-row-0'));
    expect(placeholder, findsOneWidget);
    final placeholderSize = tester.getSize(placeholder);
    final secondPlaceholder =
        find.byKey(const ValueKey('post-tag-skeleton-row-1'));
    expect(
        tester.getTopLeft(secondPlaceholder).dy -
            tester.getBottomLeft(placeholder).dy,
        4);
    expect(find.bySemanticsLabel('Searching for people, pages, and bots'),
        findsOneWidget);
    expect(find.byType(CheckboxListTile), findsNothing);

    await tester.tap(_tab('write'));
    await tester.pumpAndSettle();
    await tester.tap(_tab('tags'));
    await tester.pump();
    expect(placeholder, findsOneWidget);

    searchResponse.complete();
    await tester.pumpAndSettle();
    expect(requestedTypes, 'user,realm,bot');
    expect(placeholder, findsNothing);

    final page = find.byKey(const ValueKey('post-tag-result-page-1'));
    final person = find.byKey(const ValueKey('post-tag-result-user-1'));
    final bot = find.byKey(const ValueKey('post-tag-result-bot-1'));
    for (final result in [page, person, bot]) {
      expect(tester.getSize(result), placeholderSize);
    }
    expect(find.descendant(of: page, matching: find.byIcon(Icons.verified)),
        findsOneWidget);
    expect(
        find.descendant(of: page, matching: find.byIcon(Icons.flag_outlined)),
        findsOneWidget);
    expect(find.descendant(of: bot, matching: find.byIcon(Icons.smart_toy)),
        findsWidgets);
    expect(find.text('@trailmia'), findsOneWidget);
    expect(find.textContaining('Person'), findsNothing);
    expect(tester.getTopLeft(person).dy - tester.getBottomLeft(page).dy, 4);
    await tester.tap(page);
    await tester.pumpAndSettle();
    await tester.tap(_tab('write'));
    await tester.pumpAndSettle();
    final chip =
        tester.widget<InputChip>(find.byKey(const ValueKey('post-tag-page-1')));
    expect((chip.avatar! as CLAvatar).src, 'assets/images/default.png');
  }, variant: tagSearchTextScales);

  testWidgets('Tags centers the hint in the remaining list area',
      (tester) async {
    final dio = ApiClient.userService.dio;
    final request = InterceptorsWrapper(onRequest: (options, handler) {
      handler.resolve(Response(requestOptions: options, data: {'results': []}));
    });
    dio.interceptors.insert(0, request);
    addTearDown(() => dio.interceptors.remove(request));

    final post = PostPreview.fromJson({'post_id': 'share-source'});
    await _open(tester, (context) => showSharePostSheet(context, post: post),
        brightness: Brightness.dark);
    await tester.tap(_tab('tags'));
    await tester.pumpAndSettle();
    final banner = find.byKey(const ValueKey('post-tag-empty-banner'));
    expect(find.text('Find people to tag'), findsOneWidget);
    expect(find.text('Search by name or @username.'), findsOneWidget);
    expect(banner, findsOneWidget);

    void expectCenteredHint() {
      final hint =
          find.descendant(of: banner, matching: find.byType(CLEmptyState));
      final list = find.ancestor(of: banner, matching: find.byType(Scrollable));
      expect(tester.getCenter(hint), tester.getCenter(banner));
      expect(
          tester.getBottomLeft(list).dy - tester.getBottomLeft(banner).dy, 24);
    }

    expectCenteredHint();
    final initialHeight = tester.getSize(banner).height;
    await tester.enterText(find.byType(TextField), 'missing');
    await tester.pumpAndSettle();
    expect(find.text('No matches found'), findsOneWidget);
    expect(find.text('Try another name or @username.'), findsOneWidget);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.binding.setSurfaceSize(const Size(390, 540));
    await tester.pumpAndSettle();
    expect(tester.getSize(banner).height, lessThan(initialHeight));
    expectCenteredHint();

    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(find.text('Find people to tag'), findsOneWidget);
  });

  testWidgets('private sharing fixes the destination and pins anonymity',
      (tester) async {
    final post = PostPreview.fromJson({
      'post_id': 'private-source',
      'caption': 'A community post',
      'entity': {'entity_id': 'author', 'name': 'Jules Cruz'},
      'community': {
        'realm_id': 'club',
        'entity_id': 'club-entity',
        'name': 'Weekend Walks',
        'is_private': true,
        'is_member': true,
      },
    });
    await _open(tester, (context) => showSharePostSheet(context, post: post));
    expect(tester.widget<InkWell>(_tab('audience')).onTap, isNull);
    final anonymity = find.text('Post anonymously');
    final footerTop = tester.getTopLeft(anonymity).dy;
    await tester.tap(_tab('destination'));
    await tester.pumpAndSettle();
    expect(find.text('Your timeline'), findsNothing);
    expect(find.text('Weekend Walks'), findsNWidgets(2));
    expect(tester.getTopLeft(anonymity).dy, footerTop);
    await tester.tap(anonymity);
    await tester.pumpAndSettle();
    await tester.tap(_tab('write'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(anonymity).dy, footerTop);
    expect(find.text('A community post'), findsOneWidget);
  });

  testWidgets(
      'Post in keeps matching placeholders until the final community page',
      (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    FlutterSecureStorage.setMockInitialValues({'token': 'fixture-token'});
    final lastPage = Completer<void>();
    final requestedPages = <int>[];
    final request = InterceptorsWrapper(onRequest: (options, handler) async {
      final page = options.queryParameters['page'] as int;
      requestedPages.add(page);
      if (page == 2) await lastPage.future;
      handler.resolve(Response(requestOptions: options, data: {
        'next': page == 1 ? '?page=2' : null,
        'results': [
          {
            'realm_id': 'club-$page',
            'entity_id': 'club-entity-$page',
            'name': page == 1 ? 'Weekend Walks' : 'Trail Notes',
            'is_member': true,
          },
        ],
      }));
    });
    final dio = ApiClient.userService.dio;
    dio.interceptors.insert(0, request);
    addTearDown(() => dio.interceptors.remove(request));
    await _open(tester, showCreatePostSheet, brightness: Brightness.dark);
    await tester.tap(_tab('destination'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(requestedPages, [1, 2]);
    expect(find.text('Your timeline'), findsNothing);
    expect(find.text('Weekend Walks'), findsNothing);
    expect(find.bySemanticsLabel('Loading post destinations'), findsOneWidget);
    final placeholder =
        find.byKey(const ValueKey('post-destination-skeleton-0'));
    expect(placeholder, findsOneWidget);
    final placeholderSize = tester.getSize(placeholder);
    final heading = find.byWidgetPredicate(
        (widget) => widget is PostComposerHeading && widget.text == 'Post in');
    final headingGap =
        tester.getTopLeft(placeholder).dy - tester.getBottomLeft(heading).dy;

    lastPage.complete();
    await tester.pumpAndSettle();
    expect(placeholder, findsNothing);
    expect(find.text('Your timeline'), findsNWidgets(2));
    expect(find.text('Weekend Walks'), findsOneWidget);
    expect(find.text('Trail Notes'), findsOneWidget);
    final cards = find.byType(PostComposerChoice);
    expect(cards, findsNWidgets(3));
    expect(tester.getTopLeft(cards.first).dy - tester.getBottomLeft(heading).dy,
        headingGap);
    for (var index = 0; index < 3; index++) {
      expect(tester.getSize(cards.at(index)), placeholderSize);
    }
  });

  testWidgets('Post in retries failed loading and supports an empty list',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({'token': 'fixture-token'});
    var fail = true;
    final request = InterceptorsWrapper(onRequest: (options, handler) {
      if (fail) {
        handler.reject(DioException(requestOptions: options));
      } else {
        handler
            .resolve(Response(requestOptions: options, data: {'results': []}));
      }
    });
    final dio = ApiClient.userService.dio;
    dio.interceptors.insert(0, request);
    addTearDown(() => dio.interceptors.remove(request));
    await _open(tester, showCreatePostSheet);
    await tester.tap(_tab('destination'));
    await tester.pumpAndSettle();
    expect(find.text('Couldn’t load your communities.'), findsOneWidget);
    expect(find.text('Your timeline'), findsNothing);

    fail = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.byType(PostComposerChoice), findsOneWidget);
    expect(find.text('Your timeline'), findsNWidgets(2));
  });

  testWidgets(
      'visited destination options refresh when community access changes',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({'token': 'fixture-token'});
    var eligible = false;
    final requestedJoined = <Object?>[];
    final request = InterceptorsWrapper(onRequest: (options, handler) {
      requestedJoined.add(options.queryParameters['joined']);
      handler.resolve(Response(requestOptions: options, data: {
        'results': [
          if (eligible)
            {
              'realm_id': 'club',
              'entity_id': 'club-entity',
              'name': 'Weekend Walks',
              'is_member': true,
            },
        ],
      }));
    });
    final dio = ApiClient.userService.dio;
    dio.interceptors.insert(0, request);
    addTearDown(() => dio.interceptors.remove(request));
    await _open(tester, showCreatePostSheet);
    await tester.tap(_tab('destination'));
    await tester.pumpAndSettle();
    expect(find.text('Weekend Walks'), findsNothing);
    eligible = true;
    communityChanges.value++;
    await tester.pumpAndSettle();
    expect(find.text('Weekend Walks'), findsOneWidget);
    expect(requestedJoined, ['true', 'true']);
  });
}

class _FixtureGallery extends ImagePickerPlatform {
  @override
  Future<List<XFile>> getMedia({required MediaOptions options}) async => [
        XFile('assets/images/default.png'),
        XFile('assets/images/servericon.png'),
        XFile('assets/images/group-chat-icon.jpg'),
        XFile('assets/images/chatterloop.png'),
      ];
}
