import 'package:chatterloop_app/core/calls/voice_room_presence.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/utils/message_format.dart';
import 'package:chatterloop_app/core/reusables/widgets/conversation_options.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/redux/state.dart';
import 'package:chatterloop_app/core/utils/date_words.dart';
import 'package:chatterloop_app/core/utils/typing_label.dart';
import 'package:chatterloop_app/models/util_models/conversation_utils_model.dart';
import 'package:chatterloop_app/models/messages_models/messages_list_model.dart';
import 'package:chatterloop_app/models/messages_models/reply_target_model.dart';
import 'package:chatterloop_app/models/user_models/user_contacts_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter_redux/flutter_redux.dart';
import 'package:go_router/go_router.dart';

/// The real /m/conversations endpoint resolves "what to display" for a
/// conversation server-side into one `details` object regardless of type
/// (for single: the other person; for group/channel: the group's own
/// name/avatar) - so this widget no longer needs to branch on
/// conversationType to pick an avatar/title the way the old, dead
/// /u/initConversationList shape required.
class MessageItemView extends StatelessWidget {
  final MessageItem message;
  final String userID;

  /// Whether this row is being shown in the ARCHIVED list.
  ///
  /// The row cannot work this out for itself: /m/conversations returns the same
  /// shape either way and carries no per-row archived flag, so the only thing
  /// that knows is the screen doing the asking.
  final bool isArchived;

  /// Fired after an option is applied successfully, so the screen showing this
  /// row can react. Both of the Archives screen's cases are here: it leaves
  /// for Messages once a thread is unarchived, and drops the row itself once
  /// one is deleted - because in both cases what it acted on no longer belongs
  /// to the list it is looking at, and [applyConversationAction] only refreshes
  /// the Messages list.
  final void Function(ConversationAction action)? onActionApplied;

  const MessageItemView({
    super.key,
    required this.message,
    required this.userID,
    this.isArchived = false,
    this.onActionApplied,
  });

  bool get _isCurrentUserSender => message.sender == userID;

  String? _typingLineFor(List<IsTypingMetaData> typers) => typers.isEmpty
      ? null
      : typingLabel(typers, isGroupLike: message.conversationType != "single");

  /// [typingLine] is who is typing here, already worded (see
  /// utils/typing_label) - null when nobody is.
  String _previewText(String? typingLine) {
    if (typingLine != null) return typingLine;
    final prefix =
        _isCurrentUserSender && message.messageType != "notif" ? "you: " : "";
    // Matches webapp's lastMessagePreview() exactly, including that a
    // deleted message still gets the "you: " prefix like every other type.
    if (message.isDeleted) return "$prefix[Deleted message]";
    // "post": a post sent with no note - its list text is "Sent a post".
    if (message.messageType == "post") {
      return '$prefix${sentPostSummary(message.postType)}';
    }
    if (message.messageType == 'event') return '${prefix}Shared an event';
    if (message.messageType == "text" || message.messageType == "notif") {
      // Stripped, not raw: this is one clipped line, so "**ship it**" should
      // read as "ship it" rather than showing its asterisks.
      return "$prefix${messagePreviewText(message.content)}";
    }
    if (message.messageType == "image") return "${prefix}Sent a photo";
    if (message.messageType.contains("video")) return "${prefix}Sent a video";
    if (message.messageType.contains("audio")) return "${prefix}Sent an audio";
    return "${prefix}Sent a file";
  }

  /// messageDate's wire shape is genuinely ambiguous (see MessageItem's own
  /// _parseDate doc comment) - tries a raw ISO/Mongo-Date string first (the
  /// common case), then the {date: "MM/DD/YYYY", time: "h:mm AM/PM"} shape
  /// some other endpoints use, falling back to date-only if the time
  /// portion doesn't parse.
  DateTime? _parseMessageDate(ActionDate d) {
    final iso = DateTime.tryParse(d.date);
    if (iso != null) return iso;
    final combined = DateTime.tryParse("${d.date} ${d.time}");
    if (combined != null) return combined;
    final parts = d.date.split('/');
    if (parts.length == 3) {
      final month = int.tryParse(parts[0]);
      final day = int.tryParse(parts[1]);
      final year = int.tryParse(parts[2]);
      if (month != null && day != null && year != null) {
        return DateTime(year, month, day);
      }
    }
    return null;
  }

  String _timeLabel() {
    final parsed = _parseMessageDate(message.messageDate);
    if (parsed != null) return timeSinceShort(parsed);
    return "${message.messageDate.date} · ${message.messageDate.time}";
  }

  IconData? get _typeIcon => switch (message.conversationType) {
        "group" => Icons.people_alt_outlined,
        "channel" || "server" => Icons.dataset_outlined,
        _ => null,
      };

