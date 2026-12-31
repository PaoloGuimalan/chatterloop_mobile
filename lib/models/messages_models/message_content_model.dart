import 'package:chatterloop_app/core/requests/event_api.dart';
import 'package:chatterloop_app/models/messages_models/link_preview_model.dart';
import 'package:chatterloop_app/models/messages_models/message_attachment_model.dart';
import 'package:chatterloop_app/models/messages_models/message_item_model.dart';
import 'package:chatterloop_app/models/messages_models/reply_target_model.dart';
import 'package:chatterloop_app/models/user_models/user_contacts_model.dart';

class MessageContent {
  String messageID;
  String conversationID;
  String? pendingID;
  String sender;
  List<String> receivers;
  List<String> seeners;
  String content;
  ActionDate messageDate;
  bool isReply;
  String? replyingTo;
  List<ReactionItem>? reactions;
  bool? isDeleted;
  String messageType;
  String conversationType;
  List<MessageContent>? replyedmessage;
  List<UsersContactPreview>? reactionsWithInfo;
  LinkPreviewData? linkPreview;

  /// What this message replies to, whatever it is - see ReplyTarget. For a
  /// message reply the quote still comes from [replyedmessage]; this is what
  /// draws a reply to (or a send of) a post, a moment or a thought.
  ReplyTarget? replyedtarget;

  /// messageType "post" (a post sent with no note): the post's card, which
  /// IS the message. Its content is the post id.
  ReplyTarget? postcard;
  final String? postType;
  final String? eventId;
  final CalendarEvent? event;
  final bool hasEventSnapshot;

  String get eventReplySummary {
    if (isDeleted == true) return 'Message deleted';
    if (eventId?.isNotEmpty != true || (hasEventSnapshot && event == null)) {
      return 'Event unavailable';
    }
    final title = event?.title.trim();
    return title?.isNotEmpty == true ? title! : 'Shared an event';
  }

  final bool isSharedEvent;

  ReplyTarget? get sentPost {
    if (postcard != null) return postcard;
    final postId = content.trim();
    if (messageType != "post" || postId.isEmpty) return null;
    // Live deliveries can contain the source ID before the card is hydrated.
    return ReplyTarget(
      type: ReplyTarget.typePost,
      id: postId,
      status: "active",
      postType: postType,
    );
  }

  /// A file message's file: name, link, size. See MessageAttachment.
  MessageAttachment? attachment;

  MessageContent(
      this.messageID,
      this.conversationID,
      this.pendingID,
      this.sender,
      this.receivers,
      this.seeners,
      this.content,
      this.messageDate,
      this.isReply,
      this.replyingTo,
      this.reactions,
      this.isDeleted,
      this.messageType,
      this.conversationType,
      this.replyedmessage,
      this.reactionsWithInfo,
      this.linkPreview,
      {this.replyedtarget,
      this.postcard,
      this.postType,
      this.eventId,
      this.event,
      this.hasEventSnapshot = false,
      this.isSharedEvent = false,
      this.attachment});

  /// Every field is defensive - a real persisted message threw here (Null
  /// is not a subtype of String) despite matching the Mongoose schema on
  /// paper, so something about the actual data doesn't match the fields
  /// this assumed were always present. Degrading missing fields to sane
  /// defaults beats losing the whole conversation to one malformed message.
  factory MessageContent.fromJson(Map<String, dynamic> json) {
    final postType = json["postType"]?.toString();
    final event = json['messageType'] == 'event' && json['content'] is Map
        ? Map<String, dynamic>.from(json['content'] as Map)
        : null;
    final eventId = event?['event_id']?.toString();
    final snapshot = parseMessageEvent(event?['event']);
    return MessageContent(
        (json["messageID"] ?? "").toString(),
        (json["conversationID"] ?? "").toString(),
        json["pendingID"]?.toString() ?? "",
        (json["sender"] ?? "").toString(),
        json["receivers"] is List
            ? (json["receivers"] as List)
                .map((receiver) => receiver.toString())
                .toList()
            : [],
        json["seeners"] is List
            ? (json["seeners"] as List)
                .map((seener) => seener.toString())
                .toList()
            : [],
        (event == null
                ? json['content'] ?? ''
                : event['text'] ?? 'An event was created.')
            .toString(),
        ActionDate.fromJson(json["messageDate"]),
        json["isReply"] == true,
        replyingToMessageId(json["replyingTo"]),
        json["reactions"] is List
            ? (json["reactions"] as List)
                .whereType<Map>()
                .map((reaction) =>
                    ReactionItem.fromJson(Map<String, dynamic>.from(reaction)))
                .toList()
            : [],
        json["isDeleted"] ?? false,
        (json["messageType"] ?? "text").toString(),
        (json["conversationType"] ?? "single").toString(),
        json["replyedmessage"] is List
            ? (json["replyedmessage"] as List)
                .whereType<Map>()
                .map((reply) =>
                    MessageContent.fromJson(Map<String, dynamic>.from(reply)))
                .toList()
            : [],
        json["reactionsWithInfo"] is List
            ? (json["reactionsWithInfo"] as List)
                .whereType<Map>()
                .map((reactionInfo) => UsersContactPreview.fromJson(
                    Map<String, dynamic>.from(reactionInfo)))
                .toList()
            : [],
        json["linkPreview"] is Map
            ? LinkPreviewData.fromJson(
                Map<String, dynamic>.from(json["linkPreview"]))
            : null,
        replyedtarget: ReplyTarget.tryParse(json["replyedtarget"]),
        postcard: ReplyTarget.tryParse(json["postcard"], postType: postType),
        postType: postType,
        eventId: eventId,
        event: snapshot?.id == eventId ? snapshot : null,
        hasEventSnapshot: event?.containsKey('event') ?? false,
        isSharedEvent: event?['shared_event'] == true,
        attachment: MessageAttachment.tryParse(json["attachment"]));
  }
}
