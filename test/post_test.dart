// The post feature's logic and layout.
//
// The reaction arithmetic is the part worth pinning: it runs optimistically on
// three surfaces (post card, comment row, and the newsfeed next), and a wrong
// tally is the kind of bug that only shows up as a count that drifts the longer
// you use the app.

import 'package:chatterloop_app/core/design/rails.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/core/redux/types.dart';
import 'package:chatterloop_app/core/requests/newsfeed_api.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_attachments.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_card.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_comments.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_composer.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_item.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_reactions.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_tagging.dart';
import 'package:chatterloop_app/core/utils/view_cache.dart';
import 'package:chatterloop_app/models/post_models/newsfeed_models.dart';
import 'package:chatterloop_app/models/http_models/paged_result.dart';
import 'package:chatterloop_app/models/post_models/post_preview_model.dart';
import 'package:chatterloop_app/models/redux_models/dispatch_model.dart';
import 'package:chatterloop_app/models/user_models/search_result_model.dart';
import 'package:chatterloop_app/models/user_models/user_auth_model.dart';
import 'package:chatterloop_app/views/profile/widgets/profile_header.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:visibility_detector/visibility_detector.dart';

const _author = PostPreviewAuthor(
  entityId: 'e1',
  type: 'user',
  displayName: 'Bartholomew Maximilian Villaverde-Santos',
  handle: 'bart',
  isVerified: true,
);

PostReference _ref(String id, String type) =>
    PostReference(referenceId: id, reference: 'https://x/$id', mediaType: type);

SearchResultUser _searchUser(String name, String entityId) => SearchResultUser(
      id: 'a-$entityId',
      entityId: entityId,
      username: name.toLowerCase(),
      firstName: name,
      middleName: '',
      lastName: '',
      hasConnection: false,
      connectionAccomplished: false,
      isActionByEntity: false,
    );

PostPreviewAuthor _tag(String name, {bool realm = false}) => PostPreviewAuthor(
      entityId: 'e-$name',
      type: realm ? 'realm' : 'user',
      displayName: name,
      handle: name.toLowerCase(),
      isVerified: false,
    );

PostPreview _post({
  PostPreviewAuthor author = _author,
  List<PostReference> references = const [],
  List<PostReactionCount> reactions = const [],
  String? entityReaction,
  bool isShared = false,
  int comments = 0,
  List<PostPreviewAuthor> tagged = const [],
  bool saved = false,
  bool archived = false,
  String privacy = 'public',
  String contentType = 'text',
}) =>
    PostPreview(
      postId: 'p1',
      caption: 'Sunrise run before the rain came in.',
      datePosted: DateTime.now().subtract(const Duration(hours: 2)),
      references: references,
      reactions: reactions,
      author: author,
      likesCount: 0,
      commentsCount: comments,
      isShared: isShared,
      entityReaction: entityReaction,
      tagged: tagged,
      isSaved: saved,
      isArchived: archived,
      privacyStatus: privacy,
      contentType: contentType,
    );

