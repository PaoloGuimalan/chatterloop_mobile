import 'package:chatterloop_app/core/reusables/widgets/message_reactions_dialog.dart';
import 'package:chatterloop_app/core/reusables/widgets/event_announcement_card.dart';
import 'package:chatterloop_app/core/reusables/widgets/reactions_sheet.dart';
import 'package:chatterloop_app/models/user_models/user_contacts_model.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/redux/state.dart';
import 'package:chatterloop_app/core/redux/types.dart';
import 'package:chatterloop_app/core/requests/conversations_api.dart';
import 'package:chatterloop_app/core/reusables/players/voice_message_player.dart';
import 'package:chatterloop_app/core/reusables/widgets/link_preview_card.dart';
import 'package:chatterloop_app/core/reusables/widgets/media_viewer.dart';
import 'package:chatterloop_app/core/reusables/widgets/post_video_widget.dart';
import 'package:chatterloop_app/core/reusables/widgets/reply_target_card.dart';
import 'package:chatterloop_app/core/reusables/widgets/report_sheet.dart';
import 'package:chatterloop_app/core/utils/message_format.dart';
import 'package:chatterloop_app/core/utils/media_downloader.dart';
import 'package:chatterloop_app/core/utils/system_entity.dart';
import 'package:chatterloop_app/models/messages_models/message_attachment_model.dart';
import 'package:chatterloop_app/models/http_models/request_models.dart';
import 'package:chatterloop_app/models/messages_models/message_content_model.dart';
import 'package:chatterloop_app/models/messages_models/message_item_model.dart';
import 'package:chatterloop_app/models/messages_models/reply_target_model.dart';
import 'package:chatterloop_app/models/redux_models/dispatch_model.dart';
import 'package:chatterloop_app/models/util_models/conversation_utils_model.dart';
import 'package:chatterloop_app/core/ui/cl_alerts.dart';
import 'package:emoji_picker_flutter/emoji_picker_flutter.dart';
import 'package:flutter/material.dart';
import 'package:chatterloop_app/core/reusables/widgets/chat_photo.dart';
import 'package:flutter/services.dart';
import 'package:flutter_redux/flutter_redux.dart';
import 'package:go_router/go_router.dart';

/// Mirrors webapp's EmojiPickerHandler.tsx QUICK_REACTIONS exactly. The
/// "more emojis" affordance is NOT in this list - the package renders every
/// entry here as plain emoji-sized Text, so a "➕" character here always
/// reads as a mismatched, low-res emoji rather than an app icon. It lives
/// instead as a real Material icon in the context-menu row below (see
/// _menuItemsFor), which the package renders as an actual Icon widget.
const List<String> _quickReactions = ['👍', '❤️', '😆', '😮', '😢', '😡'];

/// The long-press menu for one message, in the order it is drawn.
///
/// Spelled out here rather than spreading kDefaultMessageMenuItems: that list
/// put Delete third and offered it unconditionally. Order is now
///
///   Reply · Copy · React · (Delete | Report)
///
/// with the destructive entry always last. The two are mutually exclusive and
/// both key off authorship:
///
///   Delete  YOURS only. /m/deletemessage rejects a message you didn't send
///           ("You do not own this message"), so offering it on someone
///           else's was an action that could only ever fail.
///   Report  everyone ELSE's. A message report resolves to its sender's
///           entity, so reporting your own would be reporting yourself.
///
/// "React" is a real Icon(Icons.add_reaction_outlined) rather than an emoji
/// character - the package renders every label's icon as an Icon widget, and
/// a "➕" glyph here reads as a mismatched, low-res emoji.
List<MenuItem> _menuItemsFor({
  required bool isOwnMessage,
  required bool isCopyable,
  required bool isDownloadable,
}) =>
    [
      const MenuItem(label: 'Reply', icon: Icons.reply),
      // Off for a system notice and for an empty message - see _isCopyable.
      // An entry that cannot do anything is the state this one was already in
      // for every message, and it is the thing being fixed.
      if (isCopyable) const MenuItem(label: 'Copy', icon: Icons.copy),
      const MenuItem(label: 'React', icon: Icons.add_reaction_outlined),
      // Anything with a file behind it - a photo, a video, a voice message, a
      // document. The bubble itself only offers this for the types where a
      // button fits (the file card, and the viewer a photo/video opens into),
      // so for a voice message this menu is the ONLY way to save it.
      if (isDownloadable)
        const MenuItem(label: 'Save', icon: Icons.download_rounded),
      if (isOwnMessage)
        const MenuItem(
          label: 'Delete',
          icon: Icons.delete_forever,
          isDestructive: true,
        ),
      if (!isOwnMessage)
        const MenuItem(
          label: 'Report',
          icon: Icons.report,
          // Red, like Delete - every LABELLED report entry in the app is.
          isDestructive: true,
        ),
    ];

/// The 20px-tall rounded pill under a message, based on webapp's
/// cl-message-reaction-pill.
///
/// Deviates from web in one way, deliberately: reactions are GROUPED by emoji
/// with a count instead of repeating the glyph. Ten thumbs-up used to render
/// as ten identical emoji clipped at 100px, which read as noise and told you
/// nothing - "👍 10" says the same thing in less space. Web still repeats
/// them; this is the better behaviour, not a parity gap to close.
///
/// Distinct emoji past 3 collapse into a "+N" badge counting the REMAINING
/// REACTIONS, not the remaining emoji kinds - the number people read it as.
/// Collapses cosmetic code-point differences so the same visible emoji groups
/// as one: drops the U+FE0F variation selector and any skin-tone modifier
/// (U+1F3FB-U+1F3FF). ZWJ sequences are left alone - those join genuinely
/// different emoji and must not be flattened.
String normalizeEmojiKey(String emoji) => emoji
    .replaceAll('\uFE0F', '')
    .replaceAll(RegExp(r'[\u{1F3FB}-\u{1F3FF}]', unicode: true), '');

