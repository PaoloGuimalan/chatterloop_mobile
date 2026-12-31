import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/notifications/notification_renderer.dart';
import 'package:chatterloop_app/core/redux/state.dart';
import 'package:chatterloop_app/core/utils/chat_commands.dart';
import 'package:chatterloop_app/core/utils/system_entity.dart';
import 'package:chatterloop_app/core/utils/chat_mentions.dart';
import 'package:chatterloop_app/core/utils/message_format.dart';
import 'package:chatterloop_app/core/utils/message_runs.dart';
import 'package:chatterloop_app/core/reusables/widgets/seen_faces.dart';
import 'package:chatterloop_app/core/reusables/widgets/thread_motion.dart';
import 'package:chatterloop_app/core/utils/unread_divider.dart';
import 'package:chatterloop_app/models/user_models/user_contacts_model.dart';
import 'package:chatterloop_app/core/reusables/widgets/conversation_options.dart';
import 'package:chatterloop_app/core/reusables/widgets/report_sheet.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/core/redux/types.dart';
import 'package:chatterloop_app/core/requests/conversations_api.dart';
import 'package:chatterloop_app/core/requests/jwt_codec.dart';
import 'package:chatterloop_app/core/requests/profile_api.dart';
import 'package:chatterloop_app/core/requests/sse_connection.dart';
import 'package:chatterloop_app/core/reusables/loaders/spinning_loader.dart';
import 'package:chatterloop_app/core/reusables/loaders/typing_loader.dart';
import 'package:chatterloop_app/core/reusables/widgets/message_content_widget.dart';
import 'package:chatterloop_app/core/reusables/widgets/event_announcement_card.dart'
    show EventMessageQuote;
import 'package:chatterloop_app/core/reusables/widgets/pending_content_widget.dart';
import 'package:chatterloop_app/core/reusables/widgets/post_video_widget.dart';
import 'package:chatterloop_app/core/utils/media_downloader.dart';
import 'package:chatterloop_app/core/utils/content_validator.dart';
import 'package:chatterloop_app/core/utils/date_words.dart';
import 'package:chatterloop_app/core/utils/sse_events.dart';
import 'package:chatterloop_app/core/utils/upload_limits.dart';
import 'package:chatterloop_app/core/calls/call_controller.dart';
import 'package:chatterloop_app/core/calls/voice_room_presence.dart';
import 'package:chatterloop_app/core/requests/call_api.dart';
import 'package:chatterloop_app/models/call_models/call_session_model.dart';
import 'package:chatterloop_app/models/call_models/call_signed_payloads_model.dart';
import 'package:chatterloop_app/models/call_models/incoming_call_alert_model.dart';
import 'package:chatterloop_app/models/http_models/request_models.dart';
import 'package:chatterloop_app/models/http_models/response_models.dart';
import 'package:chatterloop_app/models/messages_models/conversation_info_model.dart';
import 'package:chatterloop_app/views/messages/conversation_info_view.dart';
import 'package:chatterloop_app/views/realm/realm_manage_view.dart';
import 'package:chatterloop_app/models/messages_models/message_content_model.dart';
import 'package:chatterloop_app/models/messages_models/reply_target_model.dart';
import 'package:chatterloop_app/models/redux_models/dispatch_model.dart';
import 'package:chatterloop_app/models/user_models/user_auth_model.dart';
import 'package:chatterloop_app/models/util_models/conversation_utils_model.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:chatterloop_app/core/reusables/widgets/reply_target_card.dart';
import 'package:chatterloop_app/core/ui/cl_alerts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_client_sse/flutter_client_sse.dart';
import 'package:flutter_redux/flutter_redux.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:visibility_detector/visibility_detector.dart';

/// View-model for the conversation screen's top-level StoreConnector - the
/// exact three slices its builder + helpers actually read. Narrowing to these
/// (with distinct) keeps the whole thread off the rebuild path for unrelated
/// dispatches - the bulk of SSE traffic while a chat is open. Each field
/// reference only changes when copyWith replaces that slice, so record
/// equality answers "did one of these three actually change".
///
/// Two high-frequency slices are deliberately NOT here, each owned by its own
/// tiny self-subscribing connector so a change rebuilds only that spot, never
/// the whole conversation (header + entire message list + input):
///  - isTypingList: the other party typing is the most frequent change in a
///    live chat; the typing bubble (_ConversationTypingIndicator) owns it.
///  - presence: any contact going online/offline replaces the whole presence
///    map; the header's online dot and "Active..." subtitle each own it.
///
/// The live message thread itself is local state (setState), not Redux, so
/// it's unaffected by this narrowing.
typedef _ConvoVm = ({
  UserAuth userAuth,
  bool isUsingReplyAssist,
  List<ReplyAssistContext> replyAssistContext,
});

/// The newest-row typing indicator, subscribed to the store directly instead
/// of reading a value captured inside the message list's itemBuilder. The
/// inline value only refreshed when item 0 happened to rebuild; during a
/// keyboard-open relayout that rebuild could be skipped, leaving the other
/// party's typing state stale until the conversation was re-entered. Its own
/// distinct StoreConnector rebuilds the moment isTypingList changes for this
/// conversation, independent of the surrounding list.
class _ConversationTypingIndicator extends StatelessWidget {
  final String conversationId;
  final CLPalette p;

  /// Turns this conversation's typers into faces - set for a group or a
  /// channel, null for a DM, which keeps the bare bubble.
  final List<TypingFace> Function(List<IsTypingMetaData> typers)? facesFor;

  const _ConversationTypingIndicator(
      {required this.conversationId, required this.p, this.facesFor});

  @override
  Widget build(BuildContext context) {
    return StoreConnector<AppState, _TypersVm>(
      distinct: true,
      converter: (store) => _TypersVm(store.state.isTypingList
          .where((typing) => typing.conversationID == conversationId)
          .toList()),
      // left: aligns the loader's bubble with the received message bubbles
      // above it (which sit at the message list's horizontal inset). bottom:
      // only applied while actually typing, so there's no permanent gap above
      // the input bar when no one is typing.
      builder: (context, vm) {
        final isTyping = vm.typers.isNotEmpty;
        return Padding(
          padding: EdgeInsets.only(left: 10, bottom: isTyping ? 8 : 0),
          child: TypingIndicator(
            isTyping: isTyping,
            p: p,
            faces:
                isTyping && facesFor != null ? facesFor!(vm.typers) : const [],
          ),
        );
      },
    );
  }
}

/// This conversation's typers, compared by what they would draw - the store
/// hands back a fresh list on every dispatch, and identity equality would
/// rebuild the indicator for each one.
class _TypersVm {
  final List<IsTypingMetaData> typers;
  _TypersVm(this.typers);

  String get _signature => typers
      .map((t) =>
          "${t.key}/${t.displayName ?? ""}/${t.profile ?? ""}/${t.entityType ?? ""}")
      .join(",");

  @override
  bool operator ==(Object other) =>
      other is _TypersVm && other._signature == _signature;

  @override
  int get hashCode => _signature.hashCode;
}

class ConversationView extends StatefulWidget {
  final String conversationId;

  const ConversationView(
      {super.key,
      required this.conversationId,
      this.initialSetup,
      this.setupRequest});
  final Map<String, dynamic>? initialSetup;
  final Future<Map<String, dynamic>?>? setupRequest;

  @override
  ConversationStateView createState() => ConversationStateView();
}

class ConversationStateView extends State<ConversationView> {
  StreamSubscription<SSEModel>? _eventBusSubscription;
  final ScrollController _scrollController = ScrollController();

  /// Whether the reader has scrolled far enough back that getting to the
  /// newest message by hand is a chore.
  bool _showJumpToBottom = false;
  final TextEditingController _controller = TextEditingController();

  /// The composer field's focus. While it has it, the attach/photo/mic
  /// buttons fold away so the text gets their width - see _composerCollapsed.
  final FocusNode _composerFocus = FocusNode();
  bool _composerFocused = false;
  final AudioRecorder _voiceRecorder = AudioRecorder();
  bool _isRecordingVoice = false;

  /// Attachments picked but not yet sent - matches webapp's composer
  /// staging (imgList/nonImgList in ConversationV2.tsx): picking no longer
  /// sends immediately, it queues here for review, and the actual send
  /// button flushes whatever's staged (plus any typed text) together in
  /// one go. Voice messages are the one exception - webapp sends those
  /// immediately on stop with no staging/preview step, so that flow is
  /// untouched here too.
  List<({String path, String messageType})> _stagedFiles = [];

  bool isInitialized = false;
  bool isSeenMessageInitialized = false;
  bool isAutoScroll = true;

  /// Accumulated by _queueMessageSeen as messages become visible on
  /// screen, flushed via _flushSeenMessages after a 500ms debounce -
  /// matches webapp's ConversationV2.tsx unreadmessages state.
  List<String> _unreadMessageIds = [];
  Timer? _seenDebounceTimer;
  bool isSettingUp = true;
  String? conversationLoadError;
  Map<String, dynamic>? conversationSetup;
  List<MessageContent> conversationContentList = [];
  List<PendingMessages> pendingMessagesList = [];
  late List<dynamic> combinedPendingAndMessagesList;
  ConversationInfoModel? conversationInfo;
  IsReplying isReplying = IsReplying(false, "");
  String messageValue = "";
  int range = 20;
  bool isTyping = false;
  bool isRefreshed = false;
  bool isTypingTimedOut = false;
  int totalMessages = 0;

  // Resolved once at mount, not recomputed per build - feeds the
  // initial-load kickoff below, which must only ever run once per screen
  // instance (see _startLoading's doc comment).
  late final String _myAccountId;