void main() {
  _pagedResultTolerance();

  // Every feed row now mounts a VisibilityDetector (see PostViewTracker),
  // which schedules a 500ms timer whenever it paints. At the default interval
  // any test that pumps a PostItem ends with that timer still pending and
  // fails on it. Zero makes the detector report inline instead - and it's
  // what the telemetry tests below need in order to observe anything at all.
  VisibilityDetectorController.instance.updateInterval = Duration.zero;

  testWidgets('post authors keep verification and only pages show a flag',
      (tester) async {
    for (final (type, realmType, icon) in [
      ('realm', 'page', Icons.flag_outlined),
      ('realm', 'server', null),
      ('realm', 'channel', null),
      ('realm', 'group', null),
      ('realm', null, null),
      ('bot', null, Icons.smart_toy),
    ]) {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PostCard(
            post: _post(
              author: PostPreviewAuthor(
                entityId: 'author-$type',
                type: type,
                realmType: realmType,
                displayName: 'Trail Reporter',
                handle: 'trail-reporter',
                isVerified: true,
              ),
            ),
          ),
        ),
      ));
      final authorName = find.byWidgetPredicate((widget) {
        if (widget is! Text || widget.textSpan == null) return false;
        final name =
            widget.textSpan!.toPlainText(includeSemanticsLabels: false);
        return name.startsWith('Trail Reporter') &&
            name.contains(String.fromCharCode(Icons.verified.codePoint)) &&
            name.contains(String.fromCharCode(Icons.flag_outlined.codePoint)) ==
                (icon == Icons.flag_outlined) &&
            name.contains(String.fromCharCode(Icons.smart_toy.codePoint)) ==
                (icon == Icons.smart_toy);
      });
      expect(authorName, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  group('reaction verb', () {
    test('no reaction yet -> add', () {
      expect(
        reactionMethodFor(currentEmojiId: null, tappedEmojiId: 'e_like'),
        ReactionMethod.add,
      );
      expect(
        reactionMethodFor(currentEmojiId: '', tappedEmojiId: 'e_like'),
        ReactionMethod.add,
      );
    });

    test('tapping a different one -> swap', () {
      expect(
        reactionMethodFor(currentEmojiId: 'e_like', tappedEmojiId: 'e_love'),
        ReactionMethod.swap,
      );
    });

    test('tapping the same one -> remove', () {
      expect(
        reactionMethodFor(currentEmojiId: 'e_like', tappedEmojiId: 'e_like'),
        ReactionMethod.remove,
      );
    });
  });

  group('local reaction tallies', () {
    List<PostReactionCount> counts(Map<String, int> from) => from.entries
        .map((e) => PostReactionCount(emoji: e.key, count: e.value))
        .toList();

    Map<String, int> asMap(List<PostReactionCount> list) => {
          for (final reaction in list) reaction.emoji: reaction.count,
        };

    test('first reaction adds a tally', () {
      final result = applyReactionLocally(
        current: counts({'👍': 2}),
        previousEmojiId: null,
        nextEmojiId: '❤️',
      );
      expect(asMap(result), {'👍': 2, '❤️': 1});
    });

    test('swapping moves one across', () {
      final result = applyReactionLocally(
        current: counts({'👍': 3, '❤️': 1}),
        previousEmojiId: '👍',
        nextEmojiId: '❤️',
      );
      expect(asMap(result), {'👍': 2, '❤️': 2});
    });

    test('removing the last of an emoji drops it entirely', () {
      // Otherwise the row keeps rendering a glyph with a 0 beside it.
      final result = applyReactionLocally(
        current: counts({'👍': 3, '😂': 1}),
        previousEmojiId: '😂',
        nextEmojiId: null,
      );
      expect(asMap(result), {'👍': 3});
    });

    test('tallies come back biggest first', () {
      final result = applyReactionLocally(
        current: counts({'👍': 1, '❤️': 5}),
        previousEmojiId: null,
        nextEmojiId: '😂',
      );
      expect(result.first.emoji, '❤️');
    });

    test('an unknown previous id never drives a count negative', () {
      // A stale entity_reaction (an emoji retired server-side) must not
      // subtract from a tally that never had it.
      final result = applyReactionLocally(
        current: counts({'👍': 1}),
        previousEmojiId: '🤷',
        nextEmojiId: '👍',
      );
      expect(asMap(result), {'👍': 2});
    });
  });

  group('post model', () {
    test('a share exposes the post it points at', () {
      final shared = _post(
        references: [_ref('r1', 'shared_post')],
        isShared: true,
      );
      // The composer stores the original's id as the reference value.
      expect(shared.sharedPostId, 'https://x/r1');
      // ...and it is NOT media, so it must never reach the attachment grid.
      expect(displayableReferences(shared.references), isEmpty);
    });

    test('only image and video references are displayable', () {
      final post = _post(references: [
        _ref('a', 'image/jpeg'),
        _ref('b', 'video/mp4'),
        _ref('c', 'shared_post'),
        _ref('d', 'application/pdf'),
      ]);
      expect(displayableReferences(post.references).length, 2);
    });

    test('reactionTotal sums every emoji', () {
      final post = _post(reactions: const [
        PostReactionCount(emoji: '👍', count: 3),
        PostReactionCount(emoji: '❤️', count: 2),
      ]);
      expect(post.reactionTotal, 5);
    });

    test('copyWith can clear the viewer reaction', () {
      final post = _post(entityReaction: 'e_like');
      expect(post.copyWith(clearEntityReaction: true).entityReaction, isNull);
      // Without the explicit flag, null means "leave it alone" - otherwise
      // every copyWith that didn't mention it would wipe it.
      expect(post.copyWith(commentsCount: 4).entityReaction, 'e_like');
    });
  });

  test('a comment parses its thread and reaction state', () {
    final comment = PostComment.fromJson(<String, dynamic>{
      'comment_id': 'c1',
      'parent_comment': null,
      'text': 'Great shot',
      'created_at': '2026-07-28T09:12:00Z',
      'entity': {
        'id': 'e2',
        'type': 'user',
        'details': {
          'first_name': 'Bea',
          'last_name': 'Cruz',
          'username': 'bea'
        },
      },
      'preview': [
        {'emoji': '👍', 'count': 2}
      ],
      'entity_reaction': 'e_like',
      'reply_count': 3,
    });

    expect(comment.parentId, isNull);
    expect(comment.author.displayName, 'Bea Cruz');
    expect(comment.reactionTotal, 2);
    expect(comment.entityReaction, 'e_like');
    expect(comment.replyCount, 3);
  });

  group('tagged entities', () {
    test('parsed off the post payload', () {
      final post = PostPreview.fromJson(<String, dynamic>{
        'post_id': 'p1',
        'caption': '',
        'entity': {
          'id': 'e1',
          'type': 'user',
          'details': {'first_name': 'Paulo', 'username': 'paulo'},
        },
        'tagging': [
          {
            'post_tag_id': 't1',
            'entity': {
              'id': 'e2',
              'type': 'user',
              'details': {'first_name': 'Bea', 'username': 'bea'},
            }
          },
          // A tag whose entity didn't resolve has no name to render.
          {'post_tag_id': 't2', 'entity': null},
        ],
      });
      expect(post.tagged.length, 1);
      expect(post.tagged.single.displayName, 'Bea');
    });

    testWidgets('names up to three, then collapses the rest', (tester) async {
      Future<String> render(List<PostPreviewAuthor> tagged) async {
        late List<InlineSpan> spans;
        await tester.pumpWidget(MaterialApp(
          theme: buildCLTheme(Brightness.light),
          home: Builder(builder: (context) {
            spans = taggingSummarySpans(
              context,
              tagged,
              baseStyle: const TextStyle(),
              linkColor: const Color(0xFF000000),
            );
            return const SizedBox.shrink();
          }),
        ));
        return spans
            .whereType<TextSpan>()
            .map((span) => span.text ?? '')
            .join();
      }

      expect(await render(const []), '');
      expect(await render([_tag('Bea')]), ' is with Bea');
      expect(await render([_tag('Bea'), _tag('Dan')]), ' is with Bea and Dan');
      expect(await render([_tag('Bea'), _tag('Dan'), _tag('Kaye')]),
          ' is with Bea, Dan and Kaye');
      // Past three, the last separator stays "," because the collapse follows.
      expect(
        await render([_tag('Bea'), _tag('Dan'), _tag('Kaye'), _tag('Migs')]),
        ' is with Bea, Dan, Kaye and 1 other',
      );
      expect(
        await render([
          _tag('Bea'),
          _tag('Dan'),
          _tag('Kaye'),
          _tag('Migs'),
          _tag('Ella'),
        ]),
        ' is with Bea, Dan, Kaye and 2 others',
      );
    });
  });

  group('layout at 360px', () {
    // Empty by default so ReactionSummary never reaches for the network from
    // build(); a test that cares about glyphs seeds its own afterwards.
    setUp(() => ReactionPalette.seed(const []));

    Future<void> pump(WidgetTester tester, Widget child) async {
      tester.view.physicalSize = const Size(360, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildCLTheme(Brightness.light),
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ));
      await tester.pump();
    }

    testWidgets('a post with no media lays out', (tester) async {
      await pump(tester, PostCard(post: _post(comments: 4)));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a heavily tagged header wraps instead of overflowing',
        (tester) async {
      await pump(
        tester,
        PostCard(
          post: _post(tagged: [
            _tag('Bartholomew Maximilian'),
            _tag('Marisse Alonzo'),
            _tag('Manila Runners', realm: true),
            _tag('Kaye Sandoval'),
          ]),
        ),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('every attachment grid arrangement lays out', (tester) async {
      // 1 / 2 / 3 / 4+ are four different layouts; the last also draws the
      // "+N" overflow scrim.
      for (final count in [1, 2, 3, 5]) {
        await pump(
          tester,
          PostAttachments(
            references: [
              for (var i = 0; i < count; i++) _ref('r$i', 'image/jpeg'),
            ],
          ),
        );
        expect(tester.takeException(), isNull, reason: '$count attachment(s)');
      }
    });

    testWidgets('a tally renders the GLYPH for its emoji id, never the id',
        (tester) async {
      // preview[].emoji is a ForeignKey, so DRF serializes it as the emoji's
      // PK - a uuid. Rendering it directly is what put uuids where the emoji
      // should be; the glyph has to be resolved through the palette.
      const uuid = 'b3f1c2de-0000-4a11-9c33-5f6a7b8c9d01';
      ReactionPalette.seed(const [
        Emoji(
          emojiId: uuid,
          title: 'like',
          content: '👍',
          theme: '#7d7d7d',
          priority: 0,
        ),
      ]);
      await pump(
        tester,
        PostCard(
          post: _post(
            reactions: const [PostReactionCount(emoji: uuid, count: 4)],
          ),
        ),
      );
      // A second frame for the palette FutureBuilder.
      await tester.pump();

      expect(find.textContaining(uuid), findsNothing);
      expect(find.text('👍'), findsWidgets);
      expect(find.text('4'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a zero tally is not rendered', (tester) async {
      // The server keeps a row at zero once an emoji has been used on a post.
      ReactionPalette.seed(const []);
      await pump(
        tester,
        PostCard(
          post: _post(
              reactions: const [PostReactionCount(emoji: 'e1', count: 0)]),
        ),
      );
      await tester.pump();
      expect(find.text('0'), findsNothing);
    });

    testWidgets('a feed row opens the post from its comments, and only there',
        (tester) async {
      // The row's body is NOT a way in. Tapping a video in a row has to play
      // it, and tapping a link has to follow it - neither can navigate away
      // mid-gesture - so the comment affordances are the only route into the
      // post. Both of them count: the action bar's "Comment" and the "N
      // comments" line above it.
      var opened = 0;
      await pump(
        tester,
        PostItem(
          post: _post(comments: 2, tagged: [_tag('Bea')]),
          onOpen: () => opened++,
        ),
      );
      expect(tester.takeException(), isNull);

      await tester.tap(find.textContaining('Sunrise run'));
      await tester.pump();
      expect(opened, 0, reason: 'the caption is not a tap target');

      await tester.tap(find.text('Comment'));
      await tester.pump();
      expect(opened, 1);

      await tester.tap(find.text('2 comments'));
      await tester.pump();
      expect(opened, 2);
    });

    testWidgets('a feed row skeleton lays out', (tester) async {
      await pump(tester, const PostItemSkeleton());
      expect(tester.takeException(), isNull);
    });

    testWidgets('the header shows the audience as an icon', (tester) async {
      // Icon only - a word on every post would be noise, since most are public.
      // The icons come from the composer's own table (postPrivacyIcon), so the
      // one on a post always matches the chip that published it.
      for (final (status, icon) in [
        ('public', Icons.public),
        ('connections', Icons.group),
        ('private', Icons.lock_outline),
      ]) {
        await pump(tester, PostCard(post: _post(privacy: status)));
        expect(find.byIcon(icon), findsOneWidget, reason: status);
        expect(tester.takeException(), isNull, reason: status);
      }
    });

    testWidgets('the audience icon reads on its own, without dominating',
        (tester) async {
      // Deliberately a step LARGER than the archived marker beside it: that
      // one has a word next to it and can afford to be tiny, this one carries
      // its whole meaning alone. Still bounded by the line's text so it stays
      // a marker rather than a badge.
      await pump(
        tester,
        PostCard(post: _post(privacy: 'private', archived: true)),
      );
      final privacy = tester.getSize(find.byIcon(Icons.lock_outline));
      final archived = tester.getSize(find.byIcon(Icons.archive_outlined));

      expect(privacy.width, greaterThan(archived.width));
      expect(privacy.width, lessThanOrEqualTo(16));
    });

    testWidgets('an avatar/cover post says so in the header', (tester) async {
      // Web renders "changed profile picture" right after the name - these
      // posts ARE the account update, so without the label a new avatar looks
      // like someone posting a random photo of themselves.
      await pump(tester, PostCard(post: _post(contentType: 'profile')));
      expect(find.textContaining('changed profile picture'), findsOneWidget);

      await pump(tester, PostCard(post: _post(contentType: 'cover_photo')));
      expect(find.textContaining('changed cover photo'), findsOneWidget);

      // An ordinary post says nothing extra.
      await pump(tester, PostCard(post: _post()));
      expect(find.textContaining('changed'), findsNothing);
    });

    testWidgets('a reacted post shows its own glyph slot', (tester) async {
      await pump(tester, PostCard(post: _post(entityReaction: 'e_like')));
      // Palette hasn't loaded in a test, so glyphFor is null and the action
      // falls back to the icon + "Reacted" - which must still lay out.
      expect(find.text('Reacted'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  // Which ⋯ entries each viewer gets. The gate is the ACTING ENTITY id, not the
  // account id, which is what lets a page manage its own posts while you're
  // acting as that page - and what stops your personal account managing them
  // when you switch back. Every one of these would 403 server-side anyway; the
  // point is not to offer a button that can't work.
  group('post and comment options', () {
    setUp(() => ReactionPalette.seed(const []));

    /// Switch the store's acting entity, the way an entity switch does.
    void actAs(String entityId,
        {bool isPrivate = false, ActiveEntity? activeEntity}) {
      appStore.dispatch(DispatchModel(
        setUserAuthT,
        UserAuth(
          true,
          UserAccount('account-1', 'me', 'Me', '', 'Mine', null, true, true,
              null, null, null, null,
              personalEntityId: entityId,
              activeEntity: activeEntity,
              isPrivate: isPrivate),
        ),
      ));
    }

    // Back to signed-out, so a later test never inherits an acting entity.
    tearDown(() => actAs(''));

    Future<void> pump(WidgetTester tester, Widget child) async {
      tester.view.physicalSize = const Size(360, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: buildCLTheme(Brightness.light),
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ));
      await tester.pump();
    }

    Future<void> openMenu(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.more_horiz));
      await tester.pumpAndSettle();
    }

    testWidgets('the author gets save, archive and delete', (tester) async {
      actAs(_author.entityId);
      await pump(tester, PostCard(post: _post()));
      await openMenu(tester);

      expect(find.text('Save'), findsOneWidget);
      expect(find.text('Archive'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
    });

    testWidgets('a visitor gets save and report without author controls',
        (tester) async {
      actAs('somebody-else');
      await pump(tester, PostCard(post: _post()));
      await openMenu(tester);

      expect(find.text('Save'), findsOneWidget);
      expect(find.text('Report'), findsOneWidget);
      expect(find.text('Archive'), findsNothing);
      expect(find.text('Delete'), findsNothing);
    });

    testWidgets('the labels flip with the post state', (tester) async {
      actAs(_author.entityId);
      await pump(tester, PostCard(post: _post(saved: true)));
      await openMenu(tester);

      expect(find.text('Unsave'), findsOneWidget);
      expect(find.text('Save'), findsNothing);
    });

    testWidgets('an archived post offers no save at all', (tester) async {
      // Saving is a bookmark for something in a feed; an archived post is in
      // nobody's.
      actAs(_author.entityId);
      await pump(
          tester, PostCard(post: _post(archived: true), showEngagement: false));
      await openMenu(tester);

      expect(find.text('Save'), findsNothing);
      expect(find.text('Unsave'), findsNothing);
      expect(find.text('Unarchive'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
    });

    testWidgets("a visitor can report an archived post without changing it",
        (tester) async {
      actAs('somebody-else');
      await pump(tester, PostCard(post: _post(archived: true)));
      await openMenu(tester);

      expect(find.text('Report'), findsOneWidget);
      expect(find.text('Save'), findsNothing);
      expect(find.text('Unsave'), findsNothing);
      expect(find.text('Unarchive'), findsNothing);
      expect(find.text('Delete'), findsNothing);
    });

    testWidgets('a nested shared post carries no options', (tester) async {
      // Nested cards hide both controls. Archived cards hide engagement while
      // retaining their options, so these flags are intentionally separate.
      actAs(_author.entityId);
      await pump(tester,
          PostCard(post: _post(), showEngagement: false, showOptions: false));
      expect(find.byIcon(Icons.more_horiz), findsNothing);
    });

    testWidgets('comment options allow deleting your own and reporting others',
        (tester) async {
      var deleted = 0;
      final mine = PostComment(
        commentId: 'c1',
        text: 'Mine',
        author: _author,
        createdAt: DateTime.now(),
        reactions: const [],
        replyCount: 0,
      );

      actAs(_author.entityId);
      await pump(
        tester,
        CommentRow(
            comment: mine,
            busy: false,
            onReact: () {},
            onDelete: () => deleted++),
      );
      await openMenu(tester);
      expect(find.text('Delete'), findsOneWidget);
      expect(find.text('Report'), findsNothing);
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(deleted, 1);

      actAs('somebody-else');
      await pump(
        tester,
        CommentRow(
            comment: mine,
            busy: false,
            onReact: () {},
            onDelete: () => deleted++),
      );
      await openMenu(tester);
      expect(find.text('Report'), findsOneWidget);
      expect(find.text('Delete'), findsNothing);
      expect(deleted, 1);
    });

    // Writing on someone's profile is a post of YOUR OWN that tags them -
    // there is no "post to their wall" server-side. So the composer opened
    // from a visited profile starts with that profile selected, and the one
    // opened from your own (or anywhere else) starts empty. Removable and
    // fully selectable either way.
    group('composer tagging', () {
      Future<void> openComposer(
        WidgetTester tester, {
        SearchResultUser? autoTag,
      }) async {
        await pump(
          tester,
          ProfileComposerCard(
            placeholder: "Share your thoughts…",
            autoTag: autoTag,
            onPosted: () {},
          ),
        );
        await tester.tap(find.text("Share your thoughts…"));
        await tester.pumpAndSettle();
      }

      testWidgets('a visited profile arrives pre-tagged', (tester) async {
        actAs('me');
        await openComposer(tester, autoTag: _searchUser('Bea', 'e-bea'));

        expect(find.byKey(const ValueKey('post-tag-e-bea')), findsOneWidget);
        expect(
            tester
                .widget<InkWell>(
                    find.byKey(const ValueKey('post-composer-tab-destination')))
                .onTap,
            isNull);
      });

      testWidgets('your own profile starts with nobody tagged', (tester) async {
        actAs('me');
        await openComposer(tester);

        expect(find.byType(InputChip), findsNothing);
        await tester.tap(find.byKey(const ValueKey('post-composer-tab-tags')));
        await tester.pumpAndSettle();
        expect(find.text('Search people, pages, or bots'), findsOneWidget);
        expect(find.byType(InputChip), findsNothing);
      });

      // "Mine" is the entity you are POSTING AS, and nothing else. Managing a
      // page doesn't make its profile yours: while you're on your personal
      // account it's another entity, so it pre-tags like a stranger's would.
      // Anything else would be a lie about where the post lands - the server
      // resolves the author from the acting entity, not from who administers
      // what.
      group('a page is only yours while you are it', () {
        final page = SearchResultUser(
          id: 'r1',
          entityId: 'e-page',
          username: 'manila-runners',
          firstName: 'Manila Runners',
          middleName: '',
          lastName: '',
          hasConnection: false,
          connectionAccomplished: false,
          isActionByEntity: false,
          type: 'realm',
        );

        Future<void> pumpFor(WidgetTester tester) async {
          await pump(
            tester,
            ProfileComposerCard.forProfile(
              profile: page,
              ownPlaceholder: "Publish a post",
              onPosted: () {},
            ),
          );
        }

        testWidgets('an ADMIN on their personal account is a visitor',
            (tester) async {
          // The reported bug: administering the page let you post as it.
          actAs('me');
          await pumpFor(tester);

          expect(find.text("Write on Manila Runners's page…"), findsOneWidget);
          expect(find.text("Publish a post"), findsNothing);

          await tester.tap(find.text("Write on Manila Runners's page…"));
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('post-tag-e-page')), findsOneWidget);
        });

        testWidgets('media buttons follow the same rule, not is_admin',
            (tester) async {
          // The header takes a HANDLER, not a flag - passing null is the whole
          // permission check as far as it is concerned. So the gate is testable
          // here: acting as the page gets camera buttons, an admin on their
          // personal account does not.
          //
          // It matters more than it looks: the server writes profile/cover from
          // the ACTING entity's type, so an admin on their own account pressing
          // this would have changed THEIR avatar from the page's screen.
          for (final (acting, expected) in [('e-page', 1), ('me', 0)]) {
            actAs(acting,
                activeEntity: acting == 'e-page'
                    ? const ActiveEntity(id: 'e-page', type: 'realm')
                    : null);

            await pump(
              tester,
              ProfileHeader(
                id: 'r1',
                displayName: 'Manila Runners',
                username: 'manila-runners',
                onChangeAvatar: isActingEntity('e-page') ? () {} : null,
                onChangeCover: isActingEntity('e-page') ? () {} : null,
              ),
            );

            expect(find.byIcon(Icons.photo_camera_outlined),
                findsNWidgets(expected * 2),
                reason: 'acting as $acting');
          }
        });

        testWidgets('the camera buttons are actually TAPPABLE', (tester) async {
          // Rendering is not enough. The avatar used to hang outside its
          // Stack's bounds (bottom: -size/2), and Flutter does not hit-test
          // anything drawn past its parent - so both buttons were plainly
          // visible and completely dead. clipBehavior: Clip.none makes a child
          // VISIBLE, not interactive, and only tapping tells you which.
          var avatarTaps = 0;
          var coverTaps = 0;

          await pump(
            tester,
            ProfileHeader(
              id: 'r1',
              displayName: 'Manila Runners',
              username: 'manila-runners',
              onChangeAvatar: () => avatarTaps++,
              onChangeCover: () => coverTaps++,
            ),
          );

          final cameras = find.byIcon(Icons.photo_camera_outlined);
          expect(cameras, findsNWidgets(2));

          await tester.tap(cameras.first);
          await tester.pump();
          await tester.tap(cameras.last);
          await tester.pump();

          expect(coverTaps + avatarTaps, 2,
              reason: 'both buttons must receive their taps');
        });

        testWidgets('switched to the page, it is yours', (tester) async {
          actAs('e-page',
              activeEntity: const ActiveEntity(id: 'e-page', type: 'realm'));
          await pumpFor(tester);

          expect(find.text("Publish a post"), findsOneWidget);

          await tester.tap(find.text("Publish a post"));
          await tester.pumpAndSettle();
          expect(find.byType(InputChip), findsNothing);
          expect(
              tester
                  .widget<InkWell>(find
                      .byKey(const ValueKey('post-composer-tab-destination')))
                  .onTap,
              isNotNull);
        });
      });

      testWidgets('the Photo button sits on the left, Post on the right',
          (tester) async {
        actAs('me');
        await pump(
          tester,
          ProfileComposerCard(
            placeholder: "Share your thoughts…",
            onPosted: () {},
          ),
        );

        final card = tester.getRect(find.byType(ProfileComposerCard));
        final icon = tester.getRect(find.byIcon(Icons.image_outlined));
        final post = tester.getRect(find.text("Post"));

        // BOTH edges are measured, and both against the card's own edges
        // rather than its centre - each loose comparison passed a layout that
        // was still wrong. A centred Photo sat left of centre anyway (it shared
        // the row with a narrow Post), and a Post pushed inward by a Spacer's
        // leftover slack was still right of centre.
        expect(icon.left - card.left, lessThan(40));
        expect(card.right - post.right, lessThan(40));
        expect(icon.right, lessThan(post.left));
      });

      testWidgets('attachment thumbnails have individual remove buttons',
          (tester) async {
        await pump(
          tester,
          CLRailSection(
            title: "6 attachments",
            gap: 8,
            children: [
              for (var i = 0; i < 6; i++)
                PostMediaPreviewTile(
                  item: PendingMedia(
                    path: '/tmp/photo$i.jpg',
                    name: 'photo$i.jpg',
                    size: 2 * 1024 * 1024,
                  ),
                  onRemove: () {},
                ),
            ],
          ),
        );

        expect(tester.takeException(), isNull);
        expect(find.byType(PostMediaPreviewTile), findsNWidgets(6));
        // A thumbnail each, not a filename each.
        expect(find.text('photo0.jpg'), findsNothing);
        // Removable in place - no need to reopen the picker to drop one.
        expect(find.byIcon(Icons.close), findsNWidgets(6));
      });

      testWidgets('a video attachment shows a play badge and its size',
          (tester) async {
        // The tile now renders the clip's own first frame (VideoFirstFrame)
        // with this badge over it - two picked videos used to be two identical
        // grey squares. No frame is available here, since nothing fakes the
        // video platform in this file, so what's asserted is the part that
        // holds either way: it reads as a video, and the size is shown because
        // that's the number that can hit the upload cap.
        await pump(
          tester,
          CLRailSection(
            title: "1 attachment",
            children: [
              PostMediaPreviewTile(
                item: PendingMedia(
                  path: '/tmp/clip.mp4',
                  name: 'clip.mp4',
                  size: 8 * 1024 * 1024,
                ),
                onRemove: () {},
              ),
            ],
          ),
        );

        expect(find.byIcon(Icons.play_arrow), findsOneWidget);
        expect(find.text('Video'), findsOneWidget);
        expect(
            find.byWidgetPredicate((widget) =>
                widget is Semantics &&
                widget.properties.label == 'Video · 8.0 MB'),
            findsOneWidget);
      });

      // Changing an avatar or cover goes through the SAME composer, in a
      // narrower mode - one image, no tagging, full-width preview - and sends
      // content_type "profile"/"cover_photo", which is what makes Node write
      // the account field as well as filing the post.
      group('avatar and cover mode', () {
        testWidgets('hides tagging and names itself', (tester) async {
          actAs('me');
          await pump(
            tester,
            Builder(
              builder: (context) => TextButton(
                onPressed: () => showCreatePostSheet(context,
                    mode: ComposerMode.profilePhoto),
                child: const Text('open'),
              ),
            ),
          );
          await tester.tap(find.text('open'));
          await tester.pumpAndSettle();

          expect(find.text('Change profile picture'), findsOneWidget);
          // There is nobody to tag in a picture of yourself.
          expect(find.text('Tag people or pages'), findsNothing);
          expect(find.text('Save'), findsOneWidget);
        });

        test('each mode carries the content_type Node branches on', () {
          // The whole difference between "a photo post" and "my new avatar".
          expect(ComposerMode.post.contentType, isNull);
          expect(ComposerMode.profilePhoto.contentType, 'profile');
          expect(ComposerMode.coverPhoto.contentType, 'cover_photo');
        });
      });

      // The audience a post starts with, matching what the server would apply
      // anyway when `privacy.status` is absent - so the sheet shows what will
      // actually happen rather than claiming Public and being overridden.
      test('a private profile defaults to contacts only', () {
        actAs('me');
        expect(defaultPostPrivacy(), 'public');

        actAs('me', isPrivate: true);
        expect(defaultPostPrivacy(), 'connections');

        // Profile privacy is a person-level setting; a page has none, so
        // posting AS one is public regardless.
        actAs('me',
            isPrivate: true,
            activeEntity: const ActiveEntity(id: 'e-page', type: 'realm'));
        expect(defaultPostPrivacy(), 'public');
      });
    });

    testWidgets('a comment with no delete handler has no ⋯', (tester) async {
      // A read-only surface (a feed preview) passes no handler even for your
      // own comment.
      actAs(_author.entityId);
      await pump(
        tester,
        CommentRow(
          comment: PostComment(
            commentId: 'c1',
            text: 'Mine',
            author: _author,
            createdAt: DateTime.now(),
            reactions: const [],
            replyCount: 0,
          ),
          busy: false,
          onReact: () {},
        ),
      );
      expect(find.byIcon(Icons.more_horiz), findsNothing);
    });
  });

  // Duplicate rows arrive from the server for two unrelated and legitimate
  // reasons - the profile feed's tagging join fans out, and the ranked feed
  // reshuffles between page fetches - so the client is the only place this
  // can be settled.
  group('feed pagination', () {
    PostPreview at(String id) => PostPreview(
          postId: id,
          caption: '',
          datePosted: DateTime.now(),
          references: const [],
          reactions: const [],
          author: _author,
          likesCount: 0,
          commentsCount: 0,
          isShared: false,
          tagged: const [],
          isSaved: false,
          isArchived: false,
          privacyStatus: 'public',
          contentType: 'text',
        );

    test('a post already on screen is not appended twice', () {
      final posts = [at('p1'), at('p2')];
      final added = appendDistinctPosts(posts, [at('p2'), at('p3')]);

      expect(added, 1);
      expect(posts.map((post) => post.postId), ['p1', 'p2', 'p3']);
    });

    test('duplicates within one page collapse too', () {
      // The tagging join fans a single post out into one row per tag, all in
      // the same response.
      final posts = <PostPreview>[];
      final added = appendDistinctPosts(posts, [at('p1'), at('p1'), at('p1')]);

      expect(added, 1);
      expect(posts, hasLength(1));
    });

    test('the copy already rendered is the one kept', () {
      // Not interchangeable: the rendered row may be carrying an optimistic
      // reaction the server has not caught up with, and a later page of a
      // reshuffling feed is the staler copy anyway.
      final first = at('p1');
      final posts = [first];
      appendDistinctPosts(posts, [at('p1')]);

      expect(identical(posts.single, first), isTrue);
    });

    test('a row with no id is dropped rather than deduped against', () {
      // Two unrelated posts that both failed to parse an id would otherwise
      // collapse into one.
      final posts = <PostPreview>[];
      final added = appendDistinctPosts(posts, [at(''), at('')]);

      expect(added, 0);
      expect(posts, isEmpty);
    });
  });

  // The `viewcache` a feed request carries. Worth pinning because the failure
  // mode is invisible from the client: the server drains the viewer's
  // NewsfeedIndex bucket using exactly these post ids, so a payload that
  // silently stops arriving doesn't error - the feed just stops moving.
  group('view telemetry', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      ViewCache.instance.resetForTest();
    });

    tearDown(() {
      appStore.dispatch(DispatchModel(
        setUserAuthT,
        UserAuth(
            true,
            UserAccount('account-1', 'me', 'Me', '', 'Mine', null, true, true,
                null, null, null, null,
                personalEntityId: '')),
      ));
    });

    void actAs(String entityId) {
      appStore.dispatch(DispatchModel(
        setUserAuthT,
        UserAuth(
            true,
            UserAccount('account-1', 'me', 'Me', '', 'Mine', null, true, true,
                null, null, null, null,
                personalEntityId: entityId)),
      ));
    }

    testWidgets('a tall post is viewed when it fills its scroll viewport',
        (tester) async {
      actAs('viewer');
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: SizedBox(
                  height: 400,
                  child: ListView(
                      padding: const EdgeInsets.only(top: 350),
                      children: [
                        PostViewTracker(
                            post: _post(), child: const SizedBox(height: 1800)),
                      ])))));
      await tester.pumpAndSettle();
      expect(await ViewCache.instance.snapshot('viewer'), isEmpty);
      await tester.drag(find.byType(ListView), const Offset(0, -350));
      await tester.pumpAndSettle();
      final views = await ViewCache.instance.snapshot('viewer');
      expect(views, hasLength(1));
      expect(views.single['post_id'], 'p1');
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      await ViewCache.instance.snapshot('viewer');
      await tester.pump(const Duration(milliseconds: 350));
    });

    test('repeat views of one post accumulate into a single entry', () async {
      await ViewCache.instance.record('p1',
          viewerEntityId: 'viewer-1',
          postOwnerId: 'e1',
          duration: 0.5,
          createdAt: '2026-08-05T10:00:00.000Z');
      await ViewCache.instance.record('p1',
          viewerEntityId: 'viewer-1',
          postOwnerId: 'e1',
          duration: 2.25,
          createdAt: '2026-08-05T10:05:00.000Z');

      final snapshot = await ViewCache.instance.snapshot('viewer-1');
      expect(snapshot, hasLength(1));
      expect(snapshot.single['duration'], 2.75);
      // The FIRST sighting is the engagement's timestamp, not the last.
      expect(snapshot.single['created_at'], '2026-08-05T10:00:00.000Z');
    });

    test('a snapshot carries exactly what the server reads', () async {
      await ViewCache.instance.record('p1',
          viewerEntityId: 'viewer-1',
          postOwnerId: 'e1',
          duration: 1,
          createdAt: '2026-08-05T10:00:00.000Z');

      final snapshot = await ViewCache.instance.snapshot('viewer-1');
      // save_viewcache_engagements indexes post_id/post_owner_id and .gets
      // duration/created_at. The viewer id stays local - the server takes it
      // from the token.
      expect(
        snapshot.single.keys.toSet(),
        {'post_id', 'duration', 'post_owner_id', 'created_at'},
      );
    });

    test('another entity never picks up your pending views', () async {
      await ViewCache.instance.record('p1',
          viewerEntityId: 'viewer-1',
          postOwnerId: 'e1',
          duration: 1,
          createdAt: '2026-08-05T10:00:00.000Z');

      expect(await ViewCache.instance.snapshot('viewer-2'), isEmpty);
      // And nobody at all while signed out.
      expect(await ViewCache.instance.snapshot(''), isEmpty);
    });

    test('a cleared cache stays cleared', () async {
      await ViewCache.instance.record('p1',
          viewerEntityId: 'viewer-1',
          postOwnerId: 'e1',
          duration: 1,
          createdAt: '2026-08-05T10:00:00.000Z');
      await ViewCache.instance.clear();

      // Re-read from storage rather than trusting the in-memory map: the
      // point of clearing is that a relaunch doesn't resurrect the entries
      // and double-count them.
      ViewCache.instance.resetForTest();
      expect(await ViewCache.instance.snapshot('viewer-1'), isEmpty);
    });

    test('your own profile is not somewhere to flush views', () {
      // The profile endpoint only calls save_viewcache_engagements when
      // `user.username != username`. On your own profile it returns 200 and
      // silently discards whatever you sent - so a client that cleared on
      // success would lose every view banked while browsing the feed.
      actAs('e1');
      expect(isOwnProfileHandle('me'), isTrue);
      expect(isOwnProfileHandle('someone-else'), isFalse);
      // A realm slug is never the account username, so acting as a page and
      // opening its profile still flushes - matching the server, which
      // compares request.user and doesn't follow an entity switch.
      expect(isOwnProfileHandle('some-realm'), isFalse);
    });

    test('with no username, no handle counts as yours', () {
      // Guards the empty-string case: '' == '' would otherwise make an
      // unresolved handle look like your own profile and start silently
      // dropping the flush.
      appStore.dispatch(DispatchModel(
        setUserAuthT,
        UserAuth(
            false,
            UserAccount(
                '', '', '', '', '', null, true, true, null, null, null, null,
                personalEntityId: '')),
      ));
      expect(isOwnProfileHandle(''), isFalse);
    });

    testWidgets('a feed row is tracked', (tester) async {
      actAs('viewer-1');
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PostViewTracker(post: _post(), child: const SizedBox.expand()),
        ),
      ));
      expect(find.byType(VisibilityDetector), findsOneWidget);
      // Coming into view records straight away. Await the read first - the
      // record lands behind the same hydrate.
      expect(await ViewCache.instance.snapshot('viewer-1'), hasLength(1));

      // Then unmount HERE rather than letting the test end on a live row.
      // Disposal banks the open session, and that record schedules the
      // debounced persist; if it happens during the framework's own teardown
      // the timer is still pending when the test asserts it isn't. Any
      // future test that mounts a feed row for a signed-in viewer needs
      // this same drain.
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      await ViewCache.instance.snapshot('viewer-1');
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('your own post is not tracked on a profile', (tester) async {
      // _author is e1, so this is the acting entity looking at itself. On a
      // profile the only thing a self-view could produce is the engagement
      // log the server refuses to write, so there is nothing to send.
      actAs('e1');
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PostViewTracker(post: _post(), child: const SizedBox.expand()),
        ),
      ));
      expect(find.byType(VisibilityDetector), findsNothing);
      expect(await ViewCache.instance.snapshot('e1'), isEmpty);
    });

    testWidgets('your own post IS tracked in the newsfeed', (tester) async {
      // The opposite call, for the opposite reason: the newsfeed reads from
      // a NewsfeedIndex bucket that only a view deletes from, and your own
      // posts are fanned into it too. Skip them and your own post never
      // leaves the top of your feed. The server still declines to log the
      // self-view - that rule lives there, not here.
      actAs('e1');
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PostViewTracker(
            post: _post(),
            trackOwnPosts: true,
            child: const SizedBox.expand(),
          ),
        ),
      ));
      expect(find.byType(VisibilityDetector), findsOneWidget);

      final snapshot = await ViewCache.instance.snapshot('e1');
      expect(snapshot, hasLength(1));
      expect(snapshot.single['post_id'], 'p1');
      // Sent with the author id the server compares against, so it can make
      // the self-view call for itself.
      expect(snapshot.single['post_owner_id'], 'e1');

      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      await ViewCache.instance.snapshot('e1');
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('time with the app in the background is not reading time',
        (tester) async {
      actAs('viewer-1');
      await tester.runAsync(() async {
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body:
                PostViewTracker(post: _post(), child: const SizedBox.expand()),
          ),
        ));
        await tester.pump();

        // A moment of actual reading, which SHOULD count.
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // Backgrounded. The row is still mounted and still "visible" as far
        // as the detector is concerned, so nothing else closes the session.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await ViewCache.instance.snapshot('viewer-1');

        // A long spell on the lock screen, which should NOT.
        await Future<void>.delayed(const Duration(milliseconds: 400));

        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        await tester.pumpWidget(const MaterialApp(home: Scaffold()));
        final snapshot = await ViewCache.instance.snapshot('viewer-1');
        await tester.pump(const Duration(milliseconds: 300));

        // Entry credit plus the two short reads, and nothing like the 400ms
        // spent away - which is what would land here if the session stayed
        // open across the pause.
        expect(snapshot, hasLength(1));
        expect(snapshot.single['duration'] as double,
            greaterThanOrEqualTo(PostViewTracker.enterCredit));
        expect(snapshot.single['duration'] as double, lessThan(0.7));
      });
    });

    testWidgets('a row torn down while still visible keeps its dwell time',
        (tester) async {
      actAs('viewer-1');
      // Real time, because the tracker measures with the wall clock - a
      // pumped Duration would leave the elapsed time at zero.
      await tester.runAsync(() async {
        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body:
                PostViewTracker(post: _post(), child: const SizedBox.expand()),
          ),
        ));
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 120));

        // Switching tabs, pushing a screen, refreshing: the row goes away
        // while it is still the thing being looked at. Whichever path banks
        // it - the detector's final callback or dispose - the dwell must not
        // vanish, because it's the longest dwells that disappear this way.
        await tester.pumpWidget(const MaterialApp(home: Scaffold()));
        await Future<void>.delayed(const Duration(milliseconds: 20));

        final snapshot = await ViewCache.instance.snapshot('viewer-1');
        expect(snapshot, hasLength(1));
        expect(snapshot.single['post_id'], 'p1');
        expect(snapshot.single['post_owner_id'], 'e1');
        // Entry credit alone would be exactly enterCredit; anything above it
        // is dwell time that only the dispose path could have banked.
        expect(
          snapshot.single['duration'] as double,
          greaterThan(PostViewTracker.enterCredit),
        );
      });
    });
  });
}

