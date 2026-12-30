import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/redux/state.dart';
import 'package:chatterloop_app/core/requests/api_client.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_composer.dart';
import 'package:chatterloop_app/core/utils/sse_events.dart';
import 'package:chatterloop_app/models/user_models/user_auth_model.dart';
import 'package:chatterloop_app/views/profile/user_profile_view.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_redux/flutter_redux.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:redux/redux.dart';

enum _ContactState { none, sent, received, accepted }

class _ProfileAdapter implements HttpClientAdapter {
  _ProfileAdapter(
      {this.connectionStats,
      this.canView = true,
      this.diaryUnavailable = false,
      this.hasProfileEntity = true,
      this.followNeedsApproval = false,
      this.contactState = _ContactState.none});

  final diaryPaths = <String>[];
  final Map<String, int?>? connectionStats;
  final bool canView;
  final bool diaryUnavailable;
  final bool hasProfileEntity;
  final bool followNeedsApproval;
  bool follows = false;
  bool followPending = false;
  _ContactState contactState;
  int connectionCountDelta = 0;
  int profileLoads = 0;
  Completer<void>? nextProfileResponse;
  bool profileUnavailable = false;

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final path = options.path;
    final Map<String, dynamic> body;
    if (path.startsWith('/api/user/auth/')) {
      profileLoads++;
      if (profileUnavailable) {
        return ResponseBody.fromString(
            '{"message":"Profile not available"}', 404);
      }
      final responseBarrier = nextProfileResponse;
      nextProfileResponse = null;
      final username =
          Uri.parse(path).pathSegments.where((s) => s.isNotEmpty).last;
      body = {
        'data': {
          'id': '$username-account',
          'entityID': hasProfileEntity ? '$username-entity' : '',
          'userID': username,
          'fullname': {'firstName': username},
          'dateCreated': {'date': '07/18/2026'},
          'canView': canView,
          'connection': {
            'connection_id': 'contact-1',
            'is_connection_present': contactState != _ContactState.none,
            'is_connection_handshaked': contactState == _ContactState.accepted,
            'is_user_connection_initiator': contactState == _ContactState.sent,
          },
          'is_follower': follows,
          'is_follow_pending': followPending,
          'connectionStats': connectionStats == null
              ? null
              : {
                  ...connectionStats!,
                  'connectionCount': connectionStats!['connectionCount']! +
                      connectionCountDelta,
                  'followerCount':
                      connectionStats!['followerCount']! + (follows ? 1 : 0),
                },
        },
      };
      await responseBarrier?.future;
    } else if (path == '/api/realm/follow') {
      final requestedFollow = options.method == 'POST';
      follows = requestedFollow && !followNeedsApproval;
      followPending = requestedFollow && followNeedsApproval;
      body = {'status': true, 'is_pending': followPending};
    } else if (path == '/api/user/contacts') {
      if (options.method == 'PUT') connectionCountDelta++;
      if (options.method == 'DELETE' &&
          contactState == _ContactState.accepted) {
        connectionCountDelta--;
      }
      contactState = switch (options.method) {
        'POST' => _ContactState.sent,
        'PUT' => _ContactState.accepted,
        _ => _ContactState.none,
      };
      body = {'status': true};
    } else if (path.startsWith('/api/diary/')) {
      diaryPaths.add(path);
      if (diaryUnavailable) return ResponseBody.fromString('{}', 503);
      body = {'user': 'owner', 'total_entries': 2, 'top_tags': []};
    } else {
      body = {'results': []};
    }
    return ResponseBody.fromString(jsonEncode(body), 200, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

Future<_ProfileAdapter> _openProfile(WidgetTester tester, String username,
    {Map<String, int?>? connectionStats,
    bool canView = true,
    bool diaryUnavailable = false,
    bool hasProfileEntity = true,
    bool authenticated = true,
    bool followNeedsApproval = false,
    _ContactState contactState = _ContactState.none}) async {
  final adapter = _ProfileAdapter(
      connectionStats: connectionStats,
      canView: canView,
      diaryUnavailable: diaryUnavailable,
      hasProfileEntity: hasProfileEntity,
      followNeedsApproval: followNeedsApproval,
      contactState: contactState);
  final dio = ApiClient.userService.dio;
  final originalAdapter = dio.httpClientAdapter;
  final originalInterceptors = dio.interceptors.toList();
  dio.interceptors.clear(keepImplyContentTypeInterceptor: false);
  dio.httpClientAdapter = adapter;
  addTearDown(() {
    dio.httpClientAdapter = originalAdapter;
    dio.interceptors
      ..clear(keepImplyContentTypeInterceptor: false)
      ..addAll(originalInterceptors);
  });

  final user = UserAccount.fromDjangoJwt(
    {'id': 'owner-account', 'username': 'owner'},
    personalEntityId: 'owner-entity',
  );
  final store = Store<AppState>((state, _) => state,
      initialState: AppState(userAuth: UserAuth(authenticated, user)));
  await tester.pumpWidget(StoreProvider<AppState>(
    store: store,
    child: MaterialApp(
      theme: buildCLTheme(Brightness.light),
      home: UserProfileScreen(username: username),
    ),
  ));
  await tester.pumpAndSettle();
  return adapter;
}

void main() {
  const connectionStats = {
    'connectionCount': 128,
    'followerCount': 342,
    'mutualConnectionCount': 4,
  };

  testWidgets('another person’s profile makes no diary request',
      (tester) async {
    final adapter = await _openProfile(tester, 'visitor');

    expect(find.text('@visitor'), findsOneWidget);
    expect(find.text('Diary'), findsNothing);
    expect(adapter.diaryPaths, isEmpty);
  });

  testWidgets('the owner sees a diary summary from the account endpoint',
      (tester) async {
    final adapter = await _openProfile(tester, 'owner');

    expect(find.text('Diary'), findsOneWidget);
    expect(find.text('2 entries'), findsOneWidget);
    expect(adapter.diaryPaths, ['/api/diary/total/']);
  });

  testWidgets('connection counts each appear on a line below profile details',
      (tester) async {
    await _openProfile(tester, 'visitor', connectionStats: connectionStats);

    final joined = find.text('Joined 18th of July 2026');
    final connections = find.text('Connected with 128 contacts');
    final followers = find.text('Followed by 342 profiles');
    final mutual = find.text('You share 4 contacts');
    expect(connections, findsOneWidget);
    expect(followers, findsOneWidget);
    expect(mutual, findsOneWidget);
    expect(joined, findsOneWidget);
    for (final row in [connections, followers, mutual]) {
      expect(tester.widget<Text>(row).maxLines, 1);
    }
    expect(tester.getTopLeft(joined).dy,
        lessThan(tester.getTopLeft(connections).dy));
    expect(tester.getTopLeft(connections).dy,
        lessThan(tester.getTopLeft(followers).dy));
    expect(tester.getTopLeft(followers).dy,
        lessThan(tester.getTopLeft(mutual).dy));

    final detailsCard =
        find.ancestor(of: joined, matching: find.byType(CLCard));
    final contactsCard =
        find.ancestor(of: connections, matching: find.byType(CLCard));
    expect(
        tester.getTopLeft(contactsCard).dy -
            tester.getBottomLeft(detailsCard).dy,
        CLSpacing.profileSectionGap);
  });

  testWidgets('owner counts come before Diary and omit the mutual row',
      (tester) async {
    await _openProfile(tester, 'owner', connectionStats: {
      'connectionCount': 1,
      'followerCount': 1,
      'mutualConnectionCount': null,
    });

    expect(find.text('Connected with 1 contact'), findsOneWidget);
    final follower = find.text('Followed by 1 profile');
    final diary = find.text('Diary');
    expect(follower, findsOneWidget);
    expect(diary, findsOneWidget);
    expect(find.textContaining('You share'), findsNothing);
    expect(
        tester.getTopLeft(follower).dy, lessThan(tester.getTopLeft(diary).dy));
  });

  for (final (username, diaryUnavailable) in [
    ('visitor', false),
    ('owner', true)
  ]) {
    testWidgets('$username has one card gap when Diary is absent',
        (tester) async {
      await _openProfile(tester, username,
          connectionStats: connectionStats, diaryUnavailable: diaryUnavailable);

      final contacts = find.ancestor(
          of: find.text('Connected with 128 contacts'),
          matching: find.byType(CLCard));
      final composer = find.byType(ProfileComposerCard);
      expect(find.text('Diary'), findsNothing);
      expect(tester.getTopLeft(composer).dy - tester.getBottomLeft(contacts).dy,
          CLSpacing.profileSectionGap);
    });
  }

  testWidgets(
      'visible Diary and composer each follow their previous card by one gap',
      (tester) async {
    await _openProfile(tester, 'owner', connectionStats: connectionStats);

    final contacts = find.ancestor(
        of: find.text('Connected with 128 contacts'),
        matching: find.byType(CLCard));
    final diary =
        find.ancestor(of: find.text('Diary'), matching: find.byType(CLCard));
    final composer = find.byType(ProfileComposerCard);
    expect(tester.getTopLeft(diary).dy - tester.getBottomLeft(contacts).dy,
        CLSpacing.profileSectionGap);
    expect(tester.getTopLeft(composer).dy - tester.getBottomLeft(diary).dy,
        CLSpacing.profileSectionGap);
  });

  testWidgets('posts follow Contacts by one gap when the composer is absent',
      (tester) async {
    await _openProfile(tester, 'visitor',
        connectionStats: connectionStats, hasProfileEntity: false);

    final contacts = find.ancestor(
        of: find.text('Connected with 128 contacts'),
        matching: find.byType(CLCard));
    final posts = find.byType(CLSectionEmpty);
    expect(find.byType(ProfileComposerCard), findsNothing);
    expect(tester.getTopLeft(posts).dy - tester.getBottomLeft(contacts).dy,
        CLSpacing.profileSectionGap);
  });

  testWidgets('a locked profile hides its counts', (tester) async {
    await _openProfile(tester, 'visitor',
        connectionStats: connectionStats, canView: false);

    expect(find.text('Connected with 128 contacts'), findsNothing);
    expect(find.text('Followed by 342 profiles'), findsNothing);
    final details = find.ancestor(
        of: find.text('Joined 18th of July 2026'),
        matching: find.byType(CLCard));
    final notice = find.ancestor(
        of: find.text('This account is private'),
        matching: find.byType(CLCard));
    expect(tester.getTopLeft(notice).dy - tester.getBottomLeft(details).dy,
        CLSpacing.profileSectionGap);
  });

  testWidgets('a signed-out session hides profile counts', (tester) async {
    await _openProfile(tester, 'visitor',
        connectionStats: connectionStats, authenticated: false);

    expect(find.text('Connected with 128 contacts'), findsNothing);
    expect(find.text('Followed by 342 profiles'), findsNothing);
  });

  testWidgets('following and unfollowing reload the approved follower total',
      (tester) async {
    await _openProfile(tester, 'visitor', connectionStats: connectionStats);

    await tester.tap(find.text('Follow'));
    await tester.pumpAndSettle();
    expect(find.text('Followed by 343 profiles'), findsOneWidget);

    await tester.tap(find.text('Following'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unfollow'));
    await tester.pumpAndSettle();
    expect(find.text('Followed by 342 profiles'), findsOneWidget);
  });

  testWidgets('pending follow requests leave the approved follower total alone',
      (tester) async {
    await _openProfile(tester, 'visitor',
        connectionStats: connectionStats, followNeedsApproval: true);

    await tester.tap(find.text('Follow'));
    await tester.pumpAndSettle();
    expect(find.text('Requested'), findsOneWidget);
    expect(find.text('Followed by 342 profiles'), findsOneWidget);
  });

  testWidgets('a sent request and its cancellation both refresh counts',
      (tester) async {
    final adapter =
        await _openProfile(tester, 'visitor', connectionStats: connectionStats);
    final initialLoads = adapter.profileLoads;

    await tester.tap(find.text('Add Contact'));
    await tester.pumpAndSettle();
    expect(adapter.profileLoads, initialLoads + 1);
    expect(find.text('Connected with 128 contacts'), findsOneWidget);

    await tester.tap(find.text('Cancel Request'));
    await tester.pumpAndSettle();
    expect(adapter.profileLoads, initialLoads + 2);
    expect(find.text('Add Contact'), findsOneWidget);
    expect(find.text('Connected with 128 contacts'), findsOneWidget);
  });

  testWidgets('accepting and removing a contact show the new accepted total',
      (tester) async {
    await _openProfile(tester, 'visitor',
        connectionStats: connectionStats, contactState: _ContactState.received);

    await tester.tap(find.text('Accept'));
    await tester.pumpAndSettle();
    expect(find.text('Connected with 129 contacts'), findsOneWidget);

    await tester.tap(find.text('Connected'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(find.text('Connected with 128 contacts'), findsOneWidget);
  });

  testWidgets('declining a request refreshes the unchanged accepted total',
      (tester) async {
    final adapter = await _openProfile(tester, 'visitor',
        connectionStats: connectionStats, contactState: _ContactState.received);
    final initialLoads = adapter.profileLoads;

    await tester.tap(find.text('Decline'));
    await tester.pumpAndSettle();
    expect(adapter.profileLoads, initialLoads + 1);
    expect(find.text('Add Contact'), findsOneWidget);
    expect(find.text('Connected with 128 contacts'), findsOneWidget);
  });

  testWidgets('an incoming relationship event refreshes the owner’s counts',
      (tester) async {
    final adapter = await _openProfile(tester, 'owner', connectionStats: {
      ...connectionStats,
      'mutualConnectionCount': null,
    });
    addTearDown(() => profileRelationshipUpdates.value = null);

    adapter.connectionCountDelta = 1;
    profileRelationshipUpdates.value =
        const ProfileRelationshipUpdate('counterpart-entity');
    await tester.pumpAndSettle();
    expect(find.text('Connected with 129 contacts'), findsOneWidget);
  });

  testWidgets('an older profile response cannot replace fresher counts',
      (tester) async {
    final adapter =
        await _openProfile(tester, 'visitor', connectionStats: connectionStats);
    addTearDown(() => profileRelationshipUpdates.value = null);
    final firstResponse = Completer<void>();
    adapter.nextProfileResponse = firstResponse;

    void relay(String entityId) {
      profileRelationshipUpdates.value = ProfileRelationshipUpdate(entityId);
    }

    relay('visitor-entity');
    await tester.pump();
    adapter.connectionCountDelta = 1;
    relay('visitor-entity');
    await tester.pumpAndSettle();
    expect(find.text('Connected with 129 contacts'), findsOneWidget);

    firstResponse.complete();
    await tester.pumpAndSettle();
    expect(find.text('Connected with 129 contacts'), findsOneWidget);
  });

  testWidgets('a failed relationship refresh hides previously visible counts',
      (tester) async {
    final adapter =
        await _openProfile(tester, 'visitor', connectionStats: connectionStats);
    addTearDown(() => profileRelationshipUpdates.value = null);

    adapter.profileUnavailable = true;
    profileRelationshipUpdates.value =
        const ProfileRelationshipUpdate('visitor-entity');
    await tester.pumpAndSettle();
    expect(find.text('Connected with 128 contacts'), findsNothing);
    expect(find.text('This profile is unavailable'), findsOneWidget);
  });
}
