import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/core/requests/api_client.dart';
import 'package:chatterloop_app/core/reusables/widgets/event_announcement_card.dart';
import 'package:chatterloop_app/core/reusables/widgets/message_reactions_dialog.dart';
import 'package:chatterloop_app/core/reusables/widgets/message_content_widget.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_card.dart';
import 'package:chatterloop_app/models/messages_models/message_content_model.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_redux/flutter_redux.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

const event = {
  'id': 'ride',
  'title': 'Sunday coffee ride',
  'status': 'upcoming',
  'starts_at': '2026-12-13T08:00:00Z',
  'ends_at': '2026-12-13T11:00:00Z',
};
const caption = 'Found a quiet coffee spot near the river.';
const eventCaption = 'Bring your helmet. We’ll meet by the entrance.';

void main() {
  late List<Interceptor> previous;
  final requests = <String>[];
  setUp(() {
    requests.clear();
    final dio = ApiClient.userService.dio;
    previous = List.of(dio.interceptors);
    dio.interceptors
      ..clear()
      ..add(InterceptorsWrapper(onRequest: (options, handler) {
        final path = options.uri.path;
        expect(path, contains('/api/newsfeed/preview/'));
        final id = options.uri.pathSegments.where((s) => s.isNotEmpty).last;
        requests.add(id);
        handler.resolve(Response(
          requestOptions: options,
          data: {
            'post_id': id,
            'content_type': id == 'event-post' ? 'event' : 'text',
            'caption': id == 'event-post' ? eventCaption : caption,
            if (id == 'event-post') 'event': event,
            'date_posted': '2026-12-12T08:00:00Z',
            'entity': {
              'id': 'jamie',
              'type': 'user',
              'details': {
                'first_name': 'Jamie',
                'last_name': 'Cruz',
                'username': 'jamie'
              },
            },
          },
        ));
      }));
  });
  tearDown(() {
    ApiClient.userService.dio.interceptors
      ..clear(keepImplyContentTypeInterceptor: false)
      ..addAll(previous);
  });

  for (final conversationType in ['single', 'channel']) {
    testWidgets('Shared posts in $conversationType use the full post card',
        (tester) async {
      final router = GoRouter(routes: [
        GoRoute(
          path: '/',
          builder: (_, __) => Scaffold(
            body: ListView(children: [
              for (final id in ['event-post', 'regular-post'])
                MessageContentWidget(
                  key: ValueKey(id),
                  currentUserID: 'maya',
                  resolveSenderName: (_) => 'Jamie Cruz',
                  onPressed: (_, __) {},
                  conversationID: 'thread',
                  isSingleConversation: conversationType == 'single',
                  messageContent: MessageContent.fromJson({
                    'messageID': '$id-message',
                    'messageType': 'post',
                    'conversationID': 'thread',
                    'conversationType': conversationType,
                    'sender': id == 'event-post' ? 'jamie' : 'maya',
                    'content': id,
                    'messageDate': {'date': '2026-12-12', 'time': '08:24'},
                    if (id == 'event-post') 'postType': 'event',
                    if (id == 'event-post')
                      'postcard': {
                        'id': id,
                        'type': 'post',
                        'status': 'active',
                        'content': {'postType': 'event', 'event': event},
                      },
                  }),
                ),
            ]),
          ),
        ),
        GoRoute(
          path: '/post/:id',
          builder: (_, state) =>
              Scaffold(body: Text("Opened ${state.pathParameters['id']}")),
        ),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(StoreProvider(
        store: appStore,
        child: MaterialApp.router(
          routerConfig: router,
          theme: buildCLTheme(Brightness.light),
        ),
      ));
      await tester.pumpAndSettle();

      expect(requests, unorderedEquals(['event-post', 'regular-post']));
      expect(find.text('Sunday coffee ride'), findsOneWidget);
      expect(tester.getTopLeft(find.text(eventCaption, findRichText: true)).dy,
          lessThan(tester.getTopLeft(find.text('Sunday coffee ride')).dy));
      expect(find.text(caption, findRichText: true), findsOneWidget);
      final cards = tester.widgetList<PostCard>(find.byType(PostCard));
      expect(cards, hasLength(2));
      expect(cards.every((card) => !card.showEngagement && !card.showOptions),
          isTrue);
      final openPost = find.text('Open post');
      expect(openPost, findsNWidgets(2));
      await tester.tap(openPost.first);
      await tester.pumpAndSettle();
      expect(find.text('Opened event-post'), findsOneWidget);
    });
  }

  testWidgets('the event share note follows its card in a chat bubble',
      (tester) async {
    const note = 'Want to ride with us on Sunday?';
    await tester.pumpWidget(StoreProvider(
      store: appStore,
      child: MaterialApp(
        theme: buildCLTheme(Brightness.light),
        home: Scaffold(
          body: MessageContentWidget(
            messageContent: MessageContent.fromJson({
              'messageType': 'event',
              'messageID': 'event-message',
              'conversationID': 'thread',
              'sender': 'maya',
              'messageDate': '2026-12-12T08:24:00Z',
              'content': {
                'event_id': 'ride',
                'event': event,
                'shared_event': true,
                'text': note,
              },
            }),
            currentUserID: 'maya',
            conversationID: 'thread',
            isSingleConversation: true,
            onPressed: (_, __) {},
            resolveSenderName: (_) => 'Maya',
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    final noteText = find.text(note, findRichText: true);
    final title = find.text('Sunday coffee ride');
    expect(tester.getTopLeft(noteText).dy,
        greaterThan(tester.getBottomLeft(title).dy));
    final bubble = find.ancestor(
        of: noteText,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).color ==
                  CLAccent.of(tester.element(noteText)),
        ));
    expect(bubble, findsWidgets);
    expect(requests, isEmpty);
  });

  for (final own in [false, true]) {
    testWidgets(
        'event quotes and actions align in a narrow group chat (own: $own)',
        (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final sender = own ? 'maya' : 'jamie';
      Map<String, Object?> message(String id, String type, Object content) => {
            'messageID': id,
            'messageType': type,
            'conversationID': 'thread',
            'conversationType': 'group',
            'sender': sender,
            'messageDate': '2026-12-12T08:24:00Z',
            'content': content,
          };
      final parent = message('event-message', 'event', {
        'event_id': 'ride',
        'event': event,
        'shared_event': true,
      });
      final reply = {
        ...message('reply-message', 'text', 'I can join'),
        'isReply': true,
        'replyingTo': 'event-message',
        'replyedmessage': [parent],
      };
      final replies = <String>[];
      await tester.pumpWidget(StoreProvider(
        store: appStore,
        child: MaterialApp(
          theme: buildCLTheme(Brightness.light),
          home: Scaffold(
            body: ListView(
              children: [
                for (final item in [parent, reply])
                  MessageContentWidget(
                    messageContent: MessageContent.fromJson(item),
                    currentUserID: 'maya',
                    conversationID: 'thread',
                    isSingleConversation: false,
                    onPressed: (_, id) => replies.add(id),
                    resolveSenderName: (id) => id == 'maya' ? 'Maya' : 'Jamie',
                  ),
              ],
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final eventBubble = find.byType(EventMessageAnnouncement);
      final quote = find.byType(EventMessageQuote);
      final quoteBox =
          find.descendant(of: quote, matching: find.byType(Container));
      final replyText = find.text('I can join', findRichText: true);
      expect(quote, findsOneWidget);
      expect(
          find.descendant(of: quote, matching: find.text('Sunday coffee ride')),
          findsOneWidget);
      expect(tester.getBottomLeft(quoteBox).dy,
          lessThan(tester.getTopLeft(replyText).dy));
      final quoteRect = tester.getRect(quoteBox);
      final replyRect = tester.getRect(replyText);
      final eventRect = tester.getRect(eventBubble);
      expect(own ? quoteRect.right : quoteRect.left,
          closeTo(own ? eventRect.right : eventRect.left, 1));
      expect(
          own
              ? quoteRect.right - replyRect.right
              : replyRect.left - quoteRect.left,
          closeTo(7, 1));
      final eventReply = find.byTooltip('Reply to message');
      expect(eventReply, findsOneWidget);
      expect(
          own
              ? tester.getCenter(eventReply).dx < eventRect.left
              : tester.getCenter(eventReply).dx > eventRect.right,
          isTrue);
      expect(find.byTooltip('Delete message'),
          own ? findsOneWidget : findsNothing);
      await tester.tap(eventReply);
      expect(replies, ['event-message']);

      await tester.longPress(eventBubble);
      await tester.pumpAndSettle();
      final menu = find.byType(CLMessageReactionsDialog);
      expect(find.descendant(of: menu, matching: find.text('React')),
          findsOneWidget);
      expect(find.descendant(of: menu, matching: find.text('Delete')),
          own ? findsOneWidget : findsNothing);
      expect(find.descendant(of: menu, matching: find.text('Report')),
          own ? findsNothing : findsOneWidget);
      await tester.tap(find.descendant(of: menu, matching: find.text('Reply')));
      await tester.pump(const Duration(milliseconds: 520));
      await tester.pumpAndSettle();
      expect(replies, ['event-message', 'event-message']);
      expect(requests, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  test('event quotes distinguish private, deleted and older messages', () {
    MessageContent withContent(Map<String, Object?> content,
            {bool deleted = false}) =>
        MessageContent.fromJson({
          'messageType': 'event',
          'content': content,
          'isDeleted': deleted,
        });
    expect(withContent({'event_id': 'ride', 'event': null}).eventReplySummary,
        'Event unavailable');
    expect(
        withContent({'event_id': 'ride', 'event': event}, deleted: true)
            .eventReplySummary,
        'Message deleted');
    expect(
        withContent({'event_id': 'ride'}).eventReplySummary, 'Shared an event');
  });
}