// A malformed row must cost only that row.
//
// PagedResult.fromDrf documented this and did the opposite: parse threw
// through it into the calling request's catch, which returned an empty page,
// so a single bad post blanked a whole feed on every load. Web never shows
// this because a missing field is `undefined` in JS and rendering continues.
void _pagedResultTolerance() {
  group('paged result', () {
    test('one unparseable row does not blank the page', () {
      final page = PagedResult<String>.fromDrf({
        'count': 3,
        'next': null,
        'results': [
          {'name': 'first'},
          {'name': null}, // parse throws on this one
          {'name': 'third'},
        ],
      }, (json) => (json['name'] as String).toUpperCase());

      expect(page.results, ['FIRST', 'THIRD']);
      // count comes from the server and is NOT recomputed - it counts matching
      // rows, not successfully parsed ones.
      expect(page.count, 3);
    });

    test('every row failing is the only way to get an empty page', () {
      final page = PagedResult<String>.fromDrf({
        'count': 2,
        'next': 'http://x/?page=2',
        'results': [
          {'name': null},
          {'name': null},
        ],
      }, (json) => (json['name'] as String).toUpperCase());

      expect(page.results, isEmpty);
      // hasNext still reflects the server, so paging past a bad page works.
      expect(page.hasNext, isTrue);
    });
  });
}