Widget buildReactionPill(List<ReactionItem> reactions, CLPalette p) {
  // Insertion-ordered so the pill does not reshuffle as reactions arrive.
  // Keyed on the NORMALIZED emoji but displaying the first glyph seen: two
  // clients can send the same emoji with different code points - a heart with
  // a U+FE0F variation selector vs a bare one, or the same hand with
  // different skin-tone modifiers. They render identically, so grouping on
  // the raw string left what looked like duplicates sitting side by side.
  final counts = <String, int>{};
  final glyphs = <String, String>{};
  for (final reaction in reactions) {
    final emoji = reaction.emoji?.toString() ?? "";
    if (emoji.isEmpty) continue;
    final key = normalizeEmojiKey(emoji);
    counts[key] = (counts[key] ?? 0) + 1;
    glyphs.putIfAbsent(key, () => emoji);
  }

  const maxDistinct = 3;
  final shown = counts.entries.take(maxDistinct).toList();
  final hiddenReactions = counts.entries
      .skip(maxDistinct)
      .fold<int>(0, (sum, entry) => sum + entry.value);

  return Container(
    height: 20,
    constraints: const BoxConstraints(maxWidth: 110),
    padding: const EdgeInsets.symmetric(horizontal: 6),
    decoration: BoxDecoration(
      color: p.surface,
      border: Border.all(color: p.border2, width: 1),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: ClipRect(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final entry in shown)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Emoji glyph sized to its container - not a CLType step.
                        Text(glyphs[entry.key] ?? entry.key,
                            style: const TextStyle(fontSize: 12)),
                        // The count is dropped at 1: "👍 1" is just noise.
                        if (entry.value > 1) ...[
                          const SizedBox(width: 2),
                          Text(
                            "${entry.value}",
                            style: TextStyle(
                                fontSize: CLType.meta, color: p.text2),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (hiddenReactions > 0)
          Padding(
            padding: const EdgeInsets.only(left: 3),
            child: Text(
              "+$hiddenReactions",
              style: TextStyle(fontSize: CLType.meta, color: p.text2),
            ),
          ),
      ],
    ),
  );
}

class MessageContentWidget extends StatefulWidget {
  final MessageContent messageContent;

  /// Whether this message opens / closes its sender's run (see
  /// utils/message_runs). In a group-like conversation the first message of a
  /// run carries the sender's name and the last carries their avatar; every
  /// message in the run is indented to line up with the others.
  final bool startsRun;
  final bool endsRun;
  final String currentUserID;
  final void Function(bool, String) onPressed;

  /// Resolves an entity id (message.sender) to a display name - "You" for
  /// the current user, otherwise looked up from conversationInfo.usersWithInfo,
  /// falling back to the raw id if that hasn't loaded yet/has no match.
  /// Read directly from widget.* at build time rather than cached in
  /// initState, since conversationInfo only arrives after messages already
  /// have (see conversation_view.dart's _startLoading sequencing).
  final String Function(String entityId) resolveSenderName;

  /// Resolves an entity id (message.sender) to its conversationInfo member,
  /// for the sender avatar's picture, kind and profile route. Null, or a null
  /// result, still draws the avatar - from the name, with no tap target.
  final UsersContactPreview? Function(String entityId)? resolveSenderMember;

  /// The conversation's actual type, from conversationMetaData - not
  /// messageContent.conversationType, which is set per-message by whichever
  /// client/code path created it and isn't reliably "single" even for a
  /// single/DM conversation (was letting the sender-name header row below
  /// render for DMs when it should only show in group/channel threads).
  final bool isSingleConversation;

  /// Needed to submit reactions (POST /m/addreaction requires it alongside
  /// the messageID) - not used for anything else in this widget.
  final String conversationID;

  /// The conversation's participants, used ONLY to highlight mentions.
  ///
  /// Chat mentions are plain text - nothing is stored alongside the message -
  /// so "@anna" is only a mention if Anna is actually in this conversation.
  /// That is why the list has to reach down here rather than being derived
  /// from the message itself. Empty means nothing is highlighted, which is the
  /// correct fallback before the conversation info has loaded.
  final List<UsersContactPreview> mentionMembers;

  /// Command names available in this conversation. Only these are highlighted
  /// in message text - see chat_commands.splitLeadingCommand.
  final Set<String> commandNames;

  const MessageContentWidget(
      {super.key,
      required this.messageContent,
      this.startsRun = true,
      this.endsRun = true,
      required this.currentUserID,
      required this.onPressed,
      required this.resolveSenderName,
      this.resolveSenderMember,
      required this.isSingleConversation,
      required this.conversationID,
      this.mentionMembers = const [],
      this.commandNames = const {}});

  @override
  MessageContentWidgetState createState() => MessageContentWidgetState();
}

class MessageContentWidgetState extends State<MessageContentWidget> {
  late MessageContent _messageContent;
  late String _currentUserID;
  late void Function(bool, String) _onPressed;

  bool isChecked = false;

  /// The replied-to message, if there genuinely is one. replyedmessage
  /// defaults to [] (not null) whenever the server's $lookup found nothing
  /// (e.g. the original was deleted, or isReply is true but the reference
  /// never resolved) - a bare `replyedmessage?[0]` still throws in that
  /// case since ?[] only guards a null receiver, not an empty list, so
  /// every reply-preview access below goes through this instead.
  MessageContent? get _repliedTo {
    final list = _messageContent.replyedmessage;
    return (list != null && list.isNotEmpty) ? list[0] : null;
  }

  /// What this message replies to when that is NOT a message - a post sent
  /// into the chat, or a reply to a moment or a thought. Message replies stay
  /// on [_repliedTo] and the quote they have always had.
  ReplyTarget? get _nonMessageTarget {
    final target = _messageContent.replyedtarget;
    return (_messageContent.isReply && target != null && !target.isMessage)
        ? target
        : null;
  }

  /// The quoted message's text - or, when it had none because it was only a
  /// sent post / a moment or thought reply, the server's label for it
  /// ("Sent a post"), so the quote is not an empty bubble.
  String get _quotedContent {
    final content = (_repliedTo?.content ?? "").toString();
    final target = _messageContent.replyedtarget;
    if (content.trim().isEmpty &&
        _repliedTo?.messageType == "text" &&
        target != null &&
        target.isMessage &&
        (target.text ?? "").isNotEmpty) {
      return target.text!;
    }
    return content;
  }

  /// A sent post / moment reply / thought reply with no text of its own:
  /// the card IS the message, so no empty bubble is drawn under it (it
  /// showed as a thin blue pill), and long-press acts on the card.
  bool get _isCardOnly => _ownCard != null;

  /// A post message that arrived without its card (an older server): a text
  /// bubble saying what it was, never the raw post id as a "file".
  bool get _isBarePostMessage =>
      _messageContent.messageType == "post" && _messageContent.sentPost == null;
  String get _bubbleContent => _isBarePostMessage
      ? sentPostSummary(_messageContent.postType)
      : _messageContent.content;
  String get _bubbleType =>
      _isBarePostMessage ? "text" : _messageContent.messageType;

  /// The card that IS this message: a post message's (messageType "post", a
  /// post sent with no note), or - for sends stored the older way, an empty
  /// text reply - the post / moment / thought it replied to.
  ReplyTarget? get _ownCard {
    if (_messageContent.isDeleted == true) return null;
    if (_messageContent.messageType == "post") return _messageContent.sentPost;
    final legacy = _nonMessageTarget;
    if (legacy != null &&
        _messageContent.messageType == "text" &&
        _messageContent.content.toString().trim().isEmpty) {
      return legacy;
    }
    return null;
  }

  /// [asMessage]: the card IS this message (a post sent with no note) - drawn
  /// at full strength, with the message's reactions pill on its lower edge
  /// the way a bubble carries it.
  Widget _replyTargetBlock(ReplyTarget target, {bool asMessage = false}) {
    final isOwnReply = _messageContent.sender == _currentUserID;
    final reactions = _messageContent.reactions;
    return Column(
      children: [
        Row(
          mainAxisAlignment:
              isOwnReply ? MainAxisAlignment.end : MainAxisAlignment.start,
          children: [
            Flexible(
              child: Padding(
                padding: EdgeInsets.only(left: 7, right: 7, bottom: 7),
                child: Text(
                  replyTargetLabel(target, currentEntityId: _currentUserID),
                  style: TextStyle(
                      fontSize: CLType.caption,
                      color: cl(context).text2,
                      fontWeight: FontWeight.bold),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
        ReplyTargetCard(
          target: target,
          alignEnd: isOwnReply,
          asMessage: asMessage,
          embedPost: true,
        ),
        if (asMessage && reactions != null && reactions.isNotEmpty)
          Row(
            mainAxisAlignment:
                isOwnReply ? MainAxisAlignment.end : MainAxisAlignment.start,
            children: [
              Transform.translate(
                offset: const Offset(0, -10),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: GestureDetector(
                    onTap: _openReactionsSheet,
                    child: buildReactionPill(reactions, cl(context)),
                  ),
                ),
              ),
            ],
          )
        else
          const SizedBox(height: 4),
      ],
    );
  }

  @override
  void initState() {
    super.initState();
    _messageContent = widget.messageContent;
    _currentUserID = widget.currentUserID;
    _onPressed = widget.onPressed;
  }

  @override
  void didUpdateWidget(MessageContentWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The cached fields above go stale on rebuild otherwise - ListView.builder
    // can reuse this State for a different index's message content.
    _messageContent = widget.messageContent;
    _currentUserID = widget.currentUserID;
    _onPressed = widget.onPressed;
  }

  /// Shared reply-assist checkbox handler - was copy-pasted near-identically
  /// across every content-type branch (text/image/video/audio/file/etc.)
  /// in this widget's build method.
  void _handleReplyAssistToggle(bool? value, bool isParentSenderCurrentUser) {
    if (value != null) {
      final replyContext = ReplyAssistContext(
          isParentSenderCurrentUser, _messageContent.messageID);
      StoreProvider.of<AppState>(context).dispatch(DispatchModel(
          value ? setReplyAssistContextT : removeReplyAssistContextT,
          replyContext));
    }
    setState(() {
      isChecked = value!;
    });
  }

  /// Matches webapp's EmojiPickerHandler.tsx applyReaction: optimistically
  /// appends locally, then fires the request - no rollback on failure there
  /// either, just a console.log, so this doesn't roll back locally on error.
  /// The emoji this user currently has on this message, if any.
  String? get _myReactionEmoji {
    final me = StoreProvider.of<AppState>(context).state.userAuth.user.entityId;
    final mine = _messageContent.reactions?.where((r) => r.entityID == me);
    return (mine != null && mine.isNotEmpty)
        ? mine.first.emoji?.toString()
        : null;
  }

  /// Tapping the pill opens the list of who reacted - webapp parity with
  /// ReactionsModal. Your own row removes your reaction, which goes through
  /// the same toggle path as picking it again.
  void _openReactionsSheet() {
    final reactions = _messageContent.reactions;
    if (reactions == null || reactions.isEmpty) return;

    showMessageReactionsSheet(
      context,
      reactions: reactions,
      reactorsInfo: _messageContent.reactionsWithInfo ?? const [],
      selfEntityID:
          StoreProvider.of<AppState>(context).state.userAuth.user.entityId,
      onRemoveOwn: () {
        final mine = _myReactionEmoji;
        // Re-submitting the emoji you already have is the remove path, so
        // this reuses the toggle rather than duplicating the request.
        if (mine != null) _submitReaction(mine);
      },
    );
  }

  void _submitReaction(String emoji) {
    final userAuth = StoreProvider.of<AppState>(context).state.userAuth.user;
    // userID here means the user_account row id, NOT the entity id and NOT
    // the username, despite how easy it is to assume otherwise - confirmed
    // against server/routes/users/index.js's reactionsWithInfo query, which
    // does `id AS "userID"` (id is user_account's primary key), and against
    // webapp's ContentHandler.tsx, which joins raw reactions to that lookup
    // by `t2.userID === t1.userID`. Sending the username or entity id here
    // silently breaks that join server-side, so webapp can never resolve
    // the reactor's name/avatar even though the emoji itself still shows.
    final previous = _messageContent.reactions;
    final mine = previous?.where((r) => r.entityID == userAuth.entityId);
    final myEmoji = (mine != null && mine.isNotEmpty) ? mine.first.emoji : null;

    // Tapping the emoji you already have undoes it; a different one swaps it.
    // Matches webapp's toggleMyReaction.
    final next = myEmoji == emoji ? null : emoji;

    // Optimistic, and a REPLACE not an append: drop my existing reaction
    // before adding the new one. The old /m/addreaction route only ever
    // pushed, which is how a message ended up carrying two reactions from the
    // same person.
    setState(() {
      final withoutMine = [
        ...?previous?.where((r) => r.entityID != userAuth.entityId),
      ];
      _messageContent.reactions = next == null
          ? withoutMine
          : [
              ...withoutMine,
              ReactionItem(userAuth.id, "", next, "", false, [], "", "",
                  userAuth.entityId),
            ];
    });

    ConversationsApi()
        .setMessageReactionRequest(
      conversationID: widget.conversationID,
      messageID: _messageContent.messageID,
      userID: userAuth.id,
      emoji: next,
    )
        .then((ok) {
      // Restore on failure - the old code fired and forgot, so a failed
      // reaction stayed on screen until the thread was reloaded.
      if (!ok && mounted) {
        setState(() => _messageContent.reactions = previous);
      }
    });
  }

  /// Matches webapp's MessageOptions.tsx DeleteMessageProcess: fires the
  /// request with no confirmation dialog and no optimistic local removal -
  /// the server enforces sender-only ownership itself, and the visible
  /// "Message deleted" placeholder only appears once the isDeleted flag
  /// round-trips back through the messages_list SSE event handled in
  /// conversation_view.dart.
  void _deleteMessage(String messageID) {
    ConversationsApi().deleteMessageRequest(
        IDeleteMessageRequest(widget.conversationID, messageID));
  }

  /// Triggered from the context menu's "React" item (a real Icon, not an
  /// emoji character) - matches webapp's EmojiPickerHandler switching from
  /// its quick-reaction bar to a full emoji picker.
  void _showFullEmojiPicker(BuildContext context) {
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      builder: (context) => SizedBox(
        height: 380,
        child: EmojiPicker(
          onEmojiSelected: (category, emoji) {
            Navigator.of(context).pop();
            _submitReaction(emoji.emoji);
          },
        ),
      ),
    );
  }

  /// Report this message. Sends the MESSAGE id - the server looks the message
  /// up and resolves its sender's entity, so the report lands on whoever sent
  /// it without this widget having to know who that is.
  ///
  /// True when this message has a real file behind it, i.e. anything but a
  /// plain text bubble and the centred system "notif" line. Deliberately NOT a
  /// list of known media types: the server resolves the real mimetype on
  /// upload, so a message can arrive as "application/pdf", "image/heic" or
  /// anything else a user picked - and every one of those is downloadable.
  bool get _isDownloadable =>
      _messageContent.messageType != "text" &&
      _messageContent.messageType != "notif" &&
      _messageContent.messageType != "event" &&
      _messageContent.isDeleted != true &&
      _messageContent.content.trim().isNotEmpty;

  /// Fetches an attachment and files it away on the device. Fire-and-forget:
  /// it keeps running after this bubble (or the whole conversation) is gone,
  /// and reports where the file landed through the app-wide messenger.
  void _downloadAttachment(String content, String messageType,
      [MessageAttachment? attachment]) {
    MediaDownloader.instance.download(
      chatMediaUrl(content, attachment),
      mimeType: attachment?.mime ?? messageType,
      fileName: attachment == null
          ? null
          : chatMediaFileName(content, attachment: attachment),
    );
  }

  /// What "Copy" puts on the clipboard.
  ///
  /// A text message copies its words. Anything with a file behind it copies
  /// the file's URL - that is the only thing about such a message that can BE
  /// text, and a link is what someone reaching for Copy on a photo wants. It
  /// goes through [chatMediaUrl], the attachment's link, rather than the raw
  /// stored value.
  ///
  /// A system notice ("notif") is excluded by [_isCopyable] rather than
  /// handled here - it is the app talking, not a message anyone wrote.
  String get _copyText => switch (_messageContent.messageType) {
        "text" => _messageContent.content,
        "event" =>
          _messageContent.isSharedEvent && _messageContent.event != null
              ? _messageContent.content
              : '',
        _ => chatMediaUrl(_messageContent.content, _messageContent.attachment),
      };

  /// Whether the menu offers Copy at all. There is nothing to put on a
  /// clipboard for an empty message or a system notice.
  bool get _isCopyable =>
      _messageContent.messageType != "notif" &&
      _messageContent.isDeleted != true &&
      _copyText.trim().isNotEmpty;

  /// Was never wired - the menu entry rendered and did nothing when tapped,
  /// which is worse than not offering it.
  ///
  /// The dialog has already closed by the time this runs (see
  /// CLMessageReactionsDialog's _handleMenuTap, which pops before calling
  /// back), so the confirmation lands on the conversation rather than behind a
  /// full-screen overlay. Confirmed at all because a clipboard write is
  /// completely invisible otherwise: nothing on screen changes, and the only
  /// way to find out whether it worked is to go and paste it somewhere.
  Future<void> _copyMessage() async {
    await Clipboard.setData(ClipboardData(text: _copyText));
    if (!mounted) return;
    CLAlerts.show(
        _messageContent.messageType == "text" ||
                _messageContent.messageType == "event"
            ? "Message copied"
            : "Link copied",
        type: CLAlertType.success);
  }

  /// Opens one attachment full screen.
  ///
  /// A single-item viewer rather than a gallery of the thread's media: a
  /// conversation's attachments are spread across separate messages with no
  /// ordering a carousel could honour, unlike a post's, which are one set.
  void _openInViewer(String content, String messageType) {
    openMediaViewer(
      context,
      [
        MediaViewerItem(
          source: content,
          isVideo: messageType.contains("video"),
          mimeType: messageType,
        )
      ],
      0,
    );
  }

  /// Fires after the long-press dialog has already popped itself (see
  /// _handleMenuTap), so the sheet opens onto the thread rather than on top of
  /// a dialog that is mid-dismissal.
  void _reportMessage(BuildContext context) {
    showReportSheet(
      context,
      targetType: ReportTargetType.message,
      targetId: _messageContent.messageID,
    );
  }

  Color getColor(Set<WidgetState> states) {
    const Set<WidgetState> interactiveStates = <WidgetState>{
      WidgetState.pressed,
      WidgetState.hovered,
      WidgetState.focused,
    };
    if (states.any(interactiveStates.contains)) {
      return CLAccent.of(context);
    }
    return isChecked ? CLAccent.of(context) : Colors.white;
  }

  Widget _textBubble(String content, bool isCurrentUser) {
    final p = cl(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 270),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: isCurrentUser ? CLAccent.of(context) : p.border2,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 10),
          child: buildFormattedMessage(
            source: content,
            members: widget.mentionMembers,
            commands: widget.commandNames,
            style: MessageFormatStyle(
              base: TextStyle(
                  fontSize: CLType.title,
                  color: isCurrentUser ? Colors.white : p.text),
              mentionColor:
                  isCurrentUser ? Colors.white : CLAccent.textOf(context),
            ),
          ),
        ),
      ),
    );
  }

  Widget _eventMessage(bool own,
      {required bool showOptions, required bool showReactions}) {
    final message = _messageContent;
    final id = message.eventId;
    final note = message.isSharedEvent && message.event != null
        ? message.content.trim()
        : '';
    final p = cl(context);
    final card = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          own ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        if (id == null || id.isEmpty)
          const EventAnnouncementStatus('Event unavailable')
        else
          EventMessageAnnouncement(
            eventId: id,
            hasSnapshot: message.hasEventSnapshot,
            event: message.event,
            showActions: showOptions,
          ),
        if (note.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: _textBubble(note, own),
          ),
        if (showReactions)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: GestureDetector(
                onTap: _openReactionsSheet,
                child: buildReactionPill(message.reactions!, p)),
          ),
      ],
    );
    if (!showOptions) {
      return Align(
          alignment: own ? Alignment.centerRight : Alignment.centerLeft,
          child: card);
    }

    Widget action(IconData glyph, String label, VoidCallback run) => IconButton(
          constraints: const BoxConstraints.tightFor(width: 34, height: 40),
          padding: EdgeInsets.zero,
          tooltip: label,
          onPressed: run,
          icon: Icon(glyph, size: 19, color: p.text2),
        );
    final reply = action(Icons.reply, 'Reply to message',
        () => _onPressed(true, message.messageID));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5),
      child: Row(
        mainAxisAlignment:
            own ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: [
          if (own) ...[
            action(Icons.delete, 'Delete message',
                () => _deleteMessage(message.messageID)),
            reply,
          ],
          Flexible(child: card),
          if (!own) reply,
        ],
      ),
    );
  }

  Widget messageTypeSwitch(
      String content,
      String messageType,
      String messageID,
      bool isParentSenderCurrentUser,
      bool isCurrentUser,
      bool isReply,
      bool isHoverPreview,
      bool isMarkingEnabled,
      {MessageAttachment? attachment}) {
    final p = cl(context);

    // Reactions belong to the REAL bubble only. Both preview modes render a
    // copy of a message: the long-press hero preview (isHoverPreview) and the
    // quoted snippet above a reply (isReply - which means "rendering AS a reply
    // preview", not "this message is a reply"). The reply case was doubly
    // wrong, because these fields are the OUTER message's - so the snippet
    // showed the replying message's reactions attached to the quoted one.
    //
    // The inline delete/reply icons beside a bubble are dropped in BOTH for the
    // same reason, plus one of its own: the long-press preview already offers
    // Reply and Delete in the menu right below it, so the icons were a second
    // copy of two actions - and the Expanded holding them took ~80px from a
    // bubble that only has the dialog's width to work with. A file card, capped
    // at 270, then overflowed a 360px phone by 40.
    final showReactions = !isReply &&
        !isHoverPreview &&
        (_messageContent.reactions?.isNotEmpty ?? false);

    if (messageType == 'event') {
      return _eventMessage(isCurrentUser,
          showOptions: !isReply && !isHoverPreview,
          showReactions: showReactions);
    }

    if (messageType == "text") {
      return Row(
        mainAxisAlignment:
            isCurrentUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: [
          !isMarkingEnabled && !isHoverPreview
              ? !isParentSenderCurrentUser
                  ? SizedBox(
                      width: 0,
                    )
                  : Expanded(
                      child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      mainAxisSize: MainAxisSize.max,
                      children: [
                        isReply
                            ? SizedBox(
                                height: 0,
                              )
                            : ConstrainedBox(
                                constraints:
                                    BoxConstraints(maxWidth: 40, maxHeight: 40),
                                child: ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.transparent,
                                        elevation: 0,
                                        padding: EdgeInsets.only(
                                            top: 0,
                                            bottom: 0,
                                            left: 0,
                                            right: 0)),
                                    onPressed: () => _deleteMessage(messageID),
                                    child: Center(
                                      child: Icon(
                                        Icons.delete,
                                        color: Color(0xFF565656),
                                        size: 18,
                                      ),
                                    )),
                              ),
                        isReply
                            ? SizedBox(
                                height: 0,
                              )
                            : ConstrainedBox(
                                constraints:
                                    BoxConstraints(maxWidth: 40, maxHeight: 40),
                                child: ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.transparent,
                                        elevation: 0,
                                        padding: EdgeInsets.only(
                                            top: 0,
                                            bottom: 0,
                                            left: 0,
                                            right: 0)),
                                    onPressed: () {
                                      _onPressed(true, messageID);
                                    },
                                    child: Center(
                                      child: Icon(
                                        Icons.reply,
                                        color: Color(0xFF565656),
                                        size: 20,
                                      ),
                                    )),
                              )
                      ],
                    ))
              : SizedBox(
                  width: 0,
                ),
          SizedBox(
            width: 5,
          ),
          isMarkingEnabled
              ? isParentSenderCurrentUser
                  ? SizedBox(
                      width: 0,
                    )
                  : Checkbox(
                      side: BorderSide(
                        color: CLAccent.of(context),
                        width: 1,
                      ),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(40)),
                      checkColor: Colors.white,
                      fillColor: WidgetStateProperty.resolveWith(getColor),
                      value: isChecked,
                      visualDensity:
                          const VisualDensity(horizontal: -2.0, vertical: -2.0),
                      onChanged: (bool? value) => _handleReplyAssistToggle(
                          value, isParentSenderCurrentUser),
                    )
              : SizedBox(
                  width: 0,
                ),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 270),
            child: Column(
              crossAxisAlignment: isParentSenderCurrentUser
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                _textBubble(content, isCurrentUser),
                // Only on the full render, not the condensed reply-preview
                // snippet (isReply here means "rendering as a reply
                // preview", not "this message is a reply") - matches
                // webapp's ContentHandler.tsx, which only shows
                // LinkPreviewCard on the real message bubble.
                if (!isReply && _messageContent.linkPreview != null)
                  LinkPreviewCard(preview: _messageContent.linkPreview),
                showReactions
                    ? Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: GestureDetector(
                          onTap: _openReactionsSheet,
                          child:
                              buildReactionPill(_messageContent.reactions!, p),
                        ),
                      )
                    : SizedBox(
                        height: 0,
                      )
              ],
            ),
          ),
          isMarkingEnabled
              ? !isParentSenderCurrentUser
                  ? SizedBox(
                      width: 0,
                    )
                  : Checkbox(
                      side: BorderSide(
                        color: CLAccent.of(context),
                        width: 1,
                      ),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(40)),
                      checkColor: Colors.white,
                      fillColor: WidgetStateProperty.resolveWith(getColor),
                      value: isChecked,
                      visualDensity:
                          const VisualDensity(horizontal: -2.0, vertical: -2.0),
                      onChanged: (bool? value) => _handleReplyAssistToggle(
                          value, isParentSenderCurrentUser),
                    )
              : SizedBox(
                  width: 0,
                ),
          SizedBox(
            width: 5,
          ),
          !isMarkingEnabled && !isHoverPreview
              ? isParentSenderCurrentUser
                  ? SizedBox(
                      width: 0,
                    )
                  : Expanded(
                      child: Row(
                      mainAxisAlignment: MainAxisAlignment.start,
                      mainAxisSize: MainAxisSize.max,
                      children: [
                        isReply
                            ? SizedBox(
                                height: 0,
                              )
                            : Flexible(
                                // Shrinks rather than overflows when a
                                // group's sender avatar column and a
                                // full-width bubble leave it less than
                                // its 40px on a narrow phone.
                                child: ConstrainedBox(
                                constraints:
                                    BoxConstraints(maxWidth: 40, maxHeight: 40),
                                child: ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.transparent,
                                        elevation: 0,
                                        padding: EdgeInsets.only(
                                            top: 0,
                                            bottom: 0,
                                            left: 0,
                                            right: 0)),
                                    onPressed: () {
                                      _onPressed(true, messageID);
                                    },
                                    child: Center(
                                      child: Icon(
                                        Icons.reply,
                                        color: Color(0xFF565656),
                                        size: 20,
                                      ),
                                    )),
                              ))
                      ],
                    ))
              : SizedBox(
                  width: 0,
                )
        ],
      );
    } else if (messageType == "image") {
      return Row(
        mainAxisAlignment:
            isCurrentUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: [
          !isMarkingEnabled && !isHoverPreview
              ? !isParentSenderCurrentUser
                  ? SizedBox(
                      width: 0,
                    )
                  : Expanded(
                      child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      mainAxisSize: MainAxisSize.max,
                      children: [
                        isReply
                            ? SizedBox(
                                height: 0,
                              )
                            : ConstrainedBox(
                                constraints:
                                    BoxConstraints(maxWidth: 40, maxHeight: 40),
                                child: ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.transparent,
                                        elevation: 0,
                                        padding: EdgeInsets.only(
                                            top: 0,
                                            bottom: 0,
                                            left: 0,
                                            right: 0)),
                                    onPressed: () => _deleteMessage(messageID),
                                    child: Center(
                                      child: Icon(
                                        Icons.delete,
                                        color: Color(0xFF565656),
                                        size: 18,
                                      ),
                                    )),
                              ),
                        isReply
                            ? SizedBox(
                                height: 0,
                              )
                            : ConstrainedBox(
                                constraints:
                                    BoxConstraints(maxWidth: 40, maxHeight: 40),
                                child: ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.transparent,
                                        elevation: 0,
                                        padding: EdgeInsets.only(
                                            top: 0,
                                            bottom: 0,
                                            left: 0,
                                            right: 0)),
                                    onPressed: () {
                                      _onPressed(true, messageID);
                                    },
                                    child: Center(
                                      child: Icon(
                                        Icons.reply,
                                        color: Color(0xFF565656),
                                        size: 20,
                                      ),
                                    )),
                              )
                      ],
                    ))
              : SizedBox(
                  width: 0,
                ),
          SizedBox(
            width: 5,
          ),
          isMarkingEnabled
              ? isParentSenderCurrentUser
                  ? SizedBox(
                      width: 0,
                    )
                  : Checkbox(
                      side: BorderSide(
                        color: CLAccent.of(context),
                        width: 1,
                      ),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(40)),
                      checkColor: Colors.white,
                      fillColor: WidgetStateProperty.resolveWith(getColor),
                      value: isChecked,
                      visualDensity:
                          const VisualDensity(horizontal: -2.0, vertical: -2.0),
                      onChanged: (bool? value) => _handleReplyAssistToggle(
                          value, isParentSenderCurrentUser),
                    )
              : SizedBox(
                  width: 0,
                ),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 270),
            child: Column(
              crossAxisAlignment: isParentSenderCurrentUser
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: double.infinity,
                    ),
                    child: GestureDetector(
                      // The whole tile takes the tap, not just wherever the
                      // picture happens to be painting, including the preview's
                      // placeholder or the margins around a portrait photo.
                      behavior: HitTestBehavior.opaque,
                      // Not on either preview copy of a message: the
                      // long-press hero (isHoverPreview) is a modal whose
                      // whole surface dismisses it, and the quoted snippet
                      // above a reply (isReply) is a pointer to a message, not
                      // the message - tapping it should do what tapping a
                      // quote does, which is nothing.
                      onTap: isReply || isHoverPreview
                          ? null
                          : () => _openInViewer(
                              chatMediaUrl(content, attachment), messageType),
                      child: Container(
                        decoration: BoxDecoration(
                            color: p.surface3,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: p.border2, width: 1)),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Padding(
                            padding: EdgeInsets.all(0),
                            child: ChatPhotoPreview(
                              // The attachment's link, like every other file.
                              source: chatMediaUrl(content, attachment),
                              aspectRatio: attachment?.aspectRatio,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                showReactions
                    ? Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: GestureDetector(
                          onTap: _openReactionsSheet,
                          child:
                              buildReactionPill(_messageContent.reactions!, p),
                        ),
                      )
                    : SizedBox(
                        height: 0,
                      )
              ],
            ),
          ),
          isMarkingEnabled
              ? !isParentSenderCurrentUser
                  ? SizedBox(
                      width: 0,
                    )
                  : Checkbox(
                      side: BorderSide(
                        color: CLAccent.of(context),
                        width: 1,
                      ),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(40)),
                      checkColor: Colors.white,
                      fillColor: WidgetStateProperty.resolveWith(getColor),
                      value: isChecked,
                      visualDensity:
                          const VisualDensity(horizontal: -2.0, vertical: -2.0),
                      onChanged: (bool? value) => _handleReplyAssistToggle(
                          value, isParentSenderCurrentUser),
                    )
              : SizedBox(
                  width: 0,
                ),
          SizedBox(
            width: 5,
          ),
          !isMarkingEnabled && !isHoverPreview
              ? isParentSenderCurrentUser
                  ? SizedBox(
                      width: 0,
                    )
                  : Expanded(
                      child: Row(
                      mainAxisAlignment: MainAxisAlignment.start,
                      mainAxisSize: MainAxisSize.max,
                      children: [
                        isReply
                            ? SizedBox(
                                height: 0,
                              )
                            : Flexible(
                                // Shrinks rather than overflows when a
                                // group's sender avatar column and a
                                // full-width bubble leave it less than
                                // its 40px on a narrow phone.
                                child: ConstrainedBox(
                                constraints:
                                    BoxConstraints(maxWidth: 40, maxHeight: 40),
                                child: ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.transparent,
                                        elevation: 0,
                                        padding: EdgeInsets.only(
                                            top: 0,
                                            bottom: 0,
                                            left: 0,
                                            right: 0)),
                                    onPressed: () {
                                      _onPressed(true, messageID);
                                    },
                                    child: Center(
                                      child: Icon(
                                        Icons.reply,
                                        color: Color(0xFF565656),
                                        size: 20,
                                      ),
                                    )),
                              ))
                      ],
                    ))
              : SizedBox(
                  width: 0,
                )
        ],
      );
    } else if (messageType.contains("video")) {
      return Row(
        mainAxisAlignment:
            isCurrentUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: [
          !isMarkingEnabled && !isHoverPreview
              ? !isParentSenderCurrentUser
                  ? SizedBox(
                      width: 0,
                    )
                  : Expanded(
                      child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      mainAxisSize: MainAxisSize.max,
                      children: [
                        isReply
                            ? SizedBox(
                                height: 0,
                              )
                            : ConstrainedBox(
                                constraints:
                                    BoxConstraints(maxWidth: 40, maxHeight: 40),
                                child: ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.transparent,
                                        elevation: 0,
                                        padding: EdgeInsets.only(
                                            top: 0,
                                            bottom: 0,
                                            left: 0,
                                            right: 0)),
                                    onPressed: () => _deleteMessage(messageID),
                                    child: Center(
                                      child: Icon(
                                        Icons.delete,
                                        color: Color(0xFF565656),
                                        size: 18,
                                      ),
                                    )),
                              ),
                        isReply
                            ? SizedBox(
                                height: 0,
                              )
                            : ConstrainedBox(
                                constraints:
                                    BoxConstraints(maxWidth: 40, maxHeight: 40),
                                child: ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.transparent,
                                        elevation: 0,
                                        padding: EdgeInsets.only(
                                            top: 0,
                                            bottom: 0,
                                            left: 0,
                                            right: 0)),
                                    onPressed: () {
                                      _onPressed(true, messageID);
                                    },
                                    child: Center(
                                      child: Icon(
                                        Icons.reply,
                                        color: Color(0xFF565656),
                                        size: 20,
                                      ),
                                    )),
                              )
                      ],
                    ))
              : SizedBox(
                  width: 0,
                ),
          SizedBox(
            width: 5,
          ),
          isMarkingEnabled
              ? isParentSenderCurrentUser
                  ? SizedBox(
                      width: 0,
                    )
                  : Checkbox(
                      side: BorderSide(
                        color: CLAccent.of(context),
                        width: 1,
                      ),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(40)),
                      checkColor: Colors.white,
                      fillColor: WidgetStateProperty.resolveWith(getColor),
                      value: isChecked,
                      visualDensity:
                          const VisualDensity(horizontal: -2.0, vertical: -2.0),
                      onChanged: (bool? value) => _handleReplyAssistToggle(
                          value, isParentSenderCurrentUser),
                    )
              : SizedBox(
                  width: 0,
                ),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 270),
            child: Column(
              crossAxisAlignment: isParentSenderCurrentUser
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    color: Colors.black,
                    child: VideoPlayerScreen(
                      videoUrl: chatMediaUrl(content, attachment),
                      // Expanding lands in the same viewer a photo opens into,
                      // so the save action sits in one place for both kinds of
                      // media - rather than in the bare full-screen player,
                      // which has no actions at all.
                      onFullscreen: () => _openInViewer(
                          chatMediaUrl(content, attachment), messageType),
                    ),
                  ),
                ),
                showReactions
                    ? Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: GestureDetector(
                          onTap: _openReactionsSheet,
                          child:
                              buildReactionPill(_messageContent.reactions!, p),
                        ),
                      )
                    : SizedBox(
                        height: 0,
                      )
              ],
            ),
          ),
          isMarkingEnabled
              ? !isParentSenderCurrentUser
                  ? SizedBox(
                      width: 0,
                    )
                  : Checkbox(
                      side: BorderSide(
                        color: CLAccent.of(context),
                        width: 1,
                      ),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(40)),
                      checkColor: Colors.white,
                      fillColor: WidgetStateProperty.resolveWith(getColor),
                      value: isChecked,
                      visualDensity:
                          const VisualDensity(horizontal: -2.0, vertical: -2.0),
                      onChanged: (bool? value) => _handleReplyAssistToggle(
                          value, isParentSenderCurrentUser),
                    )
              : SizedBox(
                  width: 0,
                ),
          SizedBox(
            width: 5,
          ),
          !isMarkingEnabled && !isHoverPreview
              ? isParentSenderCurrentUser
                  ? SizedBox(
                      width: 0,
                    )
                  : Expanded(
                      child: Row(
                      mainAxisAlignment: MainAxisAlignment.start,
                      mainAxisSize: MainAxisSize.max,
                      children: [
                        isReply
                            ? SizedBox(
                                height: 0,
                              )
                            : Flexible(
                                // Shrinks rather than overflows when a
                                // group's sender avatar column and a
                                // full-width bubble leave it less than
                                // its 40px on a narrow phone.
                                child: ConstrainedBox(
                                constraints:
                                    BoxConstraints(maxWidth: 40, maxHeight: 40),
                                child: ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.transparent,
                                        elevation: 0,
                                        padding: EdgeInsets.only(
                                            top: 0,
                                            bottom: 0,
                                            left: 0,
                                            right: 0)),
                                    onPressed: () {
                                      _onPressed(true, messageID);
                                    },
                                    child: Center(
                                      child: Icon(
                                        Icons.reply,
                                        color: Color(0xFF565656),
                                        size: 20,
                                      ),
                                    )),
                              ))
                      ],
                    ))
              : SizedBox(
                  width: 0,
                )
        ],
      );
    } else if (messageType.contains("audio")) {
      return Row(
        mainAxisAlignment:
            isCurrentUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: [
          !isMarkingEnabled && !isHoverPreview
              ? !isParentSenderCurrentUser
                  ? SizedBox(
                      width: 0,
                    )
                  : Expanded(
                      child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      mainAxisSize: MainAxisSize.max,
                      children: [
                        isReply
                            ? SizedBox(
                                height: 0,
                              )
                            : ConstrainedBox(
                                constraints:
                                    BoxConstraints(maxWidth: 40, maxHeight: 40),
                                child: ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.transparent,
                                        elevation: 0,
                                        padding: EdgeInsets.only(
                                            top: 0,
                                            bottom: 0,
                                            left: 0,
                                            right: 0)),
                                    onPressed: () => _deleteMessage(messageID),
                                    child: Center(
                                      child: Icon(
                                        Icons.delete,
                                        color: Color(0xFF565656),
                                        size: 18,
                                      ),
                                    )),
                              ),
                        isReply
                            ? SizedBox(
                                height: 0,
                              )
                            : ConstrainedBox(
                                constraints:
                                    BoxConstraints(maxWidth: 40, maxHeight: 40),
                                child: ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.transparent,
                                        elevation: 0,
                                        padding: EdgeInsets.only(
                                            top: 0,
                                            bottom: 0,
                                            left: 0,
                                            right: 0)),
                                    onPressed: () {
                                      _onPressed(true, messageID);
                                    },
                                    child: Center(
                                      child: Icon(
                                        Icons.reply,
                                        color: Color(0xFF565656),
                                        size: 20,
                                      ),
                                    )),
                              )
                      ],
                    ))
              : SizedBox(
                  width: 0,
                ),
          SizedBox(
            width: 5,
          ),
          isMarkingEnabled
              ? isParentSenderCurrentUser
                  ? SizedBox(
                      width: 0,
                    )
                  : Checkbox(
                      side: BorderSide(
                        color: CLAccent.of(context),
                        width: 1,
                      ),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(40)),
                      checkColor: Colors.white,
                      fillColor: WidgetStateProperty.resolveWith(getColor),
                      value: isChecked,
                      visualDensity:
                          const VisualDensity(horizontal: -2.0, vertical: -2.0),
                      onChanged: (bool? value) => _handleReplyAssistToggle(
                          value, isParentSenderCurrentUser),
                    )
              : SizedBox(
                  width: 0,
                ),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 270),
            child: Column(
              crossAxisAlignment: isParentSenderCurrentUser
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                VoiceMessagePlayer(
                  src: chatMediaUrl(content, attachment),
                  isSender: isCurrentUser,
                ),
                showReactions
                    ? Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: GestureDetector(
                          onTap: _openReactionsSheet,
                          child:
                              buildReactionPill(_messageContent.reactions!, p),
                        ),
                      )
                    : SizedBox(
                        height: 0,
                      )
              ],
            ),
          ),
          isMarkingEnabled
              ? !isParentSenderCurrentUser
                  ? SizedBox(
                      width: 0,
                    )
                  : Checkbox(
                      side: BorderSide(
                        color: CLAccent.of(context),
                        width: 1,
                      ),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(40)),
                      checkColor: Colors.white,
                      fillColor: WidgetStateProperty.resolveWith(getColor),
                      value: isChecked,
                      visualDensity:
                          const VisualDensity(horizontal: -2.0, vertical: -2.0),
                      onChanged: (bool? value) => _handleReplyAssistToggle(
                          value, isParentSenderCurrentUser),
                    )
              : SizedBox(
                  width: 0,
                ),
          SizedBox(
            width: 5,
          ),
          !isMarkingEnabled && !isHoverPreview
              ? isParentSenderCurrentUser
                  ? SizedBox(
                      width: 0,
                    )
                  : Expanded(
                      child: Row(
                      mainAxisAlignment: MainAxisAlignment.start,
                      mainAxisSize: MainAxisSize.max,
                      children: [
                        isReply
                            ? SizedBox(
                                height: 0,
                              )
                            : Flexible(
                                // Shrinks rather than overflows when a
                                // group's sender avatar column and a
                                // full-width bubble leave it less than
                                // its 40px on a narrow phone.
                                child: ConstrainedBox(
                                constraints:
                                    BoxConstraints(maxWidth: 40, maxHeight: 40),
                                child: ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.transparent,
                                        elevation: 0,
                                        padding: EdgeInsets.only(
                                            top: 0,
                                            bottom: 0,
                                            left: 0,
                                            right: 0)),
                                    onPressed: () {
                                      _onPressed(true, messageID);
                                    },
                                    child: Center(
                                      child: Icon(
                                        Icons.reply,
                                        color: Color(0xFF565656),
                                        size: 20,
                                      ),
                                    )),
                              ))
                      ],
                    ))
              : SizedBox(
                  width: 0,
                )
        ],
      );
    } else if (messageType == "notif") {
      return Column(
        children: [
          SizedBox(
            height: 4,
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: 300),
                child: Container(
                  decoration: BoxDecoration(
                      color: Colors.transparent,
                      borderRadius: BorderRadius.circular(10)),
                  child: Padding(
                    padding: EdgeInsets.all(7),
                    child: Text(
                      content,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: CLType.caption, color: Color(0xFF565656)),
                    ),
                  ),
                ),
              ),
            ],
          ),
          SizedBox(
            height: 4,
          )
        ],
      );
    } else {
      return Row(
        mainAxisAlignment:
            isCurrentUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: [
          !isMarkingEnabled && !isHoverPreview
              ? !isParentSenderCurrentUser
                  ? SizedBox(
                      width: 0,
                    )
                  : Expanded(
                      child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      mainAxisSize: MainAxisSize.max,
                      children: [
                        isReply
                            ? SizedBox(
                                height: 0,
                              )
                            : ConstrainedBox(
                                constraints:
                                    BoxConstraints(maxWidth: 40, maxHeight: 40),
                                child: ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.transparent,
                                        elevation: 0,
                                        padding: EdgeInsets.only(
                                            top: 0,
                                            bottom: 0,
                                            left: 0,
                                            right: 0)),
                                    onPressed: () => _deleteMessage(messageID),
                                    child: Center(
                                      child: Icon(
                                        Icons.delete,
                                        color: Color(0xFF565656),
                                        size: 18,
                                      ),
                                    )),
                              ),
                        isReply
                            ? SizedBox(
                                height: 0,
                              )
                            : ConstrainedBox(
                                constraints:
                                    BoxConstraints(maxWidth: 40, maxHeight: 40),
                                child: ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.transparent,
                                        elevation: 0,
                                        padding: EdgeInsets.only(
                                            top: 0,
                                            bottom: 0,
                                            left: 0,
                                            right: 0)),
                                    onPressed: () {
                                      _onPressed(true, messageID);
                                    },
                                    child: Center(
                                      child: Icon(
                                        Icons.reply,
                                        color: Color(0xFF565656),
                                        size: 20,
                                      ),
                                    )),
                              )
                      ],
                    ))
              : SizedBox(
                  width: 0,
                ),
          SizedBox(
            width: 5,
          ),
          isMarkingEnabled
              ? isParentSenderCurrentUser
                  ? SizedBox(
                      width: 0,
                    )
                  : Checkbox(
                      side: BorderSide(
                        color: CLAccent.of(context),
                        width: 1,
                      ),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(40)),
                      checkColor: Colors.white,
                      fillColor: WidgetStateProperty.resolveWith(getColor),
                      value: isChecked,
                      visualDensity:
                          const VisualDensity(horizontal: -2.0, vertical: -2.0),
                      onChanged: (bool? value) => _handleReplyAssistToggle(
                          value, isParentSenderCurrentUser),
                    )
              : SizedBox(
                  width: 0,
                ),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: 270),
            child: Column(
              crossAxisAlignment: isParentSenderCurrentUser
                  ? CrossAxisAlignment.end
                  : CrossAxisAlignment.start,
              children: [
                ElevatedButton(
                    style: ElevatedButton.styleFrom(
                        backgroundColor: p.border2,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                        padding: EdgeInsets.only(
                            top: 0, bottom: 0, left: 0, right: 0)),
                    // Was an empty callback - the card rendered and tapping it
                    // did nothing at all. Tapping a file now downloads it, and
                    // this branch is every message type that is not text,
                    // image, video, audio or notif, so that covers ANY file a
                    // sender attached.
                    //
                    // Inert on a preview copy: the hero (isHoverPreview) sits
                    // under a menu whose Save entry does exactly this, and the
                    // quoted snippet above a reply (isReply) points at a
                    // message rather than being one. INERT, not null - a null
                    // onPressed renders the card in Material's disabled
                    // colours, and a preview should look like the bubble it is
                    // previewing.
                    onPressed: isReply || isHoverPreview
                        ? () {}
                        : () => _downloadAttachment(
                            content, messageType, attachment),
                    child: Container(
                      decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10)),
                      child: Padding(
                        padding: EdgeInsets.only(
                            top: 10, bottom: 10, left: 10, right: 10),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.start,
                          mainAxisSize: MainAxisSize.max,
                          children: [
                            _AttachmentDownloadIcon(
                                content: chatMediaUrl(content, attachment)),
                            SizedBox(
                              width: 10,
                            ),
                            Expanded(
                                child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                // Name and size come from the message's
                                // attachment - see MessageAttachment.
                                Text(
                                  attachment?.name ?? "File",
                                  style: TextStyle(
                                      fontSize: CLType.title, color: p.text),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (attachment != null &&
                                    (!attachment.available ||
                                        attachment.sizeLabel.isNotEmpty))
                                  Text(
                                    attachment.available
                                        ? attachment.sizeLabel
                                        : "No longer available",
                                    style: TextStyle(
                                        fontSize: CLType.meta, color: p.text3),
                                  ),
                              ],
                            ))
                          ],
                        ),
                      ),
                    )),
                showReactions
                    ? Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: GestureDetector(
                          onTap: _openReactionsSheet,
                          child:
                              buildReactionPill(_messageContent.reactions!, p),
                        ),
                      )
                    : SizedBox(
                        height: 0,
                      )
              ],
            ),
          ),
          isMarkingEnabled
              ? !isParentSenderCurrentUser
                  ? SizedBox(
                      width: 0,
                    )
                  : Checkbox(
                      side: BorderSide(
                        color: CLAccent.of(context),
                        width: 1,
                      ),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(40)),
                      checkColor: Colors.white,
                      fillColor: WidgetStateProperty.resolveWith(getColor),
                      value: isChecked,
                      visualDensity:
                          const VisualDensity(horizontal: -2.0, vertical: -2.0),
                      onChanged: (bool? value) => _handleReplyAssistToggle(
                          value, isParentSenderCurrentUser),
                    )
              : SizedBox(
                  width: 0,
                ),
          SizedBox(
            width: 5,
          ),
          !isMarkingEnabled && !isHoverPreview
              ? isParentSenderCurrentUser
                  ? SizedBox(
                      width: 0,
                    )
                  : Expanded(
                      child: Row(
                      mainAxisAlignment: MainAxisAlignment.start,
                      mainAxisSize: MainAxisSize.max,
                      children: [
                        isReply
                            ? SizedBox(
                                height: 0,
                              )
                            : Flexible(
                                // Shrinks rather than overflows when a
                                // group's sender avatar column and a
                                // full-width bubble leave it less than
                                // its 40px on a narrow phone.
                                child: ConstrainedBox(
                                constraints:
                                    BoxConstraints(maxWidth: 40, maxHeight: 40),
                                child: ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                        backgroundColor: Colors.transparent,
                                        elevation: 0,
                                        padding: EdgeInsets.only(
                                            top: 0,
                                            bottom: 0,
                                            left: 0,
                                            right: 0)),
                                    onPressed: () {
                                      _onPressed(true, messageID);
                                    },
                                    child: Center(
                                      child: Icon(
                                        Icons.reply,
                                        color: Color(0xFF565656),
                                        size: 20,
                                      ),
                                    )),
                              ))
                      ],
                    ))
              : SizedBox(
                  width: 0,
                )
        ],
      );
    }
  }

  Widget messageDeletedItem(String messageType, bool isParentSenderCurrentUser,
      bool isCurrentUser, bool isReply) {
    // Faint on purpose, in both themes: the light grey that reads pale on a
    // light screen is near-white on a dark one, so dark mode takes its own
    // muted text and border instead.
    final dark = Theme.of(context).brightness == Brightness.dark;
    final faded = dark ? cl(context).text3 : const Color(0xFFdedede);
    final edge = dark ? cl(context).border2 : const Color(0xFFdedede);
    return Row(
      mainAxisAlignment:
          isCurrentUser ? MainAxisAlignment.end : MainAxisAlignment.start,
      children: [
        !isParentSenderCurrentUser
            ? SizedBox(
                width: 0,
              )
            : Expanded(
                child: SizedBox(
                height: 0,
              )),
        SizedBox(
          width: 5,
        ),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 270),
          child: Container(
            decoration: BoxDecoration(
                color: Colors.transparent,
                border: Border.all(color: edge, width: 1),
                borderRadius: BorderRadius.circular(10)),
            child: Padding(
              padding: EdgeInsets.only(top: 10, bottom: 10, left: 7, right: 7),
              child: Text(
                "Message deleted",
                style: TextStyle(fontSize: CLType.body, color: faded),
              ),
            ),
          ),
        ),
        SizedBox(
          width: 5,
        ),
        isParentSenderCurrentUser
            ? SizedBox(
                width: 0,
              )
            : Expanded(
                child: SizedBox(
                height: 0,
              ))
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // Each message bubble was subscribed to the WHOLE store and rebuilt on
    // every dispatch app-wide - in a long thread that's N bubbles re-rendering
    // on every presence/typing/seen event. The builder only actually reads
    // isUsingReplyAssist, so narrow to that one bool + distinct.
    return StoreConnector<AppState, bool>(
        distinct: true,
        builder: (context, isUsingReplyAssist) {
          // Resolved HERE, where the thread's CLAccent is in scope - gold in a
          // channel, brand blue in a conversation. Both the long-press route
          // and the hero flight leave that scope behind, so each has to be
          // handed the colour rather than looking it up for itself.
          final accent = CLAccent.of(context);
          // The LABEL form travels with it. Carrying only the fill left the
          // long-press preview and the hero flight resolving textOf to the
          // raw accent, so a mention in a channel went from the readable gold
          // to the fill gold for the length of the animation.
          final accentOnSurface = CLAccent.textOf(context);
          return Padding(
            padding: EdgeInsets.only(top: 2, bottom: 2, left: 0, right: 0),
            child: _withSenderColumn(Column(
              children: [
                SizedBox(
                  height: _messageContent.isReply ? 7 : 0,
                ),
                widget.startsRun
                    ? Column(
                        children: [
                          SizedBox(
                            height: 5,
                          ),
                          _showsSenderIdentity
                              ? Row(
                                  children: [
                                    // Flexible, or a long name overflows the
                                    // row now that the avatar column takes a
                                    // share of the width - ellipsis alone
                                    // needs a bounded parent to cut against.
                                    Flexible(
                                      child: Padding(
                                        padding: EdgeInsets.only(
                                            left: 7, right: 7, bottom: 2),
                                        child: Text(
                                          widget.resolveSenderName(
                                              _messageContent.sender),
                                          style: TextStyle(
                                            fontSize: CLType.caption,
                                            // Was a fixed #565656, near
                                            // invisible on the dark thread.
                                            // Same call as the webapp's
                                            // .span_sender_label: secondary
                                            // text in light, full text in
                                            // dark, where text2 at this size
                                            // reads as greyed-out.
                                            color:
                                                Theme.of(context).brightness ==
                                                        Brightness.dark
                                                    ? cl(context).text
                                                    : cl(context).text2,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    )
                                  ],
                                )
                              : SizedBox(
                                  height: 0,
                                )
                        ],
                      )
                    : SizedBox(
                        height: 0,
                      ),
                SizedBox(
                  height: _messageContent.isReply ? 0 : 5,
                ),
                _messageContent.isReply && _repliedTo != null
                    ? Column(
                        children: [
                          SizedBox(
                            height: 0,
                          ),
                          Row(
                            mainAxisAlignment:
                                _messageContent.sender == _currentUserID
                                    ? MainAxisAlignment.end
                                    : MainAxisAlignment.start,
                            children: [
                              Flexible(
                                child: Padding(
                                  padding: const EdgeInsets.only(
                                      left: 7, right: 7, bottom: 7),
                                  child: Text(
                                    "replied to ${widget.resolveSenderName(_repliedTo!.sender)}",
                                    style: TextStyle(
                                        fontSize: CLType.caption,
                                        color: cl(context).text2,
                                        fontWeight: FontWeight.bold),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                            ],
                          ),
                          if (_messageContent.replyedtarget?.attached != null)
                            // Quoting a post sent with no note (or a moment /
                            // thought reply without text): the quote is the
                            // card that message carried.
                            ReplyTargetCard(
                                target:
                                    _messageContent.replyedtarget!.attached!,
                                alignEnd:
                                    _messageContent.sender == _currentUserID)
                          else if (_repliedTo!.messageType == 'event')
                            EventMessageQuote(
                              _repliedTo!.eventReplySummary,
                              alignEnd:
                                  _messageContent.sender == _currentUserID,
                            )
                          else
                            Opacity(
                              opacity: 0.6,
                              child: _repliedTo!.isDeleted == true
                                  ? messageDeletedItem(
                                      _repliedTo!.messageType,
                                      _messageContent.sender == _currentUserID,
                                      _repliedTo!.sender == _currentUserID,
                                      true)
                                  : messageTypeSwitch(
                                      attachment: _repliedTo!.attachment,
                                      _quotedContent,
                                      _repliedTo!.messageType,
                                      _repliedTo!.messageID,
                                      _messageContent.sender == _currentUserID,
                                      _repliedTo!.sender == _currentUserID,
                                      true,
                                      false,
                                      false),
                            )
                        ],
                      )
                    : _nonMessageTarget != null && !_isCardOnly
                        ? _replyTargetBlock(_nonMessageTarget!)
                        : SizedBox(
                            height: 0,
                          ),
                _messageContent.isDeleted as bool
                    ? messageDeletedItem(
                        _messageContent.messageType,
                        _messageContent.sender == _currentUserID,
                        _messageContent.sender == _currentUserID,
                        false)
                    : GestureDetector(
                        onLongPress: () async {
                          Navigator.of(context).push(
                            HeroDialogRoute(
                              builder: (context) {
                                // Our own dialog, not the package's: its context
                                // menu hardcodes Material typography and has no
                                // card padding. See message_reactions_dialog.dart.
                                return CLMessageReactionsDialog(
                                  // The compact event preview and the thread
                                  // card have different button layouts.
                                  animateMessage:
                                      _messageContent.messageType != 'event',
                                  // Draws your existing pick as selected, so the
                                  // row shows the current state rather than
                                  // looking untouched.
                                  myReaction: _myReactionEmoji,
                                  widgetAlignment:
                                      _messageContent.messageType == 'event' &&
                                              _messageContent.sender !=
                                                  _currentUserID
                                          ? Alignment.centerLeft
                                          : Alignment.centerRight,
                                  id: _messageContent
                                      .messageID, // unique id for message
                                  reactions: _quickReactions,
                                  menuItems: _menuItemsFor(
                                    isOwnMessage: _messageContent.sender ==
                                        _currentUserID,
                                    isCopyable: _isCopyable,
                                    isDownloadable: _isDownloadable,
                                  ),
                                  // Every message type (including audio) goes
                                  // through the same messageTypeSwitch the
                                  // normal bubble uses - this used to
                                  // special-case audio with its own hardcoded
                                  // generic file-card look here, which fell out
                                  // of sync the moment the real audio bubble was
                                  // redesigned to use VoiceMessagePlayer (the
                                  // long-press preview kept showing the old
                                  // design since it never went through that
                                  // change).
                                  // flutter_chat_reactions' MessageBubble places
                                  // messageWidget directly with no Material
                                  // ancestor of its own (unlike its reaction
                                  // row/context menu, which do wrap themselves)
                                  // - VoiceMessagePlayer's play/pause InkWell
                                  // needs one to paint its ink response, or this
                                  // throws "No Material widget found" the
                                  // moment the long-press preview renders an
                                  // audio message.
                                  messageWidget: CLAccent(
                                    color: accent,
                                    onSurface: accentOnSurface,
                                    // A route builds under the Navigator, not
                                    // under the widget that pushed it, so the
                                    // thread's CLAccent is not an ancestor of
                                    // anything in here.
                                    //
                                    // messageTypeSwitch resolves its own
                                    // colours against the STATE's context, so
                                    // the bubble itself was already right - but
                                    // a child widget that reads the accent from
                                    // where it is MOUNTED (the voice message
                                    // player) resolved it here, where there was
                                    // none, and fell back to brand blue. Held
                                    // your own voice message blue in a gold
                                    // channel, but only while long-pressed.
                                    child: Material(
                                      type: MaterialType.transparency,
                                      child: _isCardOnly
                                          ? ReplyTargetCard(
                                              asMessage: true,
                                              target: _ownCard!,
                                              alignEnd:
                                                  _messageContent.sender ==
                                                      _currentUserID)
                                          : messageTypeSwitch(
                                              attachment:
                                                  _messageContent.attachment,
                                              _bubbleContent,
                                              _bubbleType,
                                              _messageContent.messageID,
                                              _messageContent.sender ==
                                                  _currentUserID,
                                              _messageContent.sender ==
                                                  _currentUserID,
                                              false,
                                              true,
                                              false),
                                    ),
                                  ), // message widget
                                  onReactionTap: (reaction) {
                                    _submitReaction(reaction);
                                  },
                                  onContextMenuTap: (menuItem) {
                                    if (menuItem.label == "Reply") {
                                      _onPressed(
                                          true, _messageContent.messageID);
                                    } else if (menuItem.label == "React") {
                                      _showFullEmojiPicker(context);
                                    } else if (menuItem.label == "Save") {
                                      // The dialog has already closed itself
                                      // by the time this runs (see
                                      // _handleMenuTap), so the download's
                                      // snackbar lands on the conversation
                                      // rather than behind a full-screen
                                      // overlay.
                                      _downloadAttachment(
                                          _messageContent.content,
                                          _messageContent.messageType,
                                          _messageContent.attachment);
                                    } else if (menuItem.label == "Delete") {
                                      // Was unhandled - the entry rendered and
                                      // did nothing when tapped. Same call the
                                      // inline delete button beside the bubble
                                      // already makes, including its
                                      // deliberate lack of a confirmation
                                      // (see _deleteMessage).
                                      _deleteMessage(_messageContent.messageID);
                                    } else if (menuItem.label == "Report") {
                                      _reportMessage(context);
                                    } else if (menuItem.label == "Copy") {
                                      _copyMessage();
                                    }
                                  },
                                );
                              },
                            ),
                          );
                        },
                        // The Material and the CLAccent are INSIDE the Hero so
                        // they fly with it. A hero's child is re-parented into
                        // the Navigator's overlay for the flight, which belongs
                        // to NEITHER route - so everything the child inherits
                        // from the page is gone for the duration.
                        //
                        // Material, because without one text falls back to
                        // DefaultTextStyle.fallback, whose yellow
                        // double-underline decoration shows straight through the
                        // bubble's own style. That is what marked the message
                        // with yellow lines on the way back from the long-press
                        // preview. transparency = no paint of its own.
                        //
                        // CLAccent for the same reason, found the same way: the
                        // default hero flight renders the DESTINATION hero's
                        // child, which on a pop is this one - so a gold channel
                        // bubble flashed brand blue for the length of the
                        // animation back. Only on the way back, because the way
                        // in flies the dialog's copy, which carries its own.
                        child: Hero(
                            tag: _messageContent.messageID,
                            child: CLAccent(
                              color: accent,
                              onSurface: accentOnSurface,
                              child: Material(
                                type: MaterialType.transparency,
                                child: _isCardOnly
                                    ? _replyTargetBlock(_ownCard!,
                                        asMessage: true)
                                    : messageTypeSwitch(
                                        attachment: _messageContent.attachment,
                                        _bubbleContent,
                                        _bubbleType,
                                        _messageContent.messageID,
                                        _messageContent.sender ==
                                            _currentUserID,
                                        _messageContent.sender ==
                                            _currentUserID,
                                        false,
                                        false,
                                        // Reply assist v2 takes a single anchor
                                        // message, so there is no per-message
                                        // selection step and the marking checkboxes
                                        // stay off.
                                        false),
                              ),
                            )),
                      )
              ],
            )),
          );
        },
        converter: (store) => store.state.isUsingReplyAssist);
  }

  /// Someone else's message in a group-like conversation (a group, a server
  /// channel) - the only kind that carries a sender avatar and name. Your own
  /// messages carry neither, and neither does a DM, whose header already says
  /// who the other person is. System lines ("X joined") are centred across
  /// the whole row and take no column.
  bool get _showsSenderIdentity =>
      !widget.isSingleConversation &&
      _messageContent.messageType != "notif" &&
      _currentUserID != _messageContent.sender;

  /// Puts the sender avatar column beside [body]. Every message in a run
  /// reserves the column and only the LAST fills it, pinned to the bottom so
  /// it sits level with that message's bubble - which is what keeps the run's
  /// bubbles lined up with each other.
  Widget _withSenderColumn(Widget body) {
    if (!_showsSenderIdentity) return body;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Padding(
          // The reactions pill hangs under the bubble (4px gap + 20px pill,
          // see buildReactionPill), so lift the avatar past it to sit by the
          // bubble rather than the pill.
          padding: EdgeInsets.only(
              bottom: widget.endsRun && _hasReactionPill ? 24 : 0, right: 3),
          child: widget.endsRun
              ? _senderAvatar()
              : const SizedBox(width: _senderAvatarSize),
        ),
        Expanded(child: body),
      ],
    );
  }

  /// Whether the bubble draws its reactions pill underneath it - the same
  /// condition messageTypeSwitch uses for the real (non-preview) bubble.
  bool get _hasReactionPill =>
      _messageContent.isDeleted != true &&
      !_isCardOnly &&
      (_messageContent.reactions?.isNotEmpty ?? false);

  Widget _senderAvatar() {
    final sender = _messageContent.sender;
    final isSystem = isSystemBot(sender);
    final member = isSystem ? null : widget.resolveSenderMember?.call(sender);
    final name = widget.resolveSenderName(sender);
    final avatar = CLAvatar(
      // Same gradient key as the conversation info member rows, so a member
      // without a picture gets the same colour in both places.
      id: sender,
      // Presence: lights for members who are in your presence scope (a
      // contact or a DM counterpart) - the server's rule, see
      // conversation_info_view.
      entityId: sender,
      name: name,
      src: member != null && member.profile != "none" ? member.profile : null,
      kind: isSystem ? 'bot' : member?.entityType,
      size: _senderAvatarSize,
    );

    // Routed by kind, the way contacts_item does it: `userID` holds the
    // username, the page's slug or the bot's handle, and each lives on its
    // own screen.
    final handle = member?.userID ?? "";
    if (member == null || handle.isEmpty) return avatar;
    final route = switch (member.entityType) {
      'bot' => '/bot/$handle',
      'realm' => '/realm/$handle',
      _ => '/user/$handle',
    };
    return Semantics(
      button: true,
      label: "Open $name's profile",
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => context.push(route),
        child: avatar,
      ),
    );
  }
}

/// Diameter of the sender avatar beside a group-like conversation's messages.
/// Matches the webapp's full conversation (ConversationV2's avatarSize).
const double _senderAvatarSize = 32;

/// The file card's leading glyph: the file icon normally, a progress ring
/// while that file is being downloaded.
///
/// Reads the downloader's notifier rather than any local state, because the
/// download outlives this widget. A bubble scrolled off screen and rebuilt -
/// or a conversation left and reopened - picks the ring back up mid-download
/// instead of offering to start a second copy of the same file.
class _AttachmentDownloadIcon extends StatelessWidget {
  final String content;

  const _AttachmentDownloadIcon({required this.content});

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    return ValueListenableBuilder<Map<String, double>>(
      valueListenable: MediaDownloader.instance.progress,
      builder: (context, running, _) {
        final value = running[chatMediaUrl(content)];
        if (value == null) {
          return Icon(
            Icons.file_copy_outlined,
            color: p.text,
            size: 35,
          );
        }
        return SizedBox(
          // The icon's own box, so the card does not resize when a download
          // starts and the row does not jump.
          width: 35,
          height: 35,
          child: Center(
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: p.text,
                // 0 means the response carried no Content-Length, so there is
                // no percentage to draw - spin rather than sit at an empty
                // ring that reads as stuck.
                value: value > 0 ? value : null,
              ),
            ),
          ),
        );
      },
    );
  }
}