  @override
  void initState() {
    super.initState();
    _composerFocus.addListener(_onComposerFocusChange);
    // appStore (a plain global, not StoreProvider.of(context)) - the
    // latter calls dependOnInheritedWidgetOfExactType, which asserts if
    // used before initState() completes.
    _myAccountId = appStore.state.userAuth.user.entityId;
    // Reading the thread makes its tray entry stale: drop the notification and
    // the stored push history so a later message starts a fresh thread instead
    // of redrawing messages that have already been seen. Covers opening the
    // conversation normally - the notification-tap path clears it too.
    NotificationRenderer.dismissConversation(widget.conversationId);
    combinedPendingAndMessagesList = [
      ...conversationContentList,
      ...pendingMessagesList
    ];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollController.addListener(_onScroll);
    });
    realmRemovals.addListener(_onRealmRemoval);
    _loadCommandMenu();
    _startLoading();
  }

  /// Kicks off the initial message/participant fetch and the SSE
  /// subscription exactly once, on mount. This used to live inline in
  /// build() guarded by `if (conversationContentList.isEmpty &&
  /// !isInitialized)` - but StoreConnector rebuilds this widget on every
  /// unrelated Redux change (typing, other conversations, notifications),
  /// and a build()-time guard re-enters on every one of those rebuilds
  /// until the async response lands, which under any rebuild pressure
  /// (or a slow/failed response) produced a visible request loop and, for
  /// the SSE listener specifically, re-subscribed a new listener on every
  /// re-entry without cancelling the previous one.
  ///
  /// Everything below is gated on getConversationSetupRequest resolving
  /// first - matching webapp's ConversationV2.tsx, which explicitly does
  /// the same (see InitConversationInfoRequest's doc comment there) because
  /// initConversation/getConversationInfo have no fallback for a brand-new
  /// single conversation with no Mongo doc yet (e.g. opened via a
  /// contact's Message button before any message was ever sent) - without
  /// this step first, that exact case left the screen spinning forever.
  Future<void> _startLoading() async {
    final setup = widget.initialSetup ??
        await (widget.setupRequest ??
            ConversationsApi()
                .getConversationSetupRequest(widget.conversationId));
    if (!mounted) return;
    if (setup == null) {
      setState(() {
        isSettingUp = false;
        conversationLoadError = _accessErrorTitle;
      });
      return;
    }
    setState(() {
      conversationSetup = setup;
      isSettingUp = false;
    });

    final loadedMessages =
        await initConversationProcess(widget.conversationId, range);
    if (!mounted) return;
    if (!loadedMessages) {
      setState(() {
        conversationLoadError = _accessErrorTitle;
      });
      return;
    }
    getConversationInfoProcess(widget.conversationId, _conversationType);
    _eventBusSubscription = eventBus.on<SSEModel>().listen((SSEModel event) {
      if (event.event == "messages_list") {
        if (mounted) {
          // Deletion reuses this same broadcast channel (matches webapp's
          // sse.ts reload vs reload_deleted_message split) - the payload's
          // message.deletedMessageID marks a soft-delete instead of "go
          // refetch a page". Handled as an in-place mutation (flip
          // isDeleted on the matching MessageContent, no list reshuffle)
          // rather than falling into the full-page refetch below, which
          // would be wasted work for a single-field change and would also
          // fight the reply-in-place logic elsewhere in this file.
          final deletedMessageID = _deletedMessageIdFromSseEvent(event);
          if (deletedMessageID != null) {
            final target = conversationContentList
                .where((message) => message.messageID == deletedMessageID)
                .toList();
            if (target.isNotEmpty) {
              setState(() => target[0].isDeleted = true);
            }
            return;
          }

          int newRange = range + 1;
          // Marking messages seen is no longer driven from here - it used
          // to fire against _unseenMessageIDs computed from
          // conversationContentList BEFORE the refetch below had actually
          // run, which meant the payload never included the very message
          // that just arrived (the reason it triggered this branch in the
          // first place). Now it's driven entirely by which messages are
          // actually visible on screen (see _seenTrackedMessage/
          // _queueMessageSeen), matching webapp's ConversationV2.tsx -
          // this refetch just needs to bring the new message in; once it
          // renders, VisibilityDetector picks it up on its own if it's
          // actually in view.
          initConversationProcess(widget.conversationId, newRange).then((_) {
            if (mounted) {
              setState(() {
                range = newRange;
              });
            }
          });
        }
      }
    });
  }

  /// Server pushes deletes over the same "messages_list" SSE channel used
  /// for every other message event (routes/messages/index.js's
  /// MessagesTrigger), distinguished only by message.deletedMessageID being
  /// present on the payload - there's no separate event name to switch on.
  /// Also scopes to this screen's conversation, since the channel fires for
  /// every conversation the socket is subscribed to, not just the open one.
  String? _deletedMessageIdFromSseEvent(SSEModel event) {
    try {
      final parsed = jsonDecode(event.data as String);
      final message = parsed["message"];
      if (message is! Map) return null;
      if (message["conversationID"]?.toString() != widget.conversationId) {
        return null;
      }
      return message["deletedMessageID"]?.toString();
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    realmRemovals.removeListener(_onRealmRemoval);
    _eventBusSubscription?.cancel();
    _seenDebounceTimer?.cancel();
    _scrollController.dispose();
    _composerFocus.dispose();
    _voiceRecorder.dispose();
    super.dispose();
  }

  /// Whether the list is scrolled to where older messages get loaded.
  ///
  /// `reverse: true`, so the TOP of a conversation - the oldest end - is
  /// maxScrollExtent, not zero.
  bool get _atLoadMoreEdge {
    if (!_scrollController.hasClients) return false;
    final position = _scrollController.position;
    return position.pixels >= position.maxScrollExtent - 20;
  }

  void _onScroll() {
    if (_atLoadMoreEdge) _loadMore();
    _updateJumpToBottom();
  }

  /// `reverse: true`, so the NEWEST end is pixels == 0 and scrolling back in
  /// time increases it.
  ///
  /// Measured against the viewport rather than a fixed pixel count: "far
  /// enough that scrolling back is a chore" is about a screenful, and a
  /// screenful is a different number of pixels on a phone and on a tablet.
  void _updateJumpToBottom() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final threshold = (position.viewportDimension * 0.75).clamp(240.0, 1200.0);
    final show = position.pixels > threshold;

    if (show == _showJumpToBottom) return;
    // setState per CROSSING, not per scroll event. A scroll fires these by the
    // dozen, and rebuilding a conversation on each one is a visible cost for a
    // value that changes twice.
    if (mounted) setState(() => _showJumpToBottom = show);
  }

  /// Back to the newest message.
  void _jumpToBottom() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;

    // A long conversation is thousands of pixels away, and animating the whole
    // distance means building every message in between, one frame at a time.
    // Jumping most of the way first keeps the cost flat and still leaves a
    // movement the eye can follow, so it does not read as a teleport.
    final runway = position.viewportDimension * 1.5;
    if (position.pixels > runway) _scrollController.jumpTo(runway);

    _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeOut,
    );
  }

  /// Fetches the next page of older messages.
  ///
  /// Two things used to go wrong here, and between them they produced the
  /// "spinner appears, spins, vanishes, nothing loaded - but scrolling down
  /// and back up works" behaviour:
  ///
  ///  1. `isRefreshed` gates the spinner AND re-entry, but it was cleared by
  ///     a flat `Future.delayed(2500ms)` started alongside the fetch and
  ///     never tied to it. Any fetch slower than 2.5s had its spinner
  ///     disappear mid-flight, and any fetch faster than 2.5s left the gate
  ///     shut for the remainder - so a second, legitimate trigger in that
  ///     window was dropped.
  ///  2. Nothing retried a dropped trigger. [_onScroll] runs on scroll
  ///     EVENTS, and a finger resting at the top of the list produces none -
  ///     hence needing to scroll away and back to generate a fresh one.
  ///
  /// So the gate now opens when the request actually finishes, and the
  /// finish re-checks the edge itself rather than waiting to be asked again.
  void _loadMore() {
    if (!mounted || isRefreshed) return;
    // Was also gated on conversationInfo != null - participant info, nothing
    // to do with whether more messages exist, and null for longer than
    // expected on some conversations (see getConversationInfoRequest's
    // fallback handling), which silently blocked load-more entirely.
    if (range >= totalMessages) return;

    final nextRange = range + 20;
    final countBefore = conversationContentList.length;
    setState(() => isRefreshed = true);

    initConversationProcess(widget.conversationId, nextRange).then((ok) {
      if (!mounted) return;
      setState(() {
        // Only on success. Advancing past a range that failed to load leaves
        // a hole: the next fetch asks for range+40 with range+20 never having
        // arrived, and those messages are simply never requested again.
        if (ok) range = nextRange;
        isRefreshed = false;
      });

      // Nothing else will ask. If the user held position at the top through
      // the fetch, no scroll event fires to notice that the gate reopened.
      //
      // Bounded by `grew`: a successful fetch that returns nothing new adds
      // no scroll extent, which leaves the position still at the edge - and
      // re-triggering on that is an unbounded request loop, not pagination.
      // A fetch that DID grow the list has usually moved the edge out of
      // range anyway, so this mostly fires when the user really is still
      // waiting at the top.
      final grew = conversationContentList.length > countBefore;
      if (!ok || !grew) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _atLoadMoreEdge) _loadMore();
      });
    });
  }

  /// The conversation's real type - only known once conversationSetup has
  /// resolved (see _startLoading); "single" is a safe default while
  /// loading, since every _conversationType check below just degrades to
  /// the single-conversation path until the real value lands.
  String get _conversationType =>
      conversationSetup?['conversationType']?.toString() ?? "single";

  /// Whether to offer Manage: webapp's exact condition, `type !== "single" &&
  /// is_admin`, read from the same conversation info payload.
  bool get _canManageRealm =>
      _conversationType != "single" &&
      (conversationInfo?.canManageRealm ?? false);

  /// Pushes the info screen, handing it the model this screen already has.
  /// Identity comes from the same two getters the header uses, so the two
  /// cannot disagree about who you are talking to.
  void _openConversationInfo() {
    final info = conversationInfo;
    if (info == null) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ConversationInfoScreen(
        info: info,
        conversationId: widget.conversationId,
        title: _headerDisplayName,
        profile: _headerAvatarSrc.isEmpty ? null : _headerAvatarSrc,
        conversationType: _conversationType,
      ),
    ));
  }

  /// A channel shows its TYPE icon where a conversation shows a face - there is
  /// no avatar for a room, and web puts a hash there too. Same matrix as the
  /// channels list: lock for private, hash for public.
  IconData get _channelIcon =>
      (conversationInfo?.isPrivate ?? false) ? Icons.lock : Icons.tag;

  /// Gold for a channel, brand blue everywhere else.
  ///
  /// Called directly by everything this screen builds itself, and ALSO handed to
  /// CLAccent for the widgets below it. Both, deliberately: CLAccent.of() is
  /// invisible to the context that creates the CLAccent, so this screen cannot
  /// read its own accent through it - doing that was why the reply bar, the
  /// assist row and the header icons all stayed blue while the bubbles went
  /// gold.
  /// Three states, not two: grey while the type is UNKNOWN, then blue for a
  /// conversation or gold for a channel.
  ///
  /// This used to derive from _showsCallButtons, which is false both for a
  /// channel AND while loading - so every conversation went gold for a beat
  /// before turning blue, the mirror image of the bug it was meant to fix.
  /// Committing to either colour before the answer is known guarantees the wrong
  /// one half the time; a neutral in between is the only honest option, and it
  /// reads as loading rather than as a decision being reversed.
  Color _accentFor(CLPalette p) {
    if (conversationSetup == null) return p.text3;
    return _isChannelType ? p.gold : p.brand;
  }

  /// Whether this conversation offers calls in its header.
  ///
  /// Channels don't. A server channel is a room, not a line to a person: web's
  /// channel header carries info and settings, never a call button, and ringing
  /// "everyone in #general" is not a thing the call stack models - it resolves
  /// recipients from participants, which for a channel is the whole server.
  /// A channel or a server channel, as opposed to a person or a group.
  ///
  /// Only meaningful once conversationSetup has landed - see _accentFor, which
  /// deliberately does NOT ask this question before then.
  bool get _isChannelType =>
      _conversationType == "channel" || _conversationType == "server";

  bool get _showsCallButtons {
    // UNKNOWN until conversationSetup lands: _conversationType defaults to
    // "single" while loading, so deciding early showed the call buttons for a
    // beat and then pulled them out from under the user on every channel. Absent
    // is the honest answer before the type is known, and it is also the quieter
    // one - a control appearing is far less jarring than one vanishing.
    if (!_conversationReady) return false;
    return !_isChannelType;
  }

  /// Whether this screen's CONTROLS should work at all.
  ///
  /// Every control here acts on a conversation - calling its people, opening its
  /// info, sending into it. None of that has a subject until the thread has
  /// actually loaded, and none of it can succeed if it failed to. A live-looking
  /// button on a thread that is not there is the worst of the three states: it
  /// invites a tap and then either does nothing or throws.
  ///
  /// isInitialized as well as the two flags, so this also covers the window
  /// between setup landing and messages arriving - a send in there has no
  /// conversationInfo to resolve recipients from.
  bool get _conversationReady =>
      conversationLoadError == null &&
      conversationSetup != null &&
      isInitialized;

  /// A round placeholder the size of one icon button.
  ///
  /// Skeletons, not absent controls: the composer and the header are FIXED
  /// furniture, and a bar that arrives a piece at a time reads as broken. This
  /// says "a button is coming here" and holds the space, which is the same
  /// contract the header avatar and the message list already keep.
  Widget _controlSkeleton({double size = 30}) => CLSkeleton(
        width: size,
        height: size,
        borderRadius: BorderRadius.circular(size / 2),
      );

  /// The same, boxed to the 40x40 an icon button occupies.
  ///
  /// The box is the point, in the header as much as the composer: a real button
  /// is a 24px icon inside a 40px hit area, so its neighbours sit ~18px apart. A
  /// bare 30px circle with the same 2px gap between them looked crammed together
  /// - the gap was right and the padding around it was missing.
  Widget _controlSkeletonBox() => SizedBox(
        width: 40,
        height: 40,
        child: Center(child: _controlSkeleton()),
      );

  /// What to call this place in prose - "channel", "group chat"...
  ///
  /// Falls back to the generic noun while the type is unknown, which is exactly
  /// the case for a setup failure: nothing has told us what we failed to open
  /// yet, and guessing "channel" there is a worse answer than not saying.
  String get _conversationNoun {
    if (conversationSetup == null) return 'conversation';
    return switch (_conversationType.toLowerCase()) {
      'channel' || 'server' => 'channel',
      'voice' => 'voice channel',
      'group' => 'group chat',
      _ => 'conversation',
    };
  }

  /// Webapp's wording for a channel it could not open - ServerConversation
  /// renders "You do not have access to this channel" - generalised to the
  /// other kinds here.
  ///
  /// It is the likeliest cause by far, a private channel you are not in or a
  /// realm you were removed from, and the only one the user can act on. The same
  /// request error also covers a transport failure, which is what the second
  /// line below leaves room for rather than asserting access is the only
  /// explanation.
  String get _accessErrorTitle =>
      'You do not have access to this $_conversationNoun';

  /// Voice notes go the same way as calls in a channel: a room is not somebody
  /// you leave a voice message for. Aliased rather than reusing the call getter
  /// at the call site, so the composer reads as gating a mic and not a phone.
  bool get _showsVoiceNote => _showsCallButtons;

  /// Whether the attach/photo/mic buttons are folded into
  /// [_composerExpandButton] - while typing, so the field gets their width.
  /// Never mid-recording: the buttons there are cancel and stop.
  bool get _composerCollapsed => _composerFocused && !_isRecordingVoice;

  // A setState only when focus actually changes - not per keystroke, which is
  // what the field's onChanged deliberately avoids.
  void _onComposerFocusChange() {
    if (!mounted || _composerFocused == _composerFocus.hasFocus) return;
    setState(() => _composerFocused = _composerFocus.hasFocus);
  }

  /// Stands in for the folded composer buttons. Lets go of the field, which
  /// puts the keyboard away and brings the buttons back.
  Widget _composerExpandButton(CLPalette p) => ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 40, maxHeight: 40),
        child: ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.transparent,
                elevation: 0,
                padding: EdgeInsets.zero),
            onPressed: _composerFocus.unfocus,
            child: Center(
              child: Icon(
                Icons.chevron_right_rounded,
                color: _accentFor(p),
                size: 26,
              ),
            )),
      );

  /// Anything you can be a MEMBER of can be left - except a PUBLIC channel,
  /// whose membership follows the server rather than being yours to drop. That
  /// is the same rule web applies to adding people (`addableMember` excludes a
  /// public channel or voice room): if you cannot be individually added, you
  /// cannot individually leave, and offering it would be a button that either
  /// fails or silently re-adds you on the next visit.
  ///
  /// Not gated on is_admin - leaving is the one action a plain member most
  /// needs.
  bool get _canLeaveConversation {
    if (_conversationType == "single") return false;
    if (_isChannelType) return conversationInfo?.isPrivate ?? false;
    return true;
  }

  /// "Manage group" / "Manage channel" / "Manage server"… Built the same way as
  /// [_leaveLabel], from the conversation's own type, so a type this app does
  /// not render yet still gets a sensible noun.
  String get _manageLabel {
    const known = {'group', 'channel', 'server', 'voice'};
    final type = _conversationType.toLowerCase();
    return known.contains(type) ? 'Manage $type' : 'Manage';
  }

  /// "Leave group" / "Leave channel" / "Leave server"…
  ///
  /// Built from the conversation's own type rather than a lookup table, so a
  /// type this app doesn't render yet still gets a sensible label instead of
  /// the wrong noun. Unknown types fall back to the bare verb.
  String get _leaveLabel {
    const known = {'group', 'channel', 'server', 'voice'};
    final type = _conversationType.toLowerCase();
    return known.contains(type) ? 'Leave $type' : 'Leave';
  }

  /// Leaving IS removing yourself: /realms/remove-user takes account_ids, and
  /// the server applies the same rules whether an admin removes someone or
  /// you remove yourself. Confirmed first - it is not undoable from this side,
  /// since a private realm needs an invitation to get back into.
  Future<void> _leaveRealm() async {
    final p = cl(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text('$_leaveLabel?',
            style: TextStyle(color: p.text, fontSize: CLType.screenTitle)),
        content: Text(
          "You'll stop receiving messages here, and you'll need to be added "
          "back to rejoin.",
          style: TextStyle(color: p.text2, fontSize: CLType.body),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('Cancel', style: TextStyle(color: p.text2))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: TextButton.styleFrom(foregroundColor: p.pink),
              child: const Text('Leave')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    // The ENTITY id, not the account id. remove-user's field is called
    // `account_ids` but web passes `member.entity.id` into it - sending an
    // account id there is a request that succeeds and removes nobody, which
    // is exactly what "Leave doesn't work" looked like.
    final entityId = appStore.state.userAuth.user.entityId;
    final realmId = conversationInfo?.contactID ?? widget.conversationId;
    final result =
        await ProfileApi().removeRealmMembersRequest(realmId, [entityId]);
    if (!mounted) return;

    if (!result.ok) {
      // Usually "Transfer ownership to another member before leaving." - a
      // thread has no my_role to check up front, so the server's own reason
      // is what explains why nothing happened.
      CLAlerts.show(result.message ?? 'Could not leave. Please try again.',
          type: CLAlertType.warning);
      return;
    }
    // Refresh the list this thread just dropped off, then leave the screen -
    // staying in a conversation you are no longer part of shows a thread that
    // can't be posted to.
    final refreshed = await ConversationsApi().getConversationListRequest();
    if (refreshed != null) {
      appStore.dispatch(DispatchModel(setMessagesListT, refreshed.items));
    }
    if (mounted) context.go('/messages');
  }

  /// "Ongoing Call" + Join, shown while somebody is in this conversation's
  /// room. Web's equivalent (ConversationV2.tsx) renders the same card inside
  /// the message list; this sits pinned under the header instead, because that
  /// list is `reverse: true` and an entry injected into it would ride the
  /// scroll away from view. Same content, same action.
  ///
  /// Rebuilt off VoiceRoomPresence.revision rather than setState, so people
  /// joining and leaving move the banner without the whole conversation
  /// rebuilding.
  Widget _ongoingCallBanner(CLPalette p) {
    return ValueListenableBuilder<int>(
      valueListenable: VoiceRoomPresence.instance.revision,
      builder: (context, _, __) {
        // Same conversation kinds the call buttons themselves allow - a
        // conference or a realm DM has no "join this call" of its own.
        if (_conversationType != "single" && _conversationType != "group") {
          return const SizedBox.shrink();
        }

        final participants =
            VoiceRoomPresence.instance.participantsFor(widget.conversationId);
        if (participants.isEmpty) return const SizedBox.shrink();

        // Already in THIS call - offering "Join" would be offering what the
        // user is doing. (Reachable by navigating back from the call screen
        // without hanging up.)
        final engine = CallController.instance;
        if (engine.isBusy && engine.conversationID == widget.conversationId) {
          return const SizedBox.shrink();
        }

        // Web's wording exactly: one occupant is named, several are counted.
        // The name can be absent when presence came from an ids-only source,
        // so it degrades to the count rather than rendering "@null".
        final firstName = participants.first.username;
        final who = participants.length == 1 && (firstName?.isNotEmpty ?? false)
            ? "@$firstName"
            : "${participants.length} participants";

        // Full-bleed and square, sharing the header's surface and its 0.5
        // bottom border - so it reads as a continuation of the header band
        // rather than a card floating over the message list. The only rule
        // between the two is the header's own bottom border.
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: p.surface,
            border: Border(
              bottom: BorderSide(width: 0.5, color: p.border),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      "Ongoing Call",
                      style: TextStyle(
                        color: p.text,
                        fontSize: CLType.body,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      "$who joined the call",
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          TextStyle(color: p.text2, fontSize: CLType.caption),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              // "audio" matches web's button, which calls initializeCall
              // ("audio") regardless of how the call was started - joining
              // never turns your camera on for you.
              TextButton(
                onPressed: () => _initiateCall("audio"),
                style: TextButton.styleFrom(
                  backgroundColor: p.surface2,
                  foregroundColor: p.text,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                    side: BorderSide(color: p.border),
                  ),
                ),
                child: Text(
                  "Join Call",
                  style: TextStyle(
                    fontSize: CLType.bodySm,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  /// Archive / Unarchive + Delete menu - webapp's ConversationV2 options
  /// (minus Minimize, which is desktop-only). Strictly single + group only
  /// (the caller gates on _conversationType). Archive/Delete remove the
  /// conversation from the list and leave the thread; Unarchive restores it.
  Widget _conversationMenu(CLPalette p) {
    final archived = conversationInfo?.isArchived ?? false;
    return PopupMenuButton<ConversationAction>(
      tooltip: 'Options',
      color: p.surface,
      padding: EdgeInsets.zero,
      iconSize: 24,
      constraints: const BoxConstraints(minWidth: 180),
      icon: Icon(Icons.info, color: _accentFor(cl(context)), size: 24),
      onSelected: _updateChatHistory,
      itemBuilder: (context) => [
        // First, and for every conversation type - web's menu leads with Info
        // too. Disabled until conversationInfo has landed, since the screen is
        // built entirely from it rather than fetching its own copy.
        PopupMenuItem(
          enabled: conversationInfo != null,
          onTap: _openConversationInfo,
          child: Row(children: [
            Icon(Icons.info_outline, size: 18, color: p.text2),
            const SizedBox(width: 10),
            Text('Info',
                style: TextStyle(color: p.text, fontSize: CLType.body)),
          ]),
        ),
        // Admins only, and never for a single chat - see [_canManageRealm].
        // Not a ConversationAction: managing the realm behind a conversation
        // is not something that happens TO the chat history, so it doesn't
        // belong in the enum the other two share with the long-press sheet.
        if (_canManageRealm)
          PopupMenuItem(
            // contactID, the same key webapp navigates with - the profile
            // route resolves a conversation id as readily as a slug.
            onTap: () => openRealmManage(
                context, conversationInfo?.contactID ?? widget.conversationId),
            child: Row(children: [
              Icon(Icons.tune, size: 18, color: p.text2),
              const SizedBox(width: 10),
              Text(_manageLabel,
                  style: TextStyle(color: p.text, fontSize: CLType.body)),
            ]),
          ),
        // Archive and Delete act on YOUR COPY of a chat history. A channel has
        // no such thing - it belongs to the server, and hiding or clearing it
        // for yourself is not a concept the server models. So a channel's menu
        // is Info, Manage and (conditionally) Leave, and nothing else.
        if (!_isChannelType)
          PopupMenuItem(
            value: archived
                ? ConversationAction.unarchive
                : ConversationAction.archive,
            child: Row(children: [
              Icon(archived ? Icons.unarchive_outlined : Icons.archive_outlined,
                  size: 18, color: p.text2),
              const SizedBox(width: 10),
              // Sized from CLType - PopupMenuItem otherwise inherits Material's
              // 16, larger than anything in this app's scale, and out of step
              // with the long-press sheet offering these same two options.
              Text(archived ? 'Unarchive' : 'Archive',
                  style: TextStyle(color: p.text, fontSize: CLType.body)),
            ]),
          ),
        if (!_isChannelType)
          PopupMenuItem(
            value: ConversationAction.delete,
            child: Row(children: [
              Icon(Icons.delete_outline, size: 18, color: p.pink),
              const SizedBox(width: 10),
              Text('Delete',
                  style: TextStyle(color: p.pink, fontSize: CLType.body)),
            ]),
          ),
        // GROUPS only, and above Leave so the destructive entry stays last.
        //
        // Not single (not a realm - report the person from their profile, or
        // one message from its long-press menu) and not channel/server (the
        // SERVER is what moderation acts on, and it is reportable from the
        // server header rather than from one of its threads).
        //
        // Not a ConversationAction, for the same reason Manage isn't: filing a
        // report doesn't happen TO the chat history.
        if (_conversationType == "group")
          PopupMenuItem(
            onTap: () => showReportSheet(
              context,
              targetType: ReportTargetType.realm,
              // A group's conversation id IS its realm id, which the reports
              // endpoint resolves a realm from just as it does an entity id.
              targetId: conversationInfo?.contactID ?? widget.conversationId,
              title: 'Report this group',
            ),
            child: Row(children: [
              Icon(Icons.report, size: 18, color: p.pink),
              const SizedBox(width: 10),
              Text('Report group',
                  style: TextStyle(color: p.pink, fontSize: CLType.body)),
            ]),
          ),
        if (_canLeaveConversation)
          PopupMenuItem(
            onTap: _leaveRealm,
            child: Row(children: [
              Icon(Icons.logout, size: 18, color: p.pink),
              const SizedBox(width: 10),
              Text(_leaveLabel,
                  style: TextStyle(color: p.pink, fontSize: CLType.body)),
            ]),
          ),
      ],
    );
  }

  /// Shares applyConversationAction with the messages list's long-press sheet
  /// so the two entry points cannot drift on what an action actually does.
  /// The navigation afterwards is this screen's own concern - the list has
  /// nowhere to go.
  Future<void> _updateChatHistory(ConversationAction action) async {
    final ok = await applyConversationAction(widget.conversationId, action);
    if (!mounted) return;
    if (!ok) {
      // Already reported by the request (reportedAction).
      return;
    }
    // Leave the thread once it is archived or deleted - mirrors webapp
    // (navigate to /messages + remove the conversation from the list).
    context.go('/messages');
  }

  /// The other participant's (single) or the realm/group's (group) display
  /// name and avatar - both come from the same "details" object GET
  /// /m/conversation/:conversationID returns (see _startLoading), matching
  /// webapp's ConversationV2.tsx exactly (conversationsetup.details.display_name
  /// / .profile). This is the ONLY source for header identity - this screen
  /// used to also accept a richer navigation-time "extra" object, which
  /// worked when opened from the Messages list or Contacts (which had that
  /// data on hand already) but left the header/avatar permanently blank
  /// when opened from Profile's or Search's "Message" button, neither of
  /// which have anything but the conversationID to hand over. Matches
  /// ConversationV2.tsx's actual contract: it only takes a conversationID
  /// and resolves everything else itself via InitConversationInfoRequest.
  String get _headerDisplayName {
    final details = conversationSetup?['details'];
    final name = details is Map ? details['display_name']?.toString() : null;
    return (name != null && name.isNotEmpty && name != "Unknown User")
        ? name
        : "";
  }

  String get _headerAvatarSrc {
    final details = conversationSetup?['details'];
    final profile = details is Map ? details['profile']?.toString() : null;
    return (profile != null && profile.isNotEmpty && profile != "none")
        ? profile
        : "";
  }

  /// The display badge. One field for both kinds of counterpart: the server
  /// normalises an account's is_badged and a realm's is_verified into
  /// details.is_verified. (Not the account's email-verified flag.)
  bool get _headerIsVerified {
    final details = conversationSetup?['details'];
    return details is Map && details['is_verified'] == true;
  }

  /// A conversation whose counterpart is a PAGE. Groups/channels/servers are
  /// realms too but are not pages, and the header already shows what they are.
  bool get _headerIsPage {
    final details = conversationSetup?['details'];
    return details is Map && details['realm_type']?.toString() == 'page';
  }

  /// A conversation whose counterpart is a BOT. Reads `type`, not
  /// `realm_type`, which is null for a bot.
  bool get _headerIsBot {
    final details = conversationSetup?['details'];
    return details is Map && details['type']?.toString() == 'bot';
  }

  /// Every other participant's entityID to ring - mirrors webapp's
  /// ConversationV2.tsx initializeCall's own fallback chain exactly:
  /// conversationSetup.details.entity_id for a single conversation (the
  /// one source confirmed to resolve even before conversationInfo has
  /// loaded), else conversationInfo.users (excluding self), else
  /// conversationSetup's raw participant_ids as a last resort.
  List<String> get _callRecipients {
    if (_conversationType == "single") {
      final other = _headerEntityId;
      return other != null && other.isNotEmpty ? [other] : [];
    }
    final myEntityId = appStore.state.userAuth.user.entityId;
    final fromInfo = (conversationInfo?.users ?? [])
        .map((u) => u.entityID)
        .where((id) => id.isNotEmpty && id != myEntityId)
        .toSet()
        .toList();
    if (fromInfo.isNotEmpty) return fromInfo;
    final rawParticipantIds = conversationSetup?['participant_ids'];
    if (rawParticipantIds is List) {
      return rawParticipantIds
          .map((id) => id.toString())
          .where((id) => id.isNotEmpty && id != myEntityId)
          .toList();
    }
    return [];
  }

  /// Caller-side entry point for both call buttons - mirrors webapp's
  /// initializeCall: fire the ring signal (CallRequest), then immediately
  /// join our own mediasoup room without waiting for the callee to answer
  /// (an SFU room supports joining before anyone else has). callType is
  /// "audio" or "video" - video capture/rendering itself is M7's concern,
  /// this always produces mic-only for now regardless of which button was
  /// tapped, same limitation the M1-M4 milestones already carried.
  Future<void> _initiateCall(String callType) async {
    if (_conversationType != "single" && _conversationType != "group") return;
    if (appStore.state.currentCall != null) return; // already on a call
    final recipients = _callRecipients;
    if (recipients.isEmpty) return;

    // A call is ALREADY running in this conversation - walk into it instead
    // of announcing a new one. Matches webapp, where initializeCall returns
    // before CallRequest when getChannelPreviewParticipants is non-empty
    // (ConversationV2.tsx).
    //
    // Ringing here is not merely redundant, it is wrong twice over: everyone
    // already in the call gets an incoming-call alert for the call they are
    // in, and the ring announces a "new call" that nobody is actually
    // starting. Presence comes from the same /u/notify-voice-join fan-out the
    // call engine emits on join, seeded on fetch by conversations_api.
    //
    // isOutgoing:false, because nothing is being rung: it is the accept path's
    // value, and it keeps the engine's 45s ringing watchdog off a call that
    // was never ringing (see CallController._startRingingWatch).
    if (VoiceRoomPresence.instance.countFor(widget.conversationId) > 0) {
      final joinedOngoing = await CallController.instance.joinCall(
        conversationID: widget.conversationId,
        conversationType: _conversationType,
        callType: callType,
        isOutgoing: false,
        recepients: recipients,
        startCameraOff: callType != "video",
        displayName: _headerDisplayName,
        displayImage: _headerAvatarSrc,
      );
      if (!joinedOngoing) return;

      appStore.dispatch(DispatchModel(
          setCurrentCallT,
          CallSession(
              conversationID: widget.conversationId,
              conversationType: _conversationType,
              callType: callType,
              isOutgoing: false,
              recepients: recipients)));

      if (mounted) context.push('/call/active');
      return;
    }

    final me = appStore.state.userAuth.user;
    // A switched-to page calls as the page, not as the person behind it.
    final callerName =
        me.isActingAsEntity ? me.activeDisplayName : me.firstname;
    final caller = CallerInfo(name: callerName, entityId: me.entityId);
    // A group call is announced as the group - its name alone.
    final callDisplayName =
        _conversationType == "single" ? callerName : _headerDisplayName;

    // Fire-and-forget - the callee's incoming-call screen is driven by the
    // "incomingcall" SSE event this triggers, not by anything in this
    // response.
    CallApi().callRequest(ICallRequest(
      callType: callType,
      callDisplayName: callDisplayName,
      conversationType: _conversationType,
      conversationID: widget.conversationId,
      caller: caller,
      recepients: recipients,
      // MY avatar, not the header's.
      //
      // Everything in this payload describes the person being ANNOUNCED, and
      // for a 1:1 call that is the caller - which callDisplayName above already
      // gets right (me.firstname). displayImage was reading _headerAvatarSrc,
      // the picture in our own conversation header, which is the person we are
      // ringing: the callee's alert showed the callee their own face under the
      // caller's name.
      //
      // Empty collapses to "none" rather than being sent through: the alert
      // screen only checks for the literal "none" before handing the value to
      // NetworkImage, so an empty string would reach it as a URL.
      //
      // A group call shows the GROUP's picture - initials when it has none.
      displayImage: _conversationType == "single"
          ? ((me.activeAvatarSrc ?? '').isNotEmpty
              ? me.activeAvatarSrc!
              : "none")
          : (_headerAvatarSrc.isNotEmpty ? _headerAvatarSrc : "none"),
    ));

    final joined = await CallController.instance.joinCall(
      conversationID: widget.conversationId,
      conversationType: _conversationType,
      callType: callType,
      isOutgoing: true,
      recepients: recipients,
      startCameraOff: callType != "video",
      displayName: _headerDisplayName,
      displayImage: _headerAvatarSrc,
    );
    if (!joined) return;

    appStore.dispatch(DispatchModel(
        setCurrentCallT,
        CallSession(
            conversationID: widget.conversationId,
            conversationType: _conversationType,
            callType: callType,
            isOutgoing: true,
            recepients: recipients)));

    if (mounted) context.push('/call/active');
  }

  /// The other participant's entity id, single conversations only - a
  /// group's avatar has no single "online" state to show (matches webapp's
  /// activeuserSpecific gating on conversationType === "single").
  String? get _headerEntityId {
    if (_conversationType != "single") return null;
    final details = conversationSetup?['details'];
    return details is Map ? details['entity_id']?.toString() : null;
  }

  /// Tapping the header avatar/name opens the OTHER entity's profile. Only for
  /// single conversations - the other party in a 1:1 can be a user, a
  /// realm/page, OR A BOT. The server resolves details.type to 'user',
  /// 'realm' or 'bot', and details.username to COALESCE(user.username,
  /// realm.slug, bot.handle) - i.e. exactly the identifier each profile route
  /// wants. A bot used to fall through to the user branch, landing on
  /// /user/`<handle>` - a profile that does not resolve, so the header looked
  /// tappable and led nowhere. No-ops for group/channel (no single profile to
  /// open) or before setup has resolved.
  void _openHeaderProfile() {
    if (_conversationType != "single") return;
    final details = conversationSetup?['details'];
    if (details is! Map) return;
    final username = (details['username'] ?? '').toString();
    if (username.isEmpty || username == 'unknown') return;
    final route = switch ((details['type'] ?? '').toString()) {
      'realm' => '/realm/$username',
      'bot' => '/bot/$username',
      _ => '/user/$username',
    };
    context.push(route);
  }

  /// "Active Now" while online, else "Active <time since> ago" once we
  /// have a last-seen timestamp for them, else the generic fallback text -
  /// matches webapp's userSessionStatusFromContacts, simplified to always
  /// use a relative label instead of its live-vs-snapshot formatting split
  /// (see date_words.dart's timeSince doc comment for why).
  String _headerSubtitle(Map<String, PresenceInfo> presence) {
    if (_conversationType != "single") return "Members are Active";
    final entityId = _headerEntityId;
    if (entityId == null) return "Recently Active";
    final info = presence[entityId];
    if (info == null) return "Recently Active";
    if (info.online) return "Active Now";
    if (info.lastSeen != null) return "Active ${timeSince(info.lastSeen!)}";
    return "Recently Active";
  }

  /// The conversationInfo member behind message.sender (an entity id), for the
  /// sender avatar beside a group or channel message. Null until
  /// conversationInfo has loaded, or for a sender who is not a member (System)
  /// - the avatar then falls back to initials from [_resolveSenderName].
  UsersContactPreview? _resolveSenderMember(String entityId) {
    for (final member
        in conversationInfo?.usersWithInfo ?? const <UsersContactPreview>[]) {
      if (member.entityID == entityId) return member;
    }
    return null;
  }

  /// The faces beside the typing bubble in a group or channel. The ping's own
  /// identity first (newer servers send the typer's name and picture), the
  /// member row second. An older server's ping names only the ACCOUNT, which
  /// no member row here carries, so it falls back to initials.
  List<TypingFace> _typingFaces(List<IsTypingMetaData> typers) =>
      typers.map((typer) {
        final member = typer.entityID == null
            ? null
            : _resolveSenderMember(typer.entityID!);
        final memberSrc =
            member != null && member.profile != "none" ? member.profile : null;
        return TypingFace(
          key: typer.key,
          name: typer.displayName ?? member?.displayName ?? "Someone",
          // The entity id, like the message avatars, so a face keeps its
          // colour between the typing bubble and the thread.
          colorKey: typer.entityID ?? typer.userID,
          src: typer.profile ?? memberSrc,
          kind: typer.entityType ?? member?.entityType,
        );
      }).toList();

  /// Resolves message.sender (an entity id) to something worth showing a
  /// human - "You" for the current account, else the matching participant's
  /// name from conversationInfo.usersWithInfo, falling back to the raw id
  /// only if neither is available yet (e.g. conversationInfo hasn't loaded).
  String _resolveSenderName(String entityId) {
    if (entityId == _myAccountId) return "You";

    // BEFORE the single-conversation branch, not after. System answers
    // built-in commands in conversations it is not a member of, so it appears
    // in a DM as a sender who is neither you nor the other person - and that
    // branch would confidently label its message with the other person's
    // name. In a group it would otherwise fall through to "Member 0002".
    if (isSystemBot(entityId)) return systemBotDisplayName;

    // Single conversations only ever have two participants - if it isn't
    // "me", it's the other person, already named by _headerDisplayName
    // (same conversationSetup.details this pulls from). Reliable regardless
    // of whether conversationInfo has finished loading, or whether its id
    // fields actually match this message's sender.
    if (_conversationType == "single" && _headerDisplayName.isNotEmpty) {
      return _headerDisplayName;
    }

    // GET /m/conversation/:id (conversationSetup) is the endpoint
    // confirmed working for this exact screen (see _startLoading) - try it
    // before the older conversationInfo.usersWithInfo, which comes back
    // empty/mismatched more often (e.g. the connection-less-conversation
    // edge case documented on ConversationInfoModel.fromJson).
    final setupDetails = conversationSetup?['details'];
    if (setupDetails is Map &&
        setupDetails['entity_id']?.toString() == entityId) {
      final name = setupDetails['display_name']?.toString();
      if (name != null && name.isNotEmpty && name != "Unknown User") {
        return name;
      }
    }

    final matches = conversationInfo?.usersWithInfo
        .where((u) => u.entityID == entityId)
        .toList();
    if (matches != null && matches.isNotEmpty) return matches.first.displayName;

    if (kDebugMode) {
      print("[_resolveSenderName] no match for entityId=$entityId");
      print("  conversationSetup.details=${conversationSetup?['details']}");
      print("  conversationInfo.usersWithInfo="
          "${conversationInfo?.usersWithInfo.map((u) => '{entityID:${u.entityID}, userID:${u.userID}, name:${u.displayName}}').toList()}");
    }
    // No source has this participant's name (seen live: the /conversationinfo
    // endpoint returning usersWithInfo: null for a group - the deployed
    // server's current behavior there doesn't match what this repo's
    // getRealmWithUsers/formatToDesiredStructure would produce, which always
    // .map()s to an array, never null - a deploy-lag mismatch, not something
    // fixable from here). A 36-char uuid is a worse fallback than a short,
    // honestly-unresolved label.
    return "Member ${entityId.length >= 4 ? entityId.substring(entityId.length - 4) : entityId}";
  }

  /// Removed from the realm behind this conversation, live - a group chat, a
  /// channel, any type.
  ///
  /// Leaves the screen, the same way [_leaveRealm] does. Staying put with an
  /// explanation was the wrong call: this is a thread you can no longer read or
  /// post to, and it has already been dropped from the conversation list behind
  /// you, so there is nothing here to come back to.
  ///
  /// pop, not a fixed destination: this screen is pushed from wherever you
  /// opened it, so back is the messages list for a conversation and the server's
  /// channel list for a channel. go('/messages') only as a floor for the case
  /// where there is nothing to pop.
  ///
  /// conversationLoadError is set first anyway - if navigation cannot happen for
  /// any reason, the screen at least says why and every control stays disabled
  /// through [_conversationReady], rather than offering a send the server will
  /// refuse.
  ///
  /// Compared against BOTH ids because they are not always the same value: a
  /// group's realm id IS its conversation id, but a channel's is not, and
  /// contactID is the realm id the Manage and Leave entries already use.
  void _onRealmRemoval() {
    final removal = realmRemovals.value;
    if (!mounted || removal == null) return;
    final mine = {widget.conversationId, conversationInfo?.contactID};
    if (!mine.contains(removal.realmId)) return;

    final noun = _conversationNoun;
    setState(() =>
        conversationLoadError = 'You are no longer a member of this $noun');

    // Resolved BEFORE the pop: afterwards this context is defunct. The notice
    // is app-level (CLAlerts), so it survives the navigation and shows over
    // whatever screen you end up on - otherwise the thread would simply vanish
    // with no explanation at all.
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop();
    } else {
      context.go('/messages');
    }
    CLAlerts.show('You were removed from this $noun.', type: CLAlertType.info);
  }

  /// The message the composer is quoting, or null when it isn't in the loaded
  /// page (it can be older than what's been fetched).
  ///
  /// The reply panel used to re-run this `where(...)` inline for every single
  /// value it needed - background colour, label, label colour, content, content
  /// colour, twice over for the two panel variants. Eight copies of one lookup
  /// is how the two bugs here happened: one copy interpolated `sender` raw (a
  /// uuid in the composer) and another compared it against `user.id` instead of
  /// `user.entityId`, so the quoted-content preview stayed black on the blue
  /// background while the label beside it was correct.
  MessageContent? get _quotedMessage {
    final matches = conversationContentList
        .where((message) => message.messageID == isReplying.replyingTo)
        .toList();
    return matches.isEmpty ? null : matches.first;
  }

  /// Whether the quoted message is one of MINE - which is what the reply
  /// panel's blue-vs-grey (and white-vs-black) styling keys off.
  ///
  /// `sender` holds an ENTITY id, so this has to compare against entityId.
  /// Comparing against the account id never matches, for anyone.
  bool get _isQuotingSelf => _quotedMessage?.sender == _myAccountId;

  /// The composer's "Replying to ..." line. Empty when there's nothing quoted;
  /// the label is painted transparent in that case anyway.
  String get _replyingToLabel {
    final quoted = _quotedMessage;
    if (quoted == null) return "";
    // Kept as "your message" rather than _resolveSenderName's "You" - the
    // sentence reads about the message here, not about the person.
    if (_isQuotingSelf) return "Replying to your message";
    return "Replying to ${_resolveSenderName(quoted.sender)}";
  }

  /// The reply panel's summary, as a WIDGET.
  ///
  /// A quoted text message renders its tokens the same way the quoted bubble
  /// does - a command is what the message was about, and the panel telling you
  /// what you are replying to is exactly where that matters. Every other type
  /// is a fixed label ("a photo"), so it stays a plain Text.
  ///
  /// The clipping, colour, size and alignment are the panel's own and are
  /// passed straight through: this changes what is rendered, not the layout.
  Widget _quotedPreview(CLPalette p) {
    final quoted = _quotedMessage;
    final style = TextStyle(
      fontSize: CLType.caption,
      color: _quotedForeground(p),
      overflow: TextOverflow.ellipsis,
    );

    if (quoted == null ||
        quoted.messageType != "text" ||
        quoted.content.toString().trim().isEmpty) {
      return Text(
        _quotedPreviewText,
        style: style,
        maxLines: 2,
        textAlign: TextAlign.justify,
      );
    }

    return buildQuotedMessage(
      source: quoted.content,
      members: _mentionHighlightMembers,
      commands: _commandNames,
      style:
          MessageFormatStyle(base: style, mentionColor: _quotedForeground(p)),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.justify,
    );
  }

  /// One-line summary of the quoted message for the reply panel ("Photo",
  /// "Voice message", the text itself...). Empty when nothing is quoted.
  String get _quotedPreviewText {
    final quoted = _quotedMessage;
    if (quoted == null) return "";
    if (quoted.messageType == 'event') return quoted.eventReplySummary;
    // A post message (a post sent with no note): which post.
    if (quoted.messageType == "post") {
      final card = quoted.sentPost;
      return card == null
          ? sentPostSummary(quoted.postType)
          : replyTargetSummary(card);
    }
    // A sent post / moment or thought reply with no note: say what it was
    // (the panel was otherwise blank).
    final target = quoted.replyedtarget;
    if (quoted.messageType == "text" &&
        quoted.content.toString().trim().isEmpty &&
        target != null &&
        !target.isMessage) {
      return replyTargetSummary(target);
    }
    return messageReplyIdentifier(quoted.messageType, quoted.content);
  }

  /// Reply-panel styling: [mine] on your own quoted message, [others] on
  /// someone else's, [none] when nothing is quoted.
  T _quotedStyle<T>({required T mine, required T others, required T none}) =>
      _quotedMessage == null ? none : (_isQuotingSelf ? mine : others);

  /// The reply / AI-assist panel's surface, and the content that sits on it.
  ///
  /// Quoting YOUR message paints the panel in the thread accent, so its
  /// content is white on colour. Quoting someone else's paints it like an
  /// INCOMING BUBBLE - border2 with the normal text colour - which is what
  /// makes the panel read as the message it is quoting.
  ///
  /// Both halves used to be hardcoded (#dedede behind Colors.black), i.e. a
  /// light-mode palette written out by hand. In dark mode the panel stayed
  /// near-white with black text while every surface around it went dark. The
  /// tokens carry both themes, so there is nothing left to keep in sync.
  Color _quotedSurface(CLPalette p) => _quotedStyle(
        mine: _accentFor(p),
        others: p.border2,
        none: Colors.transparent,
      );

  Color _quotedForeground(CLPalette p) => _quotedStyle(
        mine: Colors.white,
        others: p.text,
        none: Colors.transparent,
      );

  /// Remembers where each member's seen face was last drawn, so a face that
  /// moves to a newer message can slide down to it (see SeenFacesRow).
  late final SeenFaceTracker _seenFaceTracker =
      SeenFaceTracker(scrollController: _scrollController);

  /// seenFaceAnchors for the loaded thread, recomputed only when the list is
  /// replaced - a refetch (which is what someone reading a message triggers,
  /// over the messages_list SSE event) always builds a new one - or when the
  /// member list it folds old account ids through arrives or changes.
  Map<String, List<String>> _seenAnchors = const {};
  List<MessageContent>? _seenAnchorsFor;
  int _seenAnchorsLength = -1;
  Object? _seenAnchorsMembers;

  Map<String, List<String>> _currentSeenAnchors(UserAuth userAuth) {
    final list = conversationContentList;
    final members = conversationInfo?.usersWithInfo;
    if (!identical(list, _seenAnchorsFor) ||
        list.length != _seenAnchorsLength ||
        !identical(members, _seenAnchorsMembers)) {
      // Account id -> entity id, for seeners recorded the old way.
      final entityOfAccount = <String, String>{
        for (final member
            in conversationInfo?.usersWithInfo ?? const <UsersContactPreview>[])
          if (member.accountId != null) member.accountId!: member.entityID
      };
      _seenAnchors = seenFaceAnchors(
        list,
        [
          userAuth.user.entityId,
          userAuth.user.personalEntityId ?? "",
          userAuth.user.id,
        ],
        canonical: (id) => entityOfAccount[id] ?? id,
      );
      _seenAnchorsFor = list;
      _seenAnchorsLength = list.length;
      _seenAnchorsMembers = members;
    }
    return _seenAnchors;
  }

  /// What sits under a message to say who has seen it.
  ///
  /// A group or channel: the faces of everyone whose newest seen message is
  /// this one - every seener but you, the sender included - on every message
  /// that has any, and they slide down as people read further. A DM keeps its "Seen" under the newest message once the
  /// other person has seen it, as before.
  Widget _seenRow(MessageContent item, int index, UserAuth userAuth) {
    if (item.messageType == "notif") return const SizedBox.shrink();

    if (_conversationType != "single") {
      final ids = _currentSeenAnchors(userAuth)[item.messageID];
      if (ids == null) return const SizedBox.shrink();
      // Everyone who has seen it gets a face - a seener missing from the
      // member list (left since, or a list that has not loaded yet) is drawn
      // from initials rather than dropped.
      final faces = <SeenFace>[
        for (final id in ids)
          () {
            final member = _resolveSenderMember(id);
            return SeenFace(
              entityId: id,
              name: member?.displayName ?? _resolveSenderName(id),
              src: member != null && member.profile != "none"
                  ? member.profile
                  : null,
              kind: member?.entityType,
            );
          }()
      ];
      return SeenFacesRow(
          messageId: item.messageID, faces: faces, tracker: _seenFaceTracker);
    }

    final info = conversationInfo;
    if (info == null ||
        index - pendingMessagesList.length != 0 ||
        item.seeners.length != info.users.length) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 2, left: 7, right: 7),
      child: SizedBox(
        width: double.infinity,
        child: Text(
          "Seen",
          textAlign: item.sender == userAuth.user.entityId
              ? TextAlign.end
              : TextAlign.start,
          style: TextStyle(
            fontSize: CLType.caption,
            color: Color(0xFF565656),
          ),
        ),
      ),
    );
  }

  /// Returns whether messages actually loaded - used by _startLoading to
  /// tell "failed" apart from "still in flight" so a failure on the first
  /// call surfaces an error instead of leaving the screen spinning forever
  /// with no explanation (the exact bug already found and fixed once for
  /// getConversationSetupRequest - this closes the same gap here, since a
  /// thrown/malformed response previously left isInitialized stuck false
  /// with nothing catching it).
  Future<bool> initConversationProcess(
      String conversationID, int rangeProp) async {
    try {
      EncodedResponse? initConversationResponse = await ConversationsApi()
          .initConversationRequest(conversationID, rangeProp);
      if (initConversationResponse == null) return false;

      Map<String, dynamic>? decodedInitConversation =
          JwtCodec.decode(initConversationResponse.result);

      final rawMessages = decodedInitConversation?["messages"];
      if (rawMessages is! List) return false;

      List<MessageContent> messageContentList = rawMessages
          .whereType<Map>()
          .map((message) =>
              MessageContent.fromJson(Map<String, dynamic>.from(message)))
          .toList();

      if (mounted) {
        setState(() {
          conversationContentList = messageContentList;
          combinedPendingAndMessagesList = [
            ...messageContentList,
            ...pendingMessagesList
          ];
          isInitialized = true;
          totalMessages = _intValue(decodedInitConversation?["total"]);
        });
      }
      return true;
    } catch (e, stack) {
      if (kDebugMode) {
        print("ERROR parsing conversation messages");
        print(e);
        print(stack);
      }
      return false;
    }
  }

  int _intValue(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  Future<void> getConversationInfoProcess(
      String conversationID, String conversationType) async {
    EncodedResponse? getConversationInfoResponse = await ConversationsApi()
        .getConversationInfoRequest(conversationID, conversationType);

    if (getConversationInfoResponse != null) {
      Map<String, dynamic>? decodedGetConversationInfo =
          JwtCodec.decode(getConversationInfoResponse.result);

      // Confirmed by hitting the endpoint directly: a normally-populated
      // response really is double-wrapped - createJWT({data:
      // flattenedResults}) decodes to {data: {data: {...actual fields...}}}.
      // A previous "fix" here dropped to single-level ["data"] access based
      // only on the degenerate formatConnectionData([]) => {} edge case,
      // where the extra ["data"] read as null - but that same shallow read
      // was silently wrong for every normal response, since {data: {...}}
      // only has one key ("data") and nothing else, so every real field
      // (contactID, usersWithInfo, users, ...) always came back missing.
      // Self-detect instead of hardcoding either shape: if the first level
      // has its own nested "data" map, unwrap once more; otherwise use it
      // as-is (covers the {} degenerate case, which has no "data" key to
      // unwrap and must be used directly).
      dynamic level1 = decodedGetConversationInfo?["data"];
      dynamic rawGetConversationInfo =
          (level1 is Map && level1["data"] is Map) ? level1["data"] : level1;
      if (rawGetConversationInfo is! Map) return;

      if (kDebugMode) {
        print("[getConversationInfoProcess] raw usersWithInfo="
            "${rawGetConversationInfo["usersWithInfo"]}");
      }

      ConversationInfoModel conversationInfoFinal =
          ConversationInfoModel.fromJson(
              Map<String, dynamic>.from(rawGetConversationInfo));

      if (mounted) {
        setState(() {
          conversationInfo = conversationInfoFinal;
        });
      }

      // if (kDebugMode) {
      //   // print(rawContactsList);
      //   print(rawGetConversationInfo);
      // }
    }
  }

  /// Wraps a confirmed message's bubble with viewport-visibility tracking,
  /// matching webapp's ConversationV2.tsx exactly: each message that
  /// becomes visible and isn't already in its own `seeners` gets queued,
  /// and a 500ms debounce (reset on every new addition) is what actually
  /// fires the seen-messages call - not a one-shot call on conversation
  /// open, and not the SSE "messages_list" refetch (see _startLoading's
  /// comment on why that path was racy). This is the ONLY thing that marks
  /// messages seen now, same as webapp - there is no separate initial-load
  /// call to coexist with; messages visible right after the conversation
  /// opens (scrolled to wherever it lands) get caught by this the same way
  /// newly-arrived ones do once they're actually on screen.
  Widget _seenTrackedMessage(MessageContent content, Widget child) {
    // Already seen by me -> no visibility tracking needed. Returning the child
    // bare avoids keeping a live VisibilityDetector (layer + global scheduler
    // overhead) on every already-read message while scrolling long history;
    // only genuinely-unread messages get one. The callback below already
    // no-ops once I'm in seeners, so this just removes the wasted work.
    if (content.seeners.contains(_myAccountId)) return child;
    return VisibilityDetector(
      key: ValueKey('seen-${content.messageID}'),
      onVisibilityChanged: (info) {
        if (info.visibleFraction < 0.5) return;
        if (content.seeners.contains(_myAccountId)) return;
        _queueMessageSeen(content.messageID);
      },
      child: child,
    );
  }

  /// Add-only, dedupe-by-skip (not move-to-front like webapp's version -
  /// VisibilityDetector's callback fires more chattily than a hook that
  /// only reacts to a clean in/out transition, so re-queuing something
  /// already pending would keep resetting the timer indefinitely during a
  /// slow scroll). Resets the same 500ms debounce webapp uses on every
  /// genuinely new addition.
  void _queueMessageSeen(String messageID) {
    if (_unreadMessageIds.contains(messageID)) return;
    // Plain mutation, NOT setState: _unreadMessageIds is only read by
    // _flushSeenMessages (to POST seen receipts), never in build(). It used to
    // setState here, so every unread message that scrolled into view - a burst
    // of them right on open, and again while scrolling unread history -
    // triggered a full rebuild of the entire conversation (all the large
    // message rows) for nothing renderable. The 500ms debounce below is what
    // actually drives the flush; the visibility callback only needs to record.
    _unreadMessageIds = [messageID, ..._unreadMessageIds];
    _seenDebounceTimer?.cancel();
    _seenDebounceTimer =
        Timer(const Duration(milliseconds: 500), _flushSeenMessages);
  }

  Future<void> _flushSeenMessages() async {
    if (_unreadMessageIds.isEmpty || conversationInfo == null) return;
    final ids = List<String>.from(_unreadMessageIds);
    final seen = await ConversationsApi().seenNewMessagesRequest(
        ISeenNewMessagesRequest(widget.conversationId, range,
            conversationInfo!.users.map((user) => user.entityID).toList(), ids),
        range);
    if (!mounted || seen == null) return;
    // Not setState - _unreadMessageIds isn't rendered (see _queueMessageSeen).
    // The seen labels on the messages themselves refresh via the server's
    // "messages_list" SSE echo, not from this list.
    _unreadMessageIds =
        _unreadMessageIds.where((id) => !seen.contains(id)).toList();
  }

  // --- Thread rows: identity, slide-in, the unread divider -----------------

  /// Where reading stopped when this visit opened the thread - see
  /// utils/unread_divider.dart. Recorded from the first load on.
  final UnreadVisit _unreadVisit = UnreadVisit();
  UnreadDivider? _unreadDivider;

  /// Every row key this screen has drawn. A row whose key is not in here yet
  /// is new; the new ones at the BOTTOM, while the reader is there, slide in
  /// (ThreadEntry). [_slideInKeys] holds those until the frame that builds
  /// them is over.
  final Set<String> _knownRowKeys = {};
  bool _rowsPrimed = false;
  Set<String> _slideInKeys = {};

  /// Row keys by position in [combinedPendingAndMessagesList], and list
  /// indexes (reversed) by key, for findChildIndexCallback.
  List<String> _rowKeys = const [];
  Map<String, int> _rowIndexByKey = const {};

  /// A row's identity, stable across the pending -> sent swap. A sent message
  /// carries the pendingID it was sent under, so it takes over its pending's
  /// row - which is left with nothing to draw, under its own "settled" key -
  /// and the row only changes height, instead of one vanishing and another
  /// arriving.
  String _rowKeyOf(Object? item) {
    if (item is PendingMessages) {
      final settled = conversationContentList
          .any((message) => message.pendingID == item.pendingID);
      return settled ? "settled:${item.pendingID}" : "p:${item.pendingID}";
    }
    if (item is MessageContent) {
      final pendingID = item.pendingID ?? "";
      return pendingID.isNotEmpty ? "p:$pendingID" : "m:${item.messageID}";
    }
    return "x:${item.hashCode}";
  }

  Set<String> _selfIdsOf(UserAuth userAuth) => {
        userAuth.user.entityId,
        userAuth.user.personalEntityId ?? "",
        userAuth.user.id,
      }..remove("");

  /// Once per build, before the list: row keys, which rows are new at the
  /// bottom, and the unread divider.
  void _prepareThreadRows(UserAuth userAuth) {
    final list = combinedPendingAndMessagesList;
    final keys = List<String>.filled(list.length, "");
    final byKey = <String, int>{};
    for (var position = list.length - 1; position >= 0; position--) {
      var key = _rowKeyOf(list[position]);
      // Two rows claiming one key (a server echo with a reused pendingID)
      // would hand both to one element. The older one falls back.
      if (byKey.containsKey(key)) {
        final item = list[position];
        key = item is MessageContent
            ? "m:${item.messageID}"
            : "dup:$key:$position";
      }
      keys[position] = key;
      byKey[key] = list.length - 1 - position;
    }

    // New at the bottom: everything newer than the newest row already drawn.
    // Not on the first load, and not for older pages coming in at the top.
    final following = !_scrollController.hasClients ||
        _scrollController.position.pixels <= 100;
    final arrived = <String>{};
    if (_rowsPrimed) {
      for (var position = list.length - 1; position >= 0; position--) {
        final key = keys[position];
        if (_knownRowKeys.contains(key)) break;
        if (!key.startsWith("settled:")) arrived.add(key);
      }
    }
    if (isInitialized) _rowsPrimed = true;
    _knownRowKeys.addAll(keys);
    _rowKeys = keys;
    _rowIndexByKey = byKey;

    if (arrived.isNotEmpty && following) {
      _slideInKeys = {..._slideInKeys, ...arrived};
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _slideInKeys = {};
        // A little way up when it arrived: come down to it, as the webapp
        // does inside the same 100px.
        if (mounted &&
            _scrollController.hasClients &&
            _scrollController.position.pixels > 0) {
          _scrollController.animateTo(0,
              duration: kThreadEntryDuration, curve: Curves.easeOutCubic);
        }
      });
    }

    if (isInitialized) {
      final newestFirst = conversationContentList.reversed;
      recordFirstSight(newestFirst, _unreadVisit, _selfIdsOf(userAuth));
      _unreadDivider =
          unreadDividerOf(newestFirst, _unreadVisit, range < totalMessages);
    }
  }

  int? _threadChildIndex(Key key) =>
      key is ValueKey<String> ? _rowIndexByKey[key.value] : null;

  /// Whether the unread divider sits right above [item].
  bool _dividerAbove(Object? item) =>
      item is MessageContent &&
      _unreadDivider != null &&
      item.messageID == _unreadDivider!.messageID;

  /// One list row, keyed and wrapped for its entrance - and with the unread
  /// divider over it when it is the oldest unread message.
  Widget _threadRow(int index, Widget row) {
    final list = combinedPendingAndMessagesList;
    final position = list.length - 1 - index;
    if (position < 0 || position >= list.length) return row;
    final key = position < _rowKeys.length
        ? _rowKeys[position]
        : _rowKeyOf(list[position]);
    final divider = _unreadDivider;
    return ThreadEntry(
      key: ValueKey<String>(key),
      animateIn: _slideInKeys.contains(key),
      child: _dividerAbove(list[position]) && divider != null
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                UnreadDividerLine(label: unreadDividerLabel(divider.count)),
                row,
              ],
            )
          : row,
    );
  }

  /// "replied to X" and the quote over a reply that is still sending - the
  /// same label and quote its sent copy carries (MessageContentWidget), so
  /// the row only eases a few pixels when that copy replaces it. Null when it
  /// is not a reply, or the quoted message is not in the loaded thread.
  Widget? _pendingReplyHeader(PendingMessages pending) {
    if (pending.replyingTo.isEmpty) return null;
    MessageContent? target;
    for (final message in conversationContentList) {
      if (message.messageID == pending.replyingTo) {
        target = message;
        break;
      }
    }
    if (target == null) return null;

    final p = cl(context);
    final quotedMine =
        _selfIdsOf(appStore.state.userAuth).contains(target.sender);
    // A message with no text of its own - a post sent with no note, a moment
    // or thought reply - is quoted as the card it carried.
    final card = target.messageType == "post"
        ? target.sentPost
        : (target.messageType == "text" &&
                target.content.toString().trim().isEmpty &&
                target.replyedtarget != null &&
                !target.replyedtarget!.isMessage)
            ? target.replyedtarget
            : null;

    Widget bubble(Widget child) => Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 270),
                child: Container(
                  decoration: BoxDecoration(
                      color: quotedMine ? CLAccent.of(context) : p.border2,
                      borderRadius: BorderRadius.circular(10)),
                  padding: const EdgeInsets.only(
                      top: 10, bottom: 10, left: 7, right: 7),
                  child: child,
                ),
              ),
            ),
            const SizedBox(width: 5),
          ],
        );

    final Widget quote;
    if (card != null) {
      quote = ReplyTargetCard(target: card, alignEnd: true);
    } else if (target.messageType == 'event') {
      quote = EventMessageQuote(target.eventReplySummary, alignEnd: true);
    } else if (target.isDeleted == true) {
      quote = Opacity(
        opacity: 0.6,
        child: bubble(Text("Message deleted",
            style: TextStyle(
                fontSize: CLType.title,
                fontStyle: FontStyle.italic,
                color: quotedMine ? Colors.white : p.text2))),
      );
    } else if (target.messageType == "text") {
      quote = Opacity(
        opacity: 0.6,
        child: bubble(buildFormattedMessage(
          source: target.content,
          members: _mentionHighlightMembers,
          commands: _commandNames,
          style: MessageFormatStyle(
            base: TextStyle(
                fontSize: CLType.title,
                color: quotedMine ? Colors.white : p.text),
            mentionColor: quotedMine ? Colors.white : CLAccent.textOf(context),
          ),
        )),
      );
    } else {
      // Media and files: what it was, in the quote's own bubble.
      quote = Opacity(
        opacity: 0.6,
        child: bubble(Text(
          messageReplyIdentifier(target.messageType, target.content),
          style: TextStyle(
              fontSize: CLType.title,
              color: quotedMine ? Colors.white : p.text),
        )),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 7, right: 7, bottom: 7),
          child: Text(
            "replied to ${_resolveSenderName(target.sender)}",
            style: TextStyle(
                fontSize: CLType.caption,
                color: p.text2,
                fontWeight: FontWeight.bold),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        quote,
      ],
    );
  }

  /// Active "@..." suggestions, if any.
  ///
  /// A ValueNotifier, NOT setState: the onChanged handler below is explicit
  /// that a keystroke must not rebuild the conversation tree - that was the
  /// typing lag. Only the overlay listens, so only the overlay rebuilds.
  final ValueNotifier<List<UsersContactPreview>> _mentionSuggestions =
      ValueNotifier<List<UsersContactPreview>>(const []);

  /// Where the in-progress "@query" starts, so insertMention can replace it.
  int _mentionStart = -1;

  /// Recompute suggestions from the text before the cursor. Called on every
  /// keystroke, so it does no work beyond a regex when there is no "@".
  void _refreshMentionSuggestions(String value) {
    final cursor = _controller.selection.baseOffset;
    final active =
        activeMentionQuery(value, cursor < 0 ? value.length : cursor);

    if (active == null) {
      _mentionStart = -1;
      if (_mentionSuggestions.value.isNotEmpty) {
        _mentionSuggestions.value = const [];
      }
      return;
    }

    _mentionStart = active.start;
    _mentionSuggestions.value =
        mentionSuggestions(_mentionMembers, active.query);
  }

  /// Replace the "@query" with the picked handle and close the list.
  void _applyMention(UsersContactPreview member) {
    if (_mentionStart < 0) return;
    final cursor = _controller.selection.baseOffset;
    final result = insertMention(_controller.text, _mentionStart,
        cursor < 0 ? _controller.text.length : cursor, member);

    _controller.value = TextEditingValue(
      text: result.text,
      selection: TextSelection.collapsed(offset: result.cursor),
    );
    messageValue = result.text;
    _mentionStart = -1;
    _mentionSuggestions.value = const [];
  }

  /// The conversation's command menu, fetched once on open.
  ///
  /// Fetched rather than derived: unlike a mention, a command is a row the
  /// client has never seen. Empty until it lands, and empty forever if the
  /// request fails - which simply means commands must be typed in full, the
  /// way they worked before this menu existed.
  List<ChatCommand> _commandMenu = const [];

  /// Just the names, kept as a Set: every message bubble asks whether its
  /// leading token is one of these, and rebuilding the set per bubble would be
  /// one allocation per message per rebuild.
  Set<String> _commandNames = const {};

  /// Active "/..." suggestions. A ValueNotifier for the same reason the
  /// mention one is: a keystroke must not rebuild the conversation tree.
  final ValueNotifier<List<ChatCommand>> _commandSuggestions =
      ValueNotifier<List<ChatCommand>>(const []);

  /// Where the in-progress "/query" starts, so insertCommand can replace it.
  int _commandStart = -1;

  /// Load the menu for this conversation.
  ///
  /// Once per open. The membership it is derived from can change while the
  /// conversation is on screen, but a bot joining or leaving mid-conversation
  /// is rare enough that re-fetching per keystroke would be a request per
  /// keystroke to fix it - and a stale entry fails safely, because the server
  /// resolves the command again when it is actually sent.
  Future<void> _loadCommandMenu() async {
    final menu = await ConversationsApi()
        .getConversationCommandsRequest(widget.conversationId);
    if (!mounted) return;
    _commandMenu = menu;
    _commandNames = menu.map((command) => command.name.toLowerCase()).toSet();
    // Only now do existing messages gain their highlight, so a rebuild is
    // needed - the menu arrives after the thread has already been drawn.
    if (_commandNames.isNotEmpty) setState(() {});
  }

  /// Recompute suggestions from the text before the cursor. Does no work
  /// beyond a regex when the message does not start with a slash.
  void _refreshCommandSuggestions(String value) {
    if (_commandMenu.isEmpty) return;

    final cursor = _controller.selection.baseOffset;
    final active =
        activeCommandQuery(value, cursor < 0 ? value.length : cursor);

    if (active == null) {
      _commandStart = -1;
      if (_commandSuggestions.value.isNotEmpty) {
        _commandSuggestions.value = const [];
      }
      return;
    }

    _commandStart = active.start;
    _commandSuggestions.value = commandSuggestions(_commandMenu, active.query);
  }

  /// Replace the "/query" with the picked command and close the list.
  void _applyCommand(ChatCommand command) {
    if (_commandStart < 0) return;
    final cursor = _controller.selection.baseOffset;
    final result = insertCommand(_controller.text, _commandStart,
        cursor < 0 ? _controller.text.length : cursor, command);

    _controller.value = TextEditingValue(
      text: result.text,
      selection: TextSelection.collapsed(offset: result.cursor),
    );
    messageValue = result.text;
    _commandStart = -1;
    _commandSuggestions.value = const [];
  }

  /// Suggestion list shown above the composer while a "/..." is in progress.
  Widget _commandSuggestionList(CLPalette p) {
    return ValueListenableBuilder<List<ChatCommand>>(
      valueListenable: _commandSuggestions,
      builder: (context, suggestions, _) {
        if (suggestions.isEmpty) return const SizedBox.shrink();
        return Container(
          margin: const EdgeInsets.fromLTRB(8, 0, 8, 6),
          constraints: const BoxConstraints(maxHeight: 190),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: p.border),
          ),
          child: ListView.builder(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            itemCount: suggestions.length,
            itemBuilder: (context, index) {
              final command = suggestions[index];
              return ListTile(
                dense: true,
                // VERTICAL only. The two menus are one component as far as
                // anybody typing is concerned - you go from "@" to "/" without
                // the list changing shape - and a command row is a single line
                // of text that sat in a pool of its own padding.
                //
                // Horizontal density is left alone and the inset is set
                // explicitly below: squeezing it here pulled the TRAILING
                // badges hard against the panel's border, because a negative
                // horizontal density eats the ListTile's own side padding.
                visualDensity: const VisualDensity(vertical: -4),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                // No leading icon. The web list has none either, and the
                // owner already sits on the right of every row - a glyph that
                // only repeats "System" or "a bot" is one more thing to read
                // in a menu you are skimming.
                title: Text(command.insert,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.text, fontSize: CLType.bodySm)),
                subtitle: Text(
                    command.description.isNotEmpty
                        ? command.description
                        : command.ownerLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.text3, fontSize: CLType.caption)),
                // Who owns it, so two bots sharing a name are told apart at a
                // glance rather than only by the ":handle" in the title.
                trailing: Text(command.ownerLabel,
                    style: TextStyle(color: p.text3, fontSize: CLType.caption)),
                onTap: () => _applyCommand(command),
              );
            },
          ),
        );
      },
    );
  }

  /// Suggestion list shown above the composer while an "@..." is in progress.
  ///
  /// Rebuilt by its own ValueListenableBuilder, never by setState, so typing
  /// does not touch the message list.
  Widget _mentionSuggestionList(CLPalette p) {
    return ValueListenableBuilder<List<UsersContactPreview>>(
      valueListenable: _mentionSuggestions,
      builder: (context, suggestions, _) {
        if (suggestions.isEmpty) return const SizedBox.shrink();
        return Container(
          margin: const EdgeInsets.fromLTRB(8, 0, 8, 6),
          // Capped and scrollable so a long member list cannot push the input
          // bar off screen.
          constraints: const BoxConstraints(maxHeight: 190),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: p.border),
          ),
          child: ListView.builder(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            itemCount: suggestions.length,
            itemBuilder: (context, index) {
              final member = suggestions[index];
              return ListTile(
                dense: true,
                // VERTICAL only. The two menus are one component as far as
                // anybody typing is concerned - you go from "@" to "/" without
                // the list changing shape - and a command row is a single line
                // of text that sat in a pool of its own padding.
                //
                // Horizontal density is left alone and the inset is set
                // explicitly below: squeezing it here pulled the TRAILING
                // badges hard against the panel's border, because a negative
                // horizontal density eats the ListTile's own side padding.
                visualDensity: const VisualDensity(vertical: -4),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                leading: CLAvatar(
                  id: member.entityID,
                  entityId: member.entityID,
                  name: mentionFullNameFor(member),
                  src: member.profile != "none" ? member.profile : null,
                  size: 28,
                  kind: member.entityType,
                ),
                // BESIDE THE NAME, not in `trailing`.
                //
                // Trailing pins a widget to the far right of the row, which
                // left the badges floating against the panel edge with a gap
                // of whitespace between them and the name they qualify. They
                // describe the NAME - this is verified, this one is a page -
                // so they belong next to it, which is where the web list puts
                // them.
                //
                // Order matches the web: verified first because it qualifies
                // the name, then what kind of entity this is. A page and a bot
                // are both things you can @mention and neither is a person,
                // which is exactly what somebody picking from this list needs
                // to know.
                title: Row(
                  children: [
                    // Flexible, so a long name ellipsises rather than pushing
                    // the badges out of the row.
                    Flexible(
                      child: Text(mentionFullNameFor(member),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: p.text, fontSize: CLType.bodySm)),
                    ),
                    if (member.isVerified == true)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Tooltip(
                          message: 'Verified',
                          child: Icon(Icons.verified,
                              size: 14, color: CLAccent.of(context)),
                        ),
                      ),
                    if (member.isPage)
                      Padding(
                        // Spaced, not stacked: two badges touching read as one
                        // smudged glyph at 14px.
                        padding: const EdgeInsets.only(left: 4),
                        child: Tooltip(
                          message: 'Page',
                          child: Icon(Icons.flag, size: 14, color: p.text3),
                        ),
                      ),
                    if (member.isBot)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Tooltip(
                          message: 'Bot',
                          child:
                              Icon(Icons.smart_toy, size: 14, color: p.text3),
                        ),
                      ),
                  ],
                ),
                subtitle: Text("@${mentionLabelFor(member)}",
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.text3, fontSize: CLType.caption)),
                onTap: () => _applyMention(member),
              );
            },
          ),
        );
      },
    );
  }

  /// Participants whose @handle highlights when it appears in a message -
  /// everyone, INCLUDING you. Being mentioned yourself is the case that most
  /// needs to stand out, and passing [_mentionMembers] here (which drops you,
  /// correctly, for the composer) meant your own name was the only handle in
  /// the conversation that never highlighted.
  List<UsersContactPreview> get _mentionHighlightMembers {
    final info = conversationInfo;
    if (info == null) return const [];
    return mentionHighlightMembers(info.usersWithInfo);
  }

  /// Participants the composer can OFFER to mention - everyone but you,
  /// deduped, and capped at one for a DM. Empty until the conversation info
  /// loads, which simply means nothing is suggested yet.
  List<UsersContactPreview> get _mentionMembers {
    final info = conversationInfo;
    if (info == null) return const [];
    return mentionableMembers(
      info.usersWithInfo,
      currentEntityId:
          StoreProvider.of<AppState>(context).state.userAuth.user.entityId,
      conversationType: _conversationType,
    );
  }

  Future<void> postReplyAssistProcess(
      String conversationID, String messageID) async {
    // v2 takes the ANCHOR message and lets the server build the surrounding
    // window. No anchor means nothing to generate from.
    if (messageID.isEmpty) return;
    MessageBasedResponse? postReplyAssistResponse = await ConversationsApi()
        .postReplyAssistRequest(conversationID, messageID);

    if (postReplyAssistResponse != null) {
      _controller.text = postReplyAssistResponse.message;
      setState(() {
        messageValue = postReplyAssistResponse.message;
      });
      if (kDebugMode) {
        // print(rawContactsList);
        print(postReplyAssistResponse.message);
      }
    }
  }

  Future<void> isTypingProcess(IisTypingRequest payload) async {
    if (mounted) {
      setState(() {
        isSeenMessageInitialized = true;
      });
    }

    EncodedResponse? postIsTypingResponse =
        await ConversationsApi().isTypingRequest(payload);

    if (postIsTypingResponse != null) {
      if (kDebugMode) {
        // print(rawContactsList);
        print(postIsTypingResponse);
      }
    }
  }

  void isTypingTimeout(String conversationID, List<String> receivers) {
    if (!isTyping) {
      setState(() {
        isTyping = true;
        isTypingTimedOut = true;
      });
      isTypingProcess(IisTypingRequest(conversationID, receivers));
      Future.delayed(Duration(milliseconds: 5000), () {
        setState(() {
          isTyping = false;
          isTypingTimedOut = false;
        });
      });
    }
  }

  String messageReplyIdentifier(String messageTypeProp, String contentProp) {
    if (messageTypeProp == "text") {
      // Stripped of block markup: the composer's quote is two clipped lines,
      // where a heading's "###" or a code fence reads as debris. Same split
      // webapp makes between MessageContent and messagePreviewText.
      return messagePreviewText(contentProp);
    } else if (messageTypeProp == "image") {
      return "a photo";
    } else if (messageTypeProp.contains("video")) {
      return "a video";
    } else if (messageTypeProp.contains("audio")) {
      return "an audio";
    } else {
      return "a file";
    }
  }

  void sendMessageProcess(
      String userID,
      String conversationID,
      List<String> receivers,
      String messageType,
      String conversationType,
      String contentValue,
      bool isReplyingProp,
      String replyingToProp) async {
    String pendingID =
        "${userID}_${conversationID}_${pendingMessagesList.length + 1}_${ContentValidator().generateRandomNumber(10)}";

    ContentValidator().printer(pendingID);
    ContentValidator().printer(contentValue);

    setState(() {
      messageValue = "";
      isReplying = IsReplying(false, "");
      _controller.clear();
    });

    if (contentValue.trim() != "") {
      List<PendingMessages> newPendingMessagesList = [...pendingMessagesList];
      newPendingMessagesList.add(PendingMessages(
          conversationID, pendingID, contentValue, "text",
          replyingTo: isReplyingProp ? replyingToProp : ""));

      ContentValidator().printer(contentValue.trim());
      // ContentValidator().printer(receivers);

      if (mounted) {
        setState(() {
          pendingMessagesList = newPendingMessagesList;
          combinedPendingAndMessagesList = [
            ...conversationContentList,
            ...newPendingMessagesList
          ];
        });
      }

      EncodedResponse? sendMessageResponse = await ConversationsApi()
          .sendMessageRequest(ISendMessagePayload(
              conversationID,
              pendingID,
              receivers,
              contentValue,
              isReplyingProp,
              replyingToProp,
              messageType,
              conversationType));

      if (sendMessageResponse != null) {
        if (kDebugMode) {
          // print(rawContactsList);
          print(sendMessageResponse);
        }
      }
    }
  }

  /// Shared by the image picker, file picker, and voice recorder below -
  /// matches webapp's SendFilesRequest exactly (see ConversationsApi
  /// .sendFilesRequest's doc comment): one multipart POST that both
  /// uploads and creates the message(s), with an optimistic pending entry
  /// per file added locally first (same pendingID-reconciliation pattern
  /// combinedPendingAndMessagesList already uses for text messages - no
  /// extra bookkeeping needed here for that part).
  Future<void> sendFilesProcess(
      String userID,
      String conversationID,
      String conversationType,
      List<({String path, String messageType})> files,
      bool isReplyingProp,
      String replyingToProp,
      {bool voiceNote = false}) async {
    if (files.isEmpty) return;

    setState(() {
      isReplying = IsReplying(false, "");
    });

    final pendingIDs = <String>[];
    final newPendingMessagesList = [...pendingMessagesList];
    for (var i = 0; i < files.length; i++) {
      final pendingID =
          "${userID}_${conversationID}_${pendingMessagesList.length + i + 1}_${ContentValidator().generateRandomNumber(10)}";
      pendingIDs.add(pendingID);
      newPendingMessagesList.add(PendingMessages(
          conversationID, pendingID, files[i].path, files[i].messageType,
          replyingTo: isReplyingProp ? replyingToProp : ""));
    }

    if (mounted) {
      setState(() {
        pendingMessagesList = newPendingMessagesList;
        combinedPendingAndMessagesList = [
          ...conversationContentList,
          ...newPendingMessagesList
        ];
      });
    }

    await ConversationsApi().sendFilesRequest(
      conversationID: conversationID,
      isReply: isReplyingProp,
      replyingTo: replyingToProp,
      conversationType: conversationType,
      pendingIDs: pendingIDs,
      filePaths: files.map((f) => f.path).toList(),
      voiceNote: voiceNote,
    );
  }

  void _attachmentTooLarge([UploadFeature feature = UploadFeature.message]) {
    if (!mounted) return;
    CLAlerts.show(
        "Cannot upload files greater than ${UploadLimits.of(feature).label}",
        type: CLAlertType.warning);
  }

  /// Stages picked images for review instead of sending immediately -
  /// pickMultiImage matches webapp's picker resolving to File[] (multiple
  /// selection, not one-at-a-time). Oversized picks are dropped from the
  /// batch (matches webapp's addFilesToComposer, which silently filters
  /// rather than blocking the whole selection over one bad file).
  Future<void> _pickImages() async {
    final picked = await ImagePicker().pickMultiImage(imageQuality: 85);
    if (picked.isEmpty || !mounted) return;
    var droppedAny = false;
    final accepted = <({String path, String messageType})>[];
    for (final file in picked) {
      if (await File(file.path).length() >
          UploadLimits.of(UploadFeature.message).maxBytes) {
        droppedAny = true;
        continue;
      }
      accepted.add((path: file.path, messageType: "image"));
    }
    if (!mounted) return;
    if (droppedAny) _attachmentTooLarge();
    if (accepted.isEmpty) return;
    setState(() => _stagedFiles = [..._stagedFiles, ...accepted]);
  }

  /// Same staging as _pickImages, any file type, multi-select - the real
  /// messageType (mimetype) is resolved server-side from each multipart
  /// part's content-type header once uploaded (matches webapp - the
  /// server never trusts a client-supplied type). The type here is only
  /// for the previews until then (_previewTypeOf): the upload sends just
  /// the files.
  Future<void> _pickFiles() async {
    final result = await FilePicker.pickFiles(allowMultiple: true);
    final files = result?.files ?? [];
    if (files.isEmpty || !mounted) return;
    var droppedAny = false;
    final accepted = <({String path, String messageType})>[];
    for (final file in files) {
      final path = file.path;
      if (path == null) continue;
      if (await File(path).length() >
          UploadLimits.of(UploadFeature.message).maxBytes) {
        droppedAny = true;
        continue;
      }
      accepted.add((path: path, messageType: _previewTypeOf(file.name)));
    }
    if (!mounted) return;
    if (droppedAny) _attachmentTooLarge();
    if (accepted.isEmpty) return;
    setState(() => _stagedFiles = [..._stagedFiles, ...accepted]);
  }

  /// What a picked file is, for its previews - the staged chip and the
  /// sending bubble - until the server's own type arrives with the sent
  /// message: a photo shows as a photo, a video as a video, the rest as a
  /// file card. Guessed from its name, which is all a picked file offers.
  /// (HEIC stays a file card: not every phone can draw it.)
  static String _previewTypeOf(String name) {
    final type = mimeTypeForFileName(name);
    if (type.startsWith("video/")) return type;
    if (type.startsWith("image/") && type != "image/heic") return "image";
    return "file";
  }

  void _removeStagedFile(int index) {
    setState(() {
      _stagedFiles = [..._stagedFiles]..removeAt(index);
    });
  }

  /// One thumbnail (image, or a video's first frame) or file-icon chip in
  /// the pre-send preview strip, with a tap-to-remove "x" badge.
  Widget _stagedAttachmentChip(int index) {
    final file = _stagedFiles[index];
    final isImage = file.messageType == "image";
    final isVideo = file.messageType.startsWith("video");
    return Padding(
      padding: const EdgeInsets.only(left: 6, top: 8, bottom: 8),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 60,
            height: 60,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: Color(0xffe4e4e4),
              borderRadius: BorderRadius.circular(8),
            ),
            child: isImage
                ? CLNetworkImage(
                    src: file.path,
                    isLocal: true,
                    width: 60,
                    height: 60,
                    fit: BoxFit.cover)
                : isVideo
                    ? Stack(
                        fit: StackFit.expand,
                        children: [
                          VideoFirstFrame(
                            source: file.path,
                            isLocalFile: true,
                            showPlayBadge: false,
                          ),
                          Center(
                            child: Icon(Icons.play_circle_fill,
                                size: 24,
                                color: Colors.white.withValues(alpha: 0.9)),
                          ),
                        ],
                      )
                    : Center(
                        child: Icon(Icons.insert_drive_file_outlined,
                            color: Color(0xFF565656), size: 26),
                      ),
          ),
          Positioned(
            top: -6,
            right: -6,
            child: GestureDetector(
              onTap: () => _removeStagedFile(index),
              child: Container(
                width: 22,
                height: 22,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                    shape: BoxShape.circle, color: Colors.black87),
                child: Icon(Icons.close, size: 14, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Diverges from webapp's exact voice-message UI on one point: webapp's
  /// stop button has no cancel step, but the user explicitly asked for a
  /// cancel affordance here, so recording now exposes a separate
  /// stop-and-send vs. cancel action instead of a single toggle.
  Future<void> _startVoiceRecording() async {
    if (!await _voiceRecorder.hasPermission()) {
      if (!mounted) return;
      CLAlerts.show("Microphone access is required to send a voice message",
          type: CLAlertType.warning);
      return;
    }
    final dir = await getTemporaryDirectory();
    final path =
        '${dir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
    await _voiceRecorder.start(const RecordConfig(encoder: AudioEncoder.aacLc),
        path: path);
    if (!mounted) return;
    setState(() => _isRecordingVoice = true);
  }

  Future<void> _stopAndSendVoiceRecording(_ConvoVm state) async {
    final path = await _voiceRecorder.stop();
    if (!mounted) return;
    setState(() => _isRecordingVoice = false);
    if (path == null || conversationInfo == null) return;
    if (await File(path).length() >
        UploadLimits.of(UploadFeature.voiceNote).maxBytes) {
      _attachmentTooLarge(UploadFeature.voiceNote);
      return;
    }
    await sendFilesProcess(
      state.userAuth.user.entityId,
      widget.conversationId,
      conversationInfo?.type as String,
      [(path: path, messageType: "audio/m4a")],
      isReplying.isReply,
      isReplying.replyingTo,
      voiceNote: true,
    );
  }

  /// Stops the in-progress recording and discards it - no message is sent
  /// and the partial recording file is deleted rather than left orphaned
  /// in the temp directory.
  Future<void> _cancelVoiceRecording() async {
    final path = await _voiceRecorder.stop();
    if (mounted) setState(() => _isRecordingVoice = false);
    if (path == null) return;
    final file = File(path);
    if (await file.exists()) await file.delete();
  }

  @override
  Widget build(BuildContext context) {
    return StoreConnector<AppState, _ConvoVm>(
      distinct: true,
      builder: (context, state) {
        final p = cl(context);
        // Everything below reads its accent from here, so a channel turns the
        // bubbles, ticks, reply rail and header icons gold in one move rather
        // than fifteen.
        final accent = _accentFor(p);
        _prepareThreadRows(state.userAuth);
        return CLAccent(
          color: accent,
          // The label form of the same accent. A channel's gold fills bubbles
          // well and reads poorly as text, so a mention on somebody else's
          // message uses this instead - see CLAccent.onSurface.
          onSurface: _isChannelType ? p.goldText : null,
          // Theme too, not just CLAccent. The reply bar and the AI-assist row
          // are ElevatedButtons with no explicit background, so they take
          // colorScheme.primary - which is the brand blue no matter what
          // CLAccent says. Overriding the scheme here catches every
          // theme-derived accent in the subtree in one move, rather than
          // hunting them button by button.
          child: Theme(
            data: Theme.of(context).copyWith(
              colorScheme: Theme.of(context).colorScheme.copyWith(
                    primary: accent,
                    secondary: accent,
                  ),
              elevatedButtonTheme: ElevatedButtonThemeData(
                style: ElevatedButton.styleFrom(backgroundColor: accent),
              ),
              textSelectionTheme: TextSelectionThemeData(cursorColor: accent),
              progressIndicatorTheme: ProgressIndicatorThemeData(color: accent),
            ),
            child: PopScope(
              canPop: true,
              // The message TextField below keeps focus (and the keyboard
              // open) right up until this screen is torn down. Without
              // releasing it here, the OS keyboard doesn't close with the
              // route transition - it stays up and reopens against whatever
              // the previous screen's next focusable field ends up being, even
              // though nothing there was tapped. Covers every way off this
              // screen (back button below, system back gesture/hardware back
              // button) since they all funnel through the same pop mechanics.
              onPopInvokedWithResult: (didPop, result) {
                FocusManager.instance.primaryFocus?.unfocus();
              },
              child: Scaffold(
                backgroundColor: p.bg,
                resizeToAvoidBottomInset: true,
                // top: false - the header below already hardcodes its own status-bar
                // offset (padding top: 30); only bottom needs SafeArea here, to
                // keep the message input clear of the device's gesture/nav bar.
                body: SafeArea(
                  top: false,
                  child: Center(
                    child: Container(
                      color: p.surface,
                      width: MediaQuery.of(context).size.width,
                      child: Stack(
                        children: [
                          Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Container(
                                height: 90,
                                decoration: BoxDecoration(
                                  color: p.surface,
                                  border: Border(
                                    bottom: BorderSide(
                                      width: 0.5,
                                      color: p.border,
                                    ),
                                  ),
                                ),
                                child: Padding(
                                  padding: EdgeInsets.only(
                                      top: 30, left: 5, right: 10),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      ConstrainedBox(
                                        constraints: BoxConstraints(
                                            maxWidth: 40, maxHeight: 40),
                                        child: ElevatedButton(
                                            style: ElevatedButton.styleFrom(
                                                backgroundColor:
                                                    Colors.transparent,
                                                elevation: 0,
                                                padding: EdgeInsets.only(
                                                    top: 0,
                                                    bottom: 0,
                                                    left: 0,
                                                    right: 0)),
                                            onPressed: () {
                                              context.pop();
                                            },
                                            child: Center(
                                              child: Icon(
                                                Icons
                                                    .arrow_back_ios_new_rounded,
                                                color: p.text2,
                                                size: 20,
                                              ),
                                            )),
                                      ),
                                      SizedBox(width: 2),
                                      // CLAvatar instead of a raw Image.network -
                                      // that had no clipping on the child at all
                                      // (BoxDecoration's borderRadius only paints
                                      // the container's own background, it doesn't
                                      // clip children; needed ClipOval/clipBehavior
                                      // for that), so the image rendered as an
                                      // unclipped rectangle over/around the
                                      // rounded background instead of filling a
                                      // clean circle.
                                      // conversationSetup is null until
                                      // getConversationSetupRequest resolves (see
                                      // _startLoading) - rendering CLAvatar/Text
                                      // against the empty strings _headerDisplayName/
                                      // _headerAvatarSrc fall back to in that window
                                      // showed a blank-initialed avatar and an empty
                                      // name line, which reads as broken rather than
                                      // "still loading".
                                      conversationSetup == null
                                          ? CLSkeleton(
                                              width: 40,
                                              height: 40,
                                              borderRadius:
                                                  BorderRadius.circular(20),
                                            )
                                          // Self-subscribes to just the peer's
                                          // online flag, so a presence change (any
                                          // contact) rebuilds this dot only, not
                                          // the whole conversation (presence was
                                          // removed from _ConvoVm for this reason).
                                          : StoreConnector<AppState, bool>(
                                              distinct: true,
                                              converter: (store) =>
                                                  _headerEntityId != null &&
                                                  (store
                                                          .state
                                                          .presence[
                                                              _headerEntityId]
                                                          ?.online ??
                                                      false),
                                              builder: (context, online) =>
                                                  GestureDetector(
                                                onTap: _conversationType ==
                                                        "single"
                                                    ? _openHeaderProfile
                                                    : null,
                                                // A channel has no face - it gets
                                                // its type icon, as web does.
                                                //
                                                // _isChannelType, NOT
                                                // !_showsCallButtons: that is
                                                // false while the thread is
                                                // still loading too, so every
                                                // normal conversation wore a
                                                // hash for a beat before its
                                                // avatar arrived. This branch is
                                                // already inside the
                                                // conversationSetup == null
                                                // guard above, which is the only
                                                // thing _isChannelType needs.
                                                child: _isChannelType
                                                    ? Container(
                                                        width: 40,
                                                        height: 40,
                                                        alignment:
                                                            Alignment.center,
                                                        decoration:
                                                            BoxDecoration(
                                                          color: p.surface2,
                                                          shape:
                                                              BoxShape.circle,
                                                          border: Border.all(
                                                              color: p.border),
                                                        ),
                                                        child: Icon(
                                                            _channelIcon,
                                                            size: 18,
                                                            color: p.text2),
                                                      )
                                                    : CLAvatar(
                                                        id: widget
                                                            .conversationId,
                                                        // The gradient seed above is the CONVERSATION id. Presence
                                                        // needs the counterpart's entity - the same id this header's
                                                        // own StoreConnector resolves `online` from just above.
                                                        entityId:
                                                            _headerEntityId,
                                                        name:
                                                            _headerDisplayName,
                                                        src: _headerAvatarSrc,
                                                        size: 40,
                                                        online: online,
                                                      ),
                                              ),
                                            ),
                                      SizedBox(width: 15),
                                      Expanded(
                                        child: conversationSetup == null
                                            ? Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                children: [
                                                  CLSkeleton(
                                                      width: 120, height: 13),
                                                  SizedBox(height: 6),
                                                  CLSkeleton(
                                                      width: 80, height: 11),
                                                ],
                                              )
                                            : Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                children: [
                                                  GestureDetector(
                                                    onTap: _conversationType ==
                                                            "single"
                                                        ? _openHeaderProfile
                                                        : null,
                                                    child: Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        Flexible(
                                                          child: Text(
                                                            _headerDisplayName,
                                                            style: TextStyle(
                                                              fontSize:
                                                                  CLType.title,
                                                              color: p.text,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .bold,
                                                              // Subtle underline signals
                                                              // the name is tappable (it
                                                              // opens the peer's profile)
                                                              // - only for single convos,
                                                              // where a profile exists.
                                                              decoration: _conversationType ==
                                                                      "single"
                                                                  ? TextDecoration
                                                                      .underline
                                                                  : null,
                                                              decorationColor:
                                                                  p.text3,
                                                              decorationThickness:
                                                                  1,
                                                            ),
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                          ),
                                                        ),
                                                        ...clEntityMarkers(
                                                          context,
                                                          isVerified:
                                                              _headerIsVerified,
                                                          isPage: _headerIsPage,
                                                          isBot: _headerIsBot,
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                  StoreConnector<AppState,
                                                      String>(
                                                    distinct: true,
                                                    converter: (store) =>
                                                        _headerSubtitle(store
                                                            .state.presence),
                                                    builder:
                                                        (context, subtitle) =>
                                                            Text(
                                                      subtitle,
                                                      style: TextStyle(
                                                        fontSize:
                                                            CLType.caption,
                                                        color: p.text2,
                                                      ),
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                      ),
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.end,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.center,
                                        children: [
                                          if (!_conversationReady) ...[
                                            _controlSkeletonBox(),
                                            SizedBox(width: 2),
                                            _controlSkeletonBox(),
                                            SizedBox(width: 2),
                                            _controlSkeletonBox(),
                                          ],
                                          if (_showsCallButtons)
                                            ConstrainedBox(
                                              constraints: BoxConstraints(
                                                  maxWidth: 40, maxHeight: 40),
                                              child: ElevatedButton(
                                                  style:
                                                      ElevatedButton.styleFrom(
                                                          backgroundColor:
                                                              Colors
                                                                  .transparent,
                                                          elevation: 0,
                                                          padding:
                                                              EdgeInsets.only(
                                                                  top: 0,
                                                                  bottom: 0,
                                                                  left: 0,
                                                                  right: 0)),
                                                  onPressed: () =>
                                                      _initiateCall("audio"),
                                                  child: Center(
                                                    child: Icon(
                                                      Icons.call,
                                                      color: p.brand,
                                                      size: 24,
                                                    ),
                                                  )),
                                            ),
                                          if (_showsCallButtons)
                                            SizedBox(
                                              width: 2,
                                            ),
                                          if (_showsCallButtons)
                                            ConstrainedBox(
                                              constraints: BoxConstraints(
                                                  maxWidth: 40, maxHeight: 40),
                                              child: ElevatedButton(
                                                  style:
                                                      ElevatedButton.styleFrom(
                                                          backgroundColor:
                                                              Colors
                                                                  .transparent,
                                                          elevation: 0,
                                                          padding:
                                                              EdgeInsets.only(
                                                                  top: 0,
                                                                  bottom: 0,
                                                                  left: 0,
                                                                  right: 0)),
                                                  onPressed: () =>
                                                      _initiateCall("video"),
                                                  child: Center(
                                                    child: Icon(
                                                      Icons.videocam_rounded,
                                                      color: p.green,
                                                      size: 24,
                                                    ),
                                                  )),
                                            ),
                                          SizedBox(
                                            width: 2,
                                          ),
                                          // The info button doubles as the
                                          // conversation options menu (Archive /
                                          // Unarchive + Delete) for single/group -
                                          // no separate options button. For other
                                          // types it stays a plain info button.
                                          // Every type gets the menu. The old
                                          // ternary gave single and group the
                                          // real one and everything else a
                                          // decorative info icon with an empty
                                          // onPressed - so a channel's header
                                          // had a button that did nothing at
                                          // all. Info, Manage and Leave apply
                                          // to a channel as much as to a group,
                                          // and each entry already gates itself
                                          // (Manage on is_admin, Leave on being
                                          // non-single).
                                          // ABSENT, not disabled, until the
                                          // conversation has loaded. Nothing in
                                          // this menu means anything before then
                                          // - Info is built from
                                          // conversationInfo, Manage and Leave
                                          // act on the realm behind it, Archive
                                          // and Delete on a history that may not
                                          // exist - and a greyed control still
                                          // asserts what KIND of place this is
                                          // before the answer is in.
                                          if (_conversationReady)
                                            _conversationMenu(p),
                                        ],
                                      )
                                    ],
                                  ),
                                ),
                              ),
                              // Between the header and the messages, so it is
                              // visible the moment the conversation opens
                              // rather than wherever the scroll happens to be.
                              _ongoingCallBanner(p),
                              Expanded(
                                child: Stack(
                                  children: [
                                    Positioned.fill(
                                      child: conversationLoadError != null
                                          ? Center(
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.all(24),
                                                child: Column(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    // A lock, not a warning triangle:
                                                    // this is about permission, and an
                                                    // error glyph reads as "something
                                                    // broke, try again".
                                                    Icon(Icons.lock_outline,
                                                        size: 40,
                                                        color: p.text3),
                                                    const SizedBox(height: 10),
                                                    Text(conversationLoadError!,
                                                        textAlign:
                                                            TextAlign.center,
                                                        style: TextStyle(
                                                            color: p.text,
                                                            fontWeight:
                                                                FontWeight.w700,
                                                            fontSize: CLType
                                                                .sectionTitle)),
                                                    const SizedBox(height: 4),
                                                    Text(
                                                        'It may be private, or you may '
                                                        'no longer be a member. Check '
                                                        'your connection and try again.',
                                                        textAlign:
                                                            TextAlign.center,
                                                        style: TextStyle(
                                                            color: p.text2,
                                                            fontSize:
                                                                CLType.bodySm)),
                                                  ],
                                                ),
                                              ),
                                            )
                                          : (isSettingUp || !isInitialized)
                                              ? const CLMessageListSkeleton()
                                              : combinedPendingAndMessagesList
                                                      .isEmpty
                                                  ? Center(
                                                      child: Padding(
                                                        padding:
                                                            const EdgeInsets
                                                                .all(24),
                                                        child: Column(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            Icon(
                                                                Icons
                                                                    .chat_bubble_outline,
                                                                size: 40,
                                                                color: p.text3),
                                                            const SizedBox(
                                                                height: 10),
                                                            Text(
                                                                "No messages yet",
                                                                style: TextStyle(
                                                                    color:
                                                                        p.text,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w700,
                                                                    fontSize: CLType
                                                                        .sectionTitle)),
                                                            const SizedBox(
                                                                height: 4),
                                                            Text(
                                                                "Say hello to start the conversation.",
                                                                textAlign:
                                                                    TextAlign
                                                                        .center,
                                                                style: TextStyle(
                                                                    color:
                                                                        p.text2,
                                                                    fontSize: CLType
                                                                        .bodySm)),
                                                          ],
                                                        ),
                                                      ),
                                                    )
                                                  : ListView.builder(
                                                      // No ValueKey here on purpose - it
                                                      // used to be recomputed from
                                                      // unreadTotal/newMessageIDOnTop,
                                                      // which change from unrelated
                                                      // Redux activity (typing, other
                                                      // conversations) independent of
                                                      // this list's own content. A
                                                      // changing key forces Flutter to
                                                      // discard and rebuild the whole
                                                      // Viewport/Scrollable as a brand
                                                      // new widget; if that happened
                                                      // mid-drag it desynced the active
                                                      // scroll gesture from the new
                                                      // Scrollable, throwing a
                                                      // RangeError - reproduced by a
                                                      // long scroll in a group
                                                      // conversation. itemBuilder
                                                      // already re-runs with fresh
                                                      // state/conversationInfo on every
                                                      // rebuild regardless of key, so
                                                      // nothing here depended on it to
                                                      // stay current.
                                                      reverse: true,
                                                      controller:
                                                          _scrollController,
                                                      padding:
                                                          EdgeInsets.symmetric(
                                                              horizontal: 10,
                                                              vertical: 5),
                                                      itemCount:
                                                          combinedPendingAndMessagesList
                                                              .length, //conversationContentList.length
                                                      // Rows are keyed (see _rowKeyOf), so a row keeps its element - and
                                                      // its state - as newer rows push it up, and a pending send hands its
                                                      // row to the sent message instead of vanishing.
                                                      findChildIndexCallback:
                                                          _threadChildIndex,
                                                      itemBuilder:
                                                          (context, index) =>
                                                              _threadRow(index,
                                                                  (() {
                                                        if (index ==
                                                            combinedPendingAndMessagesList
                                                                    .length -
                                                                1) {
                                                          return Column(
                                                            children: [
                                                              // Load-more spinner: show
                                                              // ONLY while a fetch is
                                                              // actually in flight
                                                              // (isRefreshed), not
                                                              // permanently whenever more
                                                              // messages exist. A
                                                              // CircularProgressIndicator
                                                              // animates every frame; a
                                                              // permanent one at the top
                                                              // of the list kept the app
                                                              // rendering nonstop (heat)
                                                              // whenever it sat within the
                                                              // list's cacheExtent.
                                                              if (!(range >=
                                                                      totalMessages) &&
                                                                  isRefreshed)
                                                                Padding(
                                                                  padding:
                                                                      EdgeInsets
                                                                          .only(
                                                                              top: 10),
                                                                  child: SpinningLoaderWidget(
                                                                      isLoading:
                                                                          true,
                                                                      isFromServer:
                                                                          false),
                                                                ),
                                                              if (combinedPendingAndMessagesList[
                                                                      combinedPendingAndMessagesList
                                                                              .length -
                                                                          1 -
                                                                          index]
                                                                  is MessageContent)
                                                                Column(
                                                                  children: [
                                                                    _seenTrackedMessage(
                                                                      combinedPendingAndMessagesList[combinedPendingAndMessagesList.length -
                                                                              1 -
                                                                              index]
                                                                          as MessageContent,
                                                                      SizedBox(
                                                                        width: MediaQuery.of(context)
                                                                            .size
                                                                            .width,
                                                                        child:
                                                                            MessageContentWidget(
                                                                          commandNames:
                                                                              _commandNames,
                                                                          key: ValueKey(
                                                                              (combinedPendingAndMessagesList[combinedPendingAndMessagesList.length - 1 - index] as MessageContent).messageID),
                                                                          messageContent: combinedPendingAndMessagesList[combinedPendingAndMessagesList.length -
                                                                              1 -
                                                                              index] as MessageContent,
                                                                          // The OLDEST loaded item -
                                                                          // nothing is drawn above it.
                                                                          startsRun:
                                                                              true,
                                                                          // Only the sole loaded item
                                                                          // has nothing newer below it.
                                                                          endsRun:
                                                                              endsSenderRun((combinedPendingAndMessagesList[combinedPendingAndMessagesList.length - 1 - index] as MessageContent), index > 0 ? combinedPendingAndMessagesList[combinedPendingAndMessagesList.length - index] : null) || _dividerAbove(index > 0 ? combinedPendingAndMessagesList[combinedPendingAndMessagesList.length - index] : null),
                                                                          currentUserID: state
                                                                              .userAuth
                                                                              .user
                                                                              .entityId,
                                                                          resolveSenderName:
                                                                              _resolveSenderName,
                                                                          resolveSenderMember:
                                                                              _resolveSenderMember,
                                                                          isSingleConversation:
                                                                              _conversationType == "single",
                                                                          conversationID:
                                                                              widget.conversationId,
                                                                          mentionMembers:
                                                                              _mentionHighlightMembers,
                                                                          onPressed:
                                                                              (bool isReply, String replyingTo) {
                                                                            if (mounted) {
                                                                              StoreProvider.of<AppState>(context).dispatch(DispatchModel(setIsUsingReplyAssistT, false));
                                                                              StoreProvider.of<AppState>(context).dispatch(DispatchModel(clearReplyAssistContextT, []));
                                                                              setState(() {
                                                                                isReplying = IsReplying(isReply, replyingTo);
                                                                              });
                                                                            }
                                                                          },
                                                                        ),
                                                                      ),
                                                                    ),
                                                                    if (combinedPendingAndMessagesList[combinedPendingAndMessagesList.length -
                                                                            1 -
                                                                            index]
                                                                        is MessageContent)
                                                                      _seenRow(
                                                                          (combinedPendingAndMessagesList[combinedPendingAndMessagesList.length -
                                                                              1 -
                                                                              index] as MessageContent),
                                                                          index,
                                                                          state.userAuth),
                                                                    if (index ==
                                                                        0)
                                                                      const SizedBox
                                                                          .shrink()
                                                                    else
                                                                      SizedBox
                                                                          .shrink(),
                                                                  ],
                                                                ),

                                                              // PendingMessages item
                                                              if (combinedPendingAndMessagesList[
                                                                      combinedPendingAndMessagesList
                                                                              .length -
                                                                          1 -
                                                                          index]
                                                                  is PendingMessages)
                                                                Column(
                                                                  children: [
                                                                    SizedBox(
                                                                      width: MediaQuery.of(
                                                                              context)
                                                                          .size
                                                                          .width,
                                                                      child:
                                                                          PendingContentWidget(
                                                                        key: ValueKey((combinedPendingAndMessagesList[combinedPendingAndMessagesList.length -
                                                                                1 -
                                                                                index] as PendingMessages)
                                                                            .pendingID),
                                                                        messageID: (combinedPendingAndMessagesList[combinedPendingAndMessagesList.length -
                                                                                1 -
                                                                                index] as PendingMessages)
                                                                            .pendingID,
                                                                        content: (combinedPendingAndMessagesList[combinedPendingAndMessagesList.length -
                                                                                1 -
                                                                                index] as PendingMessages)
                                                                            .content,
                                                                        contentType: (combinedPendingAndMessagesList[combinedPendingAndMessagesList.length -
                                                                                1 -
                                                                                index] as PendingMessages)
                                                                            .type,
                                                                        replyHeader: _pendingReplyHeader(combinedPendingAndMessagesList[combinedPendingAndMessagesList.length -
                                                                            1 -
                                                                            index] as PendingMessages),
                                                                      ),
                                                                    ),
                                                                    if (index ==
                                                                        0)
                                                                      const SizedBox
                                                                          .shrink()
                                                                    else
                                                                      SizedBox
                                                                          .shrink(),
                                                                  ],
                                                                ),
                                                            ],
                                                          );
                                                        } else {
                                                          if (combinedPendingAndMessagesList[
                                                                  combinedPendingAndMessagesList
                                                                          .length -
                                                                      1 -
                                                                      index]
                                                              is MessageContent) {
                                                            MessageContent
                                                                contentItem =
                                                                combinedPendingAndMessagesList[
                                                                    combinedPendingAndMessagesList
                                                                            .length -
                                                                        1 -
                                                                        index];
                                                            // `reverse: true` over an
                                                            // oldest-first list, so the
                                                            // item drawn just ABOVE this
                                                            // one sits one place earlier.
                                                            // This branch never sees the
                                                            // oldest item (handled above),
                                                            // so that slot always exists.
                                                            //
                                                            // Was a sender id with "start"
                                                            // standing in for index 0 -
                                                            // which made the NEWEST message
                                                            // always open a run, repeating
                                                            // the sender's name under their
                                                            // own previous message.
                                                            //
                                                            // The unread divider breaks a run that
                                                            // crosses it: the unread side opens with
                                                            // the name, the read side closes with
                                                            // the face.
                                                            final startsRun = startsSenderRun(
                                                                    contentItem,
                                                                    combinedPendingAndMessagesList[
                                                                        combinedPendingAndMessagesList.length -
                                                                            2 -
                                                                            index]) ||
                                                                _dividerAbove(
                                                                    contentItem);

                                                            // The item drawn just BELOW: one
                                                            // place later, or nothing for the
                                                            // newest (index 0).
                                                            final newer = index >
                                                                    0
                                                                ? combinedPendingAndMessagesList[
                                                                    combinedPendingAndMessagesList
                                                                            .length -
                                                                        index]
                                                                : null;
                                                            final endsRun =
                                                                endsSenderRun(
                                                                        contentItem,
                                                                        newer) ||
                                                                    _dividerAbove(
                                                                        newer);

                                                            return Column(
                                                              children: [
                                                                _seenTrackedMessage(
                                                                  contentItem,
                                                                  SizedBox(
                                                                    width: MediaQuery.of(
                                                                            context)
                                                                        .size
                                                                        .width,
                                                                    child: MessageContentWidget(
                                                                        commandNames: _commandNames,
                                                                        key: ValueKey(contentItem.messageID),
                                                                        messageContent: contentItem,
                                                                        startsRun: startsRun,
                                                                        endsRun: endsRun,
                                                                        currentUserID: state.userAuth.user.entityId,
                                                                        resolveSenderName: _resolveSenderName,
                                                                        resolveSenderMember: _resolveSenderMember,
                                                                        isSingleConversation: _conversationType == "single",
                                                                        conversationID: widget.conversationId,
                                                                        mentionMembers: _mentionHighlightMembers,
                                                                        onPressed: (bool isReply, String replyingTo) {
                                                                          if (mounted) {
                                                                            StoreProvider.of<AppState>(context).dispatch(DispatchModel(setIsUsingReplyAssistT,
                                                                                false));
                                                                            StoreProvider.of<AppState>(context).dispatch(DispatchModel(clearReplyAssistContextT,
                                                                                []));
                                                                            setState(() {
                                                                              isReplying = IsReplying(isReply, replyingTo);
                                                                            });
                                                                          }
                                                                        }),
                                                                  ),
                                                                ),
                                                                _seenRow(
                                                                    contentItem,
                                                                    index,
                                                                    state
                                                                        .userAuth),
                                                                index == 0
                                                                    ? const SizedBox
                                                                        .shrink()
                                                                    : SizedBox(
                                                                        height:
                                                                            0,
                                                                      )
                                                              ],
                                                            );
                                                          } else if (combinedPendingAndMessagesList[
                                                                  combinedPendingAndMessagesList
                                                                          .length -
                                                                      1 -
                                                                      index]
                                                              is PendingMessages) {
                                                            PendingMessages
                                                                contentItem =
                                                                combinedPendingAndMessagesList[
                                                                    combinedPendingAndMessagesList
                                                                            .length -
                                                                        1 -
                                                                        index];

                                                            if (conversationContentList
                                                                .where((item) =>
                                                                    item.pendingID ==
                                                                    contentItem
                                                                        .pendingID)
                                                                .toList()
                                                                .isEmpty) {
                                                              return Column(
                                                                children: [
                                                                  SizedBox(
                                                                    width: MediaQuery.of(
                                                                            context)
                                                                        .size
                                                                        .width,
                                                                    child:
                                                                        PendingContentWidget(
                                                                      key: ValueKey(
                                                                          contentItem
                                                                              .pendingID),
                                                                      messageID:
                                                                          contentItem
                                                                              .pendingID,
                                                                      content:
                                                                          contentItem
                                                                              .content,
                                                                      contentType:
                                                                          contentItem
                                                                              .type,
                                                                      replyHeader:
                                                                          _pendingReplyHeader(
                                                                              contentItem),
                                                                    ),
                                                                  ),
                                                                  index == 0
                                                                      ? const SizedBox
                                                                          .shrink()
                                                                      : SizedBox(
                                                                          height:
                                                                              0,
                                                                        )
                                                                ],
                                                              );
                                                            } else {
                                                              return SizedBox();
                                                            }
                                                          } else {
                                                            return SizedBox();
                                                          }
                                                        }
                                                      })()),
                                                    ),
                                    ),
                                    // JUMP TO BOTTOM. Over the list
                                    // rather than in it: a widget inside
                                    // the scroller would scroll with it.
                                    if (_showJumpToBottom)
                                      Positioned(
                                        right: 12,
                                        bottom: 12,
                                        child: _JumpToBottomButton(
                                          onTap: _jumpToBottom,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              // Typing indicator lives HERE (a fixed row just above
                              // the input), NOT inside the reversed message list.
                              // As a list item at index 0 it was virtualized away
                              // whenever the keyboard opened - its StoreConnector
                              // got disposed, so it stopped reacting to typing SSE
                              // events until the row remounted (confirmed by logs).
                              // Fixed here, it's always mounted and always live.
                              _ConversationTypingIndicator(
                                conversationId: widget.conversationId,
                                p: p,
                                facesFor: _conversationType == "single"
                                    ? null
                                    : _typingFaces,
                              ),
                              // Opens and closes with its content - see
                              // ComposerStrip for why that is not a plain
                              // AnimatedContainer any more.
                              ComposerStrip(
                                open: isReplying.isReply,
                                height: 80,
                                child: Padding(
                                  padding: EdgeInsets.only(
                                      top: 5, left: 5, right: 5, bottom: 2),
                                  child: Container(
                                    decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(7)),
                                    child: ClipRect(
                                      child: AnimatedContainer(
                                          duration: Duration(milliseconds: 500),
                                          decoration: BoxDecoration(
                                              color: _quotedSurface(p),
                                              borderRadius:
                                                  BorderRadius.circular(7)),
                                          child: Padding(
                                            padding: EdgeInsets.all(7),
                                            child: isReplying.isReply
                                                ? Row(
                                                    mainAxisSize:
                                                        MainAxisSize.max,
                                                    children: [
                                                      Expanded(
                                                          child: Column(
                                                        mainAxisAlignment:
                                                            MainAxisAlignment
                                                                .start,
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment
                                                                .start,
                                                        mainAxisSize:
                                                            MainAxisSize.max,
                                                        children: [
                                                          Row(
                                                              mainAxisAlignment:
                                                                  MainAxisAlignment
                                                                      .start,
                                                              mainAxisSize:
                                                                  MainAxisSize
                                                                      .max,
                                                              children: [
                                                                Text(
                                                                  _replyingToLabel,
                                                                  style: TextStyle(
                                                                      fontSize:
                                                                          CLType
                                                                              .caption,
                                                                      color:
                                                                          _quotedForeground(
                                                                              p),
                                                                      fontWeight:
                                                                          FontWeight
                                                                              .bold),
                                                                  textAlign:
                                                                      TextAlign
                                                                          .justify,
                                                                  overflow:
                                                                      TextOverflow
                                                                          .ellipsis,
                                                                )
                                                              ]),
                                                          Expanded(
                                                            child: SizedBox(),
                                                          ),
                                                          _quotedPreview(p),
                                                          Expanded(
                                                            child: SizedBox(),
                                                          ),
                                                        ],
                                                      )),
                                                      Column(
                                                        mainAxisAlignment:
                                                            MainAxisAlignment
                                                                .start,
                                                        mainAxisSize:
                                                            MainAxisSize.max,
                                                        children: [
                                                          ConstrainedBox(
                                                            constraints:
                                                                BoxConstraints(
                                                                    maxHeight:
                                                                        22,
                                                                    maxWidth:
                                                                        22),
                                                            child:
                                                                ElevatedButton(
                                                                    style: ElevatedButton.styleFrom(
                                                                        backgroundColor: p
                                                                            .border2,
                                                                        elevation:
                                                                            0,
                                                                        padding: EdgeInsets.only(
                                                                            top:
                                                                                0,
                                                                            bottom:
                                                                                0,
                                                                            left:
                                                                                0,
                                                                            right:
                                                                                0)),
                                                                    onPressed:
                                                                        () {
                                                                      if (mounted) {
                                                                        setState(
                                                                            () {
                                                                          isReplying = IsReplying(
                                                                              false,
                                                                              "");
                                                                        });
                                                                        StoreProvider.of<AppState>(context).dispatch(DispatchModel(
                                                                            setIsUsingReplyAssistT,
                                                                            false));
                                                                        StoreProvider.of<AppState>(context).dispatch(DispatchModel(
                                                                            clearReplyAssistContextT,
                                                                            []));
                                                                      }
                                                                    },
                                                                    child:
                                                                        SizedBox(
                                                                      width: 22,
                                                                      height:
                                                                          22,
                                                                      child:
                                                                          Column(
                                                                        mainAxisAlignment:
                                                                            MainAxisAlignment.start,
                                                                        crossAxisAlignment:
                                                                            CrossAxisAlignment.center,
                                                                        children: [
                                                                          Container(
                                                                            decoration:
                                                                                BoxDecoration(color: Colors.transparent, borderRadius: BorderRadius.circular(22)),
                                                                            width:
                                                                                22,
                                                                            height:
                                                                                22,
                                                                            child:
                                                                                Center(
                                                                              child: Icon(
                                                                                // On the p.border2 circle above, not on the panel - so it follows the
                                                                                // text colour in both themes. White was invisible on the light-mode
                                                                                // circle, which is the one case it was always wrong in.
                                                                                color: p.text,
                                                                                Icons.close,
                                                                                size: 12,
                                                                              ),
                                                                            ),
                                                                          )
                                                                        ],
                                                                      ),
                                                                    )),
                                                          )
                                                        ],
                                                      )
                                                    ],
                                                  )
                                                : null,
                                          )),
                                    ),
                                  ),
                                ),
                              ),
                              ComposerStrip(
                                open: isReplying.isReply,
                                height: 50,
                                child: Padding(
                                  padding: EdgeInsets.only(
                                      top: 2, left: 5, right: 5, bottom: 5),
                                  child: Container(
                                    decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(7)),
                                    child: ClipRect(
                                      child: AnimatedContainer(
                                          duration: Duration(milliseconds: 500),
                                          decoration: BoxDecoration(
                                              color: _quotedSurface(p),
                                              borderRadius:
                                                  BorderRadius.circular(7)),
                                          child: Padding(
                                            padding: EdgeInsets.all(7),
                                            child: isReplying.isReply
                                                ? Row(
                                                    mainAxisSize:
                                                        MainAxisSize.max,
                                                    children: [
                                                      Expanded(
                                                          child: Row(
                                                        mainAxisAlignment:
                                                            MainAxisAlignment
                                                                .center,
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment
                                                                .center,
                                                        mainAxisSize:
                                                            MainAxisSize.max,
                                                        children: [
                                                          Row(
                                                              mainAxisAlignment:
                                                                  MainAxisAlignment
                                                                      .start,
                                                              mainAxisSize:
                                                                  MainAxisSize
                                                                      .max,
                                                              children: [
                                                                Text(
                                                                  state.isUsingReplyAssist
                                                                      ? "Generate a reply from this message?"
                                                                      : "Use AI Reply Assist?",
                                                                  style: TextStyle(
                                                                      fontSize:
                                                                          CLType
                                                                              .caption,
                                                                      color:
                                                                          _quotedForeground(
                                                                              p),
                                                                      fontWeight:
                                                                          FontWeight
                                                                              .bold),
                                                                  textAlign:
                                                                      TextAlign
                                                                          .justify,
                                                                  overflow:
                                                                      TextOverflow
                                                                          .ellipsis,
                                                                )
                                                              ]),
                                                          Expanded(
                                                            child: SizedBox(),
                                                          ),
                                                          state
                                                                  .isUsingReplyAssist
                                                              ? Row(
                                                                  children: [
                                                                    ElevatedButton(
                                                                        style: ElevatedButton.styleFrom(
                                                                            backgroundColor: p.surface,
                                                                            shape: RoundedRectangleBorder(
                                                                              borderRadius: BorderRadius.circular(10), // Rounded corners if needed
                                                                            )),
                                                                        onPressed: () => {
                                                                              // ContentValidator().printer(jsonEncode(state.replyAssistContext.map((rac) => rac.toJson()).toList()))
                                                                              postReplyAssistProcess(widget.conversationId, isReplying.replyingTo)
                                                                            },
                                                                        child: Text(
                                                                          "Generate",
                                                                          style: TextStyle(
                                                                              fontSize: 12,
                                                                              color: p.text2),
                                                                        )),
                                                                    SizedBox(
                                                                      width: 5,
                                                                    ),
                                                                    ElevatedButton(
                                                                        style: ElevatedButton.styleFrom(
                                                                            backgroundColor: p.surface,
                                                                            shape: RoundedRectangleBorder(
                                                                              borderRadius: BorderRadius.circular(10), // Rounded corners if needed
                                                                            )),
                                                                        onPressed: () => {
                                                                              StoreProvider.of<AppState>(context).dispatch(DispatchModel(setIsUsingReplyAssistT, false)),
                                                                              StoreProvider.of<AppState>(context).dispatch(DispatchModel(clearReplyAssistContextT, []))
                                                                            },
                                                                        child: Text(
                                                                          "Cancel",
                                                                          style: TextStyle(
                                                                              fontSize: 12,
                                                                              color: p.text2),
                                                                        ))
                                                                  ],
                                                                )
                                                              : ElevatedButton(
                                                                  style: ElevatedButton
                                                                      .styleFrom(
                                                                          backgroundColor: p
                                                                              .surface,
                                                                          shape:
                                                                              RoundedRectangleBorder(
                                                                            borderRadius:
                                                                                BorderRadius.circular(10), // Rounded corners if needed
                                                                          )),
                                                                  onPressed:
                                                                      () => {
                                                                            StoreProvider.of<AppState>(context).dispatch(DispatchModel(setIsUsingReplyAssistT,
                                                                                true))
                                                                          },
                                                                  child: Text(
                                                                    "Yes",
                                                                    style: TextStyle(
                                                                        fontSize:
                                                                            12,
                                                                        color: p
                                                                            .text2),
                                                                  )),
                                                        ],
                                                      )),
                                                    ],
                                                  )
                                                : null,
                                          )),
                                    ),
                                  ),
                                ),
                              ),
                              // Attachments picked but not yet sent - matches
                              // webapp's composer attachment strip. Reviewable
                              // (each chip has its own remove "x") before
                              // hitting send, rather than uploading the
                              // instant something's picked.
                              TextFieldTapRegion(
                                // Closes with the last files it showed - a
                                // send or the last removal empties
                                // _stagedFiles at once (see ComposerStrip).
                                // The chips are built eagerly, so the held
                                // row never asks for a file that is gone.
                                child: ComposerStrip(
                                  open: _stagedFiles.isNotEmpty,
                                  height: 76,
                                  child: ColoredBox(
                                    color: p.surface,
                                    child: ListView(
                                      scrollDirection: Axis.horizontal,
                                      // Sideways list: no inset padding from
                                      // MediaQuery (the landscape trap).
                                      padding: EdgeInsets.zero,
                                      children: [
                                        for (var i = 0;
                                            i < _stagedFiles.length;
                                            i++)
                                          _stagedAttachmentChip(i),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              // Sits ABOVE the input bar as its sibling, not
                              // inside it: that bar is a fixed height: 55, so a
                              // list nested within it overflows instead of
                              // growing. Rendering nothing when there are no
                              // suggestions keeps the bar flush with the messages.
                              // TextFieldTapRegion, here and around the bar:
                              // part of the field as far as tapping outside
                              // goes, so picking a suggestion or pressing send
                              // keeps the keyboard up.
                              TextFieldTapRegion(
                                  child: _commandSuggestionList(p)),
                              TextFieldTapRegion(
                                  child: _mentionSuggestionList(p)),
                              TextFieldTapRegion(
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: p.surface,
                                    border: Border(
                                      top: BorderSide(
                                        width: 0.5,
                                        color: p.border,
                                      ),
                                    ),
                                  ),
                                  width: MediaQuery.of(context).size.width,
                                  // A floor, not a height: the field grows with
                                  // what is typed, and the bar with it.
                                  constraints:
                                      const BoxConstraints(minHeight: 55),
                                  child: Padding(
                                    padding: EdgeInsets.only(left: 5, right: 2),
                                    child: Center(
                                      child: Row(
                                        // The buttons stay on the bottom line
                                        // as the field grows upward.
                                        crossAxisAlignment:
                                            CrossAxisAlignment.end,
                                        children: [
                                          AnimatedSize(
                                            duration: const Duration(
                                                milliseconds: 150),
                                            curve: Curves.easeOut,
                                            child: SizedBox(
                                              height: 55,
                                              child: Row(
                                                mainAxisAlignment:
                                                    MainAxisAlignment.center,
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.center,
                                                children: [
                                                  if (_composerCollapsed)
                                                    _composerExpandButton(p),
                                                  if (!_conversationReady) ...[
                                                    _controlSkeletonBox(),
                                                    _controlSkeletonBox(),
                                                    // The mic, which a loaded channel
                                                    // will not have - but until the
                                                    // type is known the composer shows
                                                    // the shape a conversation has.
                                                    _controlSkeletonBox(),
                                                  ],
                                                  if (_conversationReady &&
                                                      !_composerCollapsed)
                                                    ConstrainedBox(
                                                      constraints:
                                                          BoxConstraints(
                                                              maxWidth: 40,
                                                              maxHeight: 40),
                                                      child: ElevatedButton(
                                                          style: ElevatedButton.styleFrom(
                                                              backgroundColor:
                                                                  Colors
                                                                      .transparent,
                                                              elevation: 0,
                                                              padding: EdgeInsets
                                                                  .only(
                                                                      top: 0,
                                                                      bottom: 0,
                                                                      left: 0,
                                                                      right:
                                                                          0)),
                                                          onPressed: _pickFiles,
                                                          child: Center(
                                                            child: Icon(
                                                              Icons
                                                                  .add_circle_rounded,
                                                              color:
                                                                  _accentFor(p),
                                                              size: 22,
                                                            ),
                                                          )),
                                                    ),
                                                  if (_conversationReady &&
                                                      !_composerCollapsed)
                                                    ConstrainedBox(
                                                      constraints:
                                                          BoxConstraints(
                                                              maxWidth: 40,
                                                              maxHeight: 40),
                                                      child: ElevatedButton(
                                                          style: ElevatedButton.styleFrom(
                                                              backgroundColor:
                                                                  Colors
                                                                      .transparent,
                                                              elevation: 0,
                                                              padding: EdgeInsets
                                                                  .only(
                                                                      top: 0,
                                                                      bottom: 0,
                                                                      left: 0,
                                                                      right:
                                                                          0)),
                                                          onPressed:
                                                              _pickImages,
                                                          child: Center(
                                                            child: Icon(
                                                              Icons
                                                                  .add_photo_alternate_rounded,
                                                              color:
                                                                  _accentFor(p),
                                                              size: 24,
                                                            ),
                                                          )),
                                                    ),
                                                  if (_isRecordingVoice)
                                                    ConstrainedBox(
                                                      constraints:
                                                          BoxConstraints(
                                                              maxWidth: 40,
                                                              maxHeight: 40),
                                                      child: ElevatedButton(
                                                          style: ElevatedButton.styleFrom(
                                                              backgroundColor:
                                                                  Colors
                                                                      .transparent,
                                                              elevation: 0,
                                                              padding: EdgeInsets
                                                                  .only(
                                                                      top: 0,
                                                                      bottom: 0,
                                                                      left: 0,
                                                                      right:
                                                                          0)),
                                                          onPressed:
                                                              _cancelVoiceRecording,
                                                          child: Center(
                                                            child: Icon(
                                                              Icons
                                                                  .close_rounded,
                                                              color:
                                                                  CLColors.pink,
                                                              size: 22,
                                                            ),
                                                          )),
                                                    ),
                                                  if (_showsVoiceNote &&
                                                      !_composerCollapsed)
                                                    ConstrainedBox(
                                                      constraints:
                                                          BoxConstraints(
                                                              maxWidth: 40,
                                                              maxHeight: 40),
                                                      child: ElevatedButton(
                                                          style: ElevatedButton.styleFrom(
                                                              backgroundColor:
                                                                  Colors
                                                                      .transparent,
                                                              elevation: 0,
                                                              padding: EdgeInsets
                                                                  .only(
                                                                      top: 0,
                                                                      bottom: 0,
                                                                      left: 0,
                                                                      right:
                                                                          0)),
                                                          onPressed: _isRecordingVoice
                                                              ? () =>
                                                                  _stopAndSendVoiceRecording(
                                                                      state)
                                                              : _startVoiceRecording,
                                                          child: Center(
                                                            child: Icon(
                                                              _isRecordingVoice
                                                                  ? Icons
                                                                      .stop_circle
                                                                  : Icons
                                                                      .mic_none_rounded,
                                                              color: _isRecordingVoice
                                                                  ? CLColors
                                                                      .pink
                                                                  : _accentFor(
                                                                      p),
                                                              size: 24,
                                                            ),
                                                          )),
                                                    )
                                                ],
                                              ),
                                            ),
                                          ),
                                          SizedBox(
                                            width: 0,
                                          ),
                                          Expanded(
                                              child: Padding(
                                            // 3.5 vertically, not 5: one line of
                                            // the field is the decorator's own
                                            // 48, so the bar stays 55 tall.
                                            padding: EdgeInsets.symmetric(
                                                horizontal: 5, vertical: 3.5),
                                            // A bar of the same height and corner
                                            // radius as the input it stands in
                                            // for. Rendering the real field
                                            // disabled instead left the composer
                                            // looking finished while everything
                                            // around it was still arriving.
                                            child: !_conversationReady
                                                ? CLSkeleton(
                                                    width: double.infinity,
                                                    height: 48,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            10))
                                                // No height of its own: the
                                                // field sets it - 48 for one
                                                // line, growing to five.
                                                : Container(
                                                    decoration: BoxDecoration(
                                                        color: p.input,
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(10)),
                                                    child: TextField(
                                                      controller: _controller,
                                                      focusNode: _composerFocus,
                                                      // Enter is a new line and
                                                      // the button sends. Five
                                                      // lines, then it scrolls -
                                                      // the comment composer's
                                                      // limit.
                                                      minLines: 1,
                                                      maxLines: 5,
                                                      onChanged: (value) {
                                                        if (!mounted) return;
                                                        // Plain assignment, NOT setState:
                                                        // messageValue is only read at send
                                                        // time (the button's onPressed),
                                                        // never during build/layout, so a
                                                        // keystroke must not rebuild the
                                                        // whole conversation tree - that was
                                                        // the typing lag. isTypingTimeout
                                                        // does its own throttled setState
                                                        // (once per typing burst), which is
                                                        // cheap and still needed.
                                                        messageValue = value;
                                                        // Same reasoning - drives a
                                                        // ValueNotifier, so only the
                                                        // suggestion overlay rebuilds.
                                                        _refreshMentionSuggestions(
                                                            value);
                                                        _refreshCommandSuggestions(
                                                            value);
                                                        if (value.trim() !=
                                                                "" &&
                                                            conversationInfo !=
                                                                null) {
                                                          isTypingTimeout(
                                                              widget
                                                                  .conversationId,
                                                              conversationInfo!
                                                                  .users
                                                                  .map((user) => user
                                                                      .entityID
                                                                      .toString())
                                                                  .toList());
                                                        }
                                                      },
                                                      style: TextStyle(
                                                          fontSize:
                                                              CLType.caption,
                                                          color: p.text),
                                                      decoration: InputDecoration(
                                                          contentPadding:
                                                              EdgeInsets.only(
                                                                  top: 6,
                                                                  bottom: 6,
                                                                  left: 8,
                                                                  right: 8),
                                                          hintText:
                                                              'Write a message....',
                                                          hintStyle: TextStyle(
                                                              color: p.text3),
                                                          border:
                                                              InputBorder.none),
                                                    ),
                                                  ),
                                          )),
                                          SizedBox(
                                            width: 0,
                                          ),
                                          // A bar-high box, so the button sits
                                          // on the bottom line like the ones on
                                          // the left as the field grows.
                                          SizedBox(
                                            height: 55,
                                            child: Center(
                                              child: !_conversationReady
                                                  ? _controlSkeletonBox()
                                                  : ConstrainedBox(
                                                      constraints:
                                                          BoxConstraints(
                                                              maxWidth: 45,
                                                              maxHeight: 40),
                                                      child: ElevatedButton(
                                                          key: ValueKey(
                                                              "${combinedPendingAndMessagesList.length}_${pendingMessagesList.length}_${conversationContentList.length}"),
                                                          style: ElevatedButton.styleFrom(
                                                              backgroundColor:
                                                                  Colors
                                                                      .transparent,
                                                              elevation: 0,
                                                              padding: EdgeInsets
                                                                  .only(
                                                                      top: 0,
                                                                      bottom: 0,
                                                                      left: 0,
                                                                      right:
                                                                          0)),
                                                          onPressed: () {
                                                            if (conversationInfo ==
                                                                null) {
                                                              return;
                                                            }
                                                            final hasText =
                                                                messageValue
                                                                    .trim()
                                                                    .isNotEmpty;
                                                            final hasFiles =
                                                                _stagedFiles
                                                                    .isNotEmpty;
                                                            if (!hasText &&
                                                                !hasFiles) {
                                                              return;
                                                            }

                                                            // Captured before either send
                                                            // call - sendMessageProcess
                                                            // resets isReplying via
                                                            // setState synchronously (the
                                                            // part of an async function
                                                            // before its first await runs
                                                            // immediately), so reading
                                                            // isReplying again afterward
                                                            // for the files send would see
                                                            // it already cleared.
                                                            final wasReplying =
                                                                isReplying
                                                                    .isReply;
                                                            final replyingToId =
                                                                isReplying
                                                                    .replyingTo;

                                                            if (hasText) {
                                                              sendMessageProcess(
                                                                  state
                                                                      .userAuth
                                                                      .user
                                                                      .entityId,
                                                                  widget
                                                                      .conversationId,
                                                                  conversationInfo!
                                                                      .users
                                                                      .map((user) =>
                                                                          user
                                                                              .entityID)
                                                                      .toList(),
                                                                  "text",
                                                                  conversationInfo
                                                                          ?.type
                                                                      as String,
                                                                  messageValue,
                                                                  wasReplying,
                                                                  replyingToId);
                                                            }
                                                            if (hasFiles) {
                                                              final filesToSend =
                                                                  _stagedFiles;
                                                              setState(() =>
                                                                  _stagedFiles =
                                                                      []);
                                                              sendFilesProcess(
                                                                  state
                                                                      .userAuth
                                                                      .user
                                                                      .entityId,
                                                                  widget
                                                                      .conversationId,
                                                                  conversationInfo
                                                                          ?.type
                                                                      as String,
                                                                  filesToSend,
                                                                  wasReplying,
                                                                  replyingToId);
                                                            }
                                                            StoreProvider.of<
                                                                        AppState>(
                                                                    context)
                                                                .dispatch(
                                                                    DispatchModel(
                                                                        setIsUsingReplyAssistT,
                                                                        false));
                                                            StoreProvider.of<
                                                                        AppState>(
                                                                    context)
                                                                .dispatch(
                                                                    DispatchModel(
                                                                        clearReplyAssistContextT,
                                                                        []));
                                                          },
                                                          child: Center(
                                                            child: Icon(
                                                              Icons
                                                                  .send_rounded,
                                                              color: _accentFor(
                                                                  cl(context)),
                                                              size: 24,
                                                            ),
                                                          )),
                                                    ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      converter: (store) => (
        userAuth: store.state.userAuth,
        isUsingReplyAssist: store.state.isUsingReplyAssist,
        replyAssistContext: store.state.replyAssistContext,
      ),
    );
  }
}

/// The "back to the newest message" affordance.
///
/// A widget rather than a method so it rebuilds on its own and carries its own
/// entrance: the conversation's build is large, and animating a fade inside it
/// would tie the animation's frames to that whole subtree.
///
/// NOT a FloatingActionButton. A FAB is the screen's primary action and sizes
/// and elevates itself accordingly; this is a quiet way back to where you
/// were, and it sits above a composer that already owns the bottom of the
/// screen.
class _JumpToBottomButton extends StatelessWidget {
  const _JumpToBottomButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = cl(context);

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      builder: (context, value, child) => Opacity(
        opacity: value,
        // Rises the last few pixels into place. Appearing fully formed reads
        // as a repaint glitch; arriving reads as a thing that showed up.
        child: Transform.translate(
            offset: Offset(0, 8 * (1 - value)), child: child),
      ),
      child: Material(
        color: p.surface,
        shape: const CircleBorder(),
        // Enough lift to read as floating over the transcript rather than as a
        // bubble in it - the shadow does the layering the flat surface colour
        // cannot.
        elevation: 4,
        shadowColor: Colors.black.withValues(alpha: 0.3),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 38,
            height: 38,
            child: Icon(Icons.keyboard_arrow_down_rounded,
                size: 24, color: p.text),
          ),
        ),
      ),
    );
  }
}