  /// Long-press surfaces the same actions the conversation header's info
  /// button offers, without having to open the thread first.
  ///
  /// The archive entry has to follow the LIST this row is in. The same widget
  /// renders the Archives screen, and there it was still offering "Archive"
  /// for a conversation that was already archived - an action that either did
  /// nothing or re-archived it, on the one screen where Unarchive is the point.
  Future<void> _showOptions(BuildContext context, String title) async {
    final action = await showConversationOptionsSheet(
      context,
      title: title,
      isArchived: isArchived,
      // A group's conversationID IS its realm_id, which is what makes the
      // admin-only Manage entry - and the group Report entry - resolvable
      // from a list row.
      conversationId: message.conversationID,
      // Was omitted, so this defaulted to "single" and BOTH of those entries
      // were gated off on every row. Manage group has therefore never actually
      // appeared from a long-press, despite the comment above.
      conversationType: message.conversationType,
    );
    if (action == null || !context.mounted) return;

    final ok = await applyConversationAction(message.conversationID, action);
    if (!context.mounted) return;

    if (!ok) {
      // Already reported by the request (reportedAction).
      return;
    }
    // Otherwise no navigation of our own - applyConversationAction has already
    // refreshed the list, so the row drops off. Whoever owns the screen decides
    // whether that is the end of it.
    onActionApplied?.call(action);
  }

  void _open(BuildContext context) {
    // ConversationView only needs the id - it resolves the header name/
    // avatar itself via GET /m/conversation/:id, same as every other entry
    // point (Contacts, Profile, Search).
    context.push("/conversation/${message.conversationID}");
  }

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    return StoreConnector<AppState, ({String? typingLine, bool online})>(
        // Without distinct, this row rebuilds on EVERY store dispatch (each
        // presence/typing/message event across the whole app). The converter
        // already returns a small record with value equality, so distinct
        // limits rebuilds to when THIS row's own typing/online actually flips.
        distinct: true,
        builder: (context, data) {
          final title = message.details.displayName.isEmpty
              ? message.details.username
              : message.details.displayName;

          return InkWell(
            onTap: () => _open(context),
            onLongPress: () => _showOptions(context, title),
            borderRadius: BorderRadius.circular(CLRadii.md),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
              child: Row(
                children: [
                  CLAvatar(
                    id: message.details.id.isEmpty
                        ? message.conversationID
                        : message.details.id,
                    // Only a DM counterpart is an entity. A group row's
                    // `details` describes the GROUP, which has no presence of
                    // its own - the header says "Members are Active" instead.
                    entityId: message.conversationType == "single"
                        ? message.details.entityId
                        : null,
                    name: title,
                    src: message.details.profile != "none"
                        ? message.details.profile
                        : null,
                    size: 52,
                    online: data.online,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontSize: CLType.title,
                                      color:
                                          _typeIcon != null ? p.brand : p.text,
                                      fontWeight: FontWeight.w700)),
                            ),
                            if (_typeIcon != null) ...[
                              const SizedBox(width: 4),
                              Icon(_typeIcon, size: 16, color: p.brand),
                            ],
                            // One field either way for the badge: the server
                            // normalises an account's is_badged and a realm's
                            // is_verified into details.is_verified.
                            //
                            // isPage is a SINGLE conversation whose counterpart
                            // is a page. Groups and channels are excluded -
                            // _typeIcon above already says what they are, which
                            // is why it sits ahead of these rather than among
                            // them.
                            ...clEntityMarkers(
                              context,
                              isVerified: message.details.isVerified,
                              isPage: message.details.isPage,
                              isBot: message.details.isBot,
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(_previewText(data.typingLine),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontSize: CLType.bodySm, color: p.text2)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(_timeLabel(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              TextStyle(fontSize: CLType.meta, color: p.text3)),
                      if (message.unread > 0) ...[
                        const SizedBox(height: 6),
                        _UnreadDot(count: message.unread),
                      ],
                      // A call is running in this conversation - the same
                      // green phone glyph web puts here (Messages.tsx's
                      // `showCall`), in the same trailing column under the
                      // unread badge.
                      //
                      // ValueListenableBuilder rather than the StoreConnector
                      // above, because presence lives in VoiceRoomPresence and
                      // not in Redux - so this repaints as people join and
                      // leave without the row's converter running.
                      ValueListenableBuilder<int>(
                        valueListenable: VoiceRoomPresence.instance.revision,
                        builder: (context, _, __) {
                          if (VoiceRoomPresence.instance
                                  .countFor(message.conversationID) ==
                              0) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Icon(Icons.phone_in_talk,
                                size: 16, color: p.green),
                          );
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
        converter: (store) {
          return (
            // The worded line rather than the typers, so the record's value
            // equality still holds and distinct keeps this row still until
            // what it SAYS changes.
            typingLine: _typingLineFor(store.state.isTypingList
                .where(
                    (typing) => typing.conversationID == message.conversationID)
                .toList()),
            // Only single conversations map to one actual person - a group's
            // avatar has no single "online" state to show, matches webapp's
            // activeuserSpecific gating on conversationType === "single".
            online: message.conversationType == "single" &&
                (store.state.presence[message.details.entityId]?.online ??
                    false),
          );
        });
  }
}

/// Solid filled-circle unread counter, matching webapp's Messages.tsx badge
/// exactly (background: brand, white text, no 99+ truncation - the raw
/// count is always shown, the pill just grows for wider numbers) - visually
/// distinct from the generic soft-pill CLBadge used elsewhere in the app.
class _UnreadDot extends StatelessWidget {
  final int count;
  const _UnreadDot({required this.count});

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    return Container(
      constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
      padding: const EdgeInsets.symmetric(horizontal: 5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: p.brand,
        borderRadius: BorderRadius.circular(CLRadii.pill),
      ),
      child: Text(
        count.toString(),
        style: const TextStyle(
          color: Colors.white,
          fontSize: CLType.meta,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
