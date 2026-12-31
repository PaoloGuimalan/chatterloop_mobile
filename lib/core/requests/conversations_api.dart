// Conversation list + thread + messaging endpoints (Node backend). Mirrors
// chatterloop_mobile/lib/services/conversations_api.dart's role.

import 'dart:convert';

import 'package:chatterloop_app/core/calls/voice_room_presence.dart';
import 'package:chatterloop_app/core/media/media_uploader.dart';
import 'package:chatterloop_app/core/requests/api_client.dart';
import 'package:chatterloop_app/core/requests/jwt_codec.dart';
import 'package:chatterloop_app/core/requests/reported_action.dart';
import 'package:chatterloop_app/core/ui/cl_alerts.dart';
import 'package:chatterloop_app/core/utils/chat_commands.dart';
import 'package:chatterloop_app/core/utils/content_validator.dart';
import 'package:chatterloop_app/core/utils/date_words.dart';
import 'package:chatterloop_app/core/utils/endpoints.dart';
import 'package:chatterloop_app/core/utils/upload_limits.dart';
import 'package:chatterloop_app/models/http_models/request_models.dart';
import 'package:chatterloop_app/models/http_models/response_models.dart';
import 'package:chatterloop_app/models/messages_models/conversation_files_model.dart';
import 'package:chatterloop_app/models/messages_models/conversation_info_model.dart';
import 'package:chatterloop_app/models/messages_models/messages_list_model.dart';
import 'package:chatterloop_app/models/messages_models/send_post_targets_model.dart';
import 'package:chatterloop_app/models/util_models/conversation_utils_model.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

class ConversationsApi {
  final _dio = ApiClient.instance.dio;
  final _endpoints = Endpoints();

  /// type is one of "common" | "direct" | "groups" | "servers" (matches
  /// the tab filter on webapp's Messages screen). page/range/type are all
  /// sent as headers, not query params - that's how the real endpoint
  /// reads them. Response is plain JSON at response.data.result (NOT the
  /// JWT-signed-token-wrapped shape most other /m and /u endpoints use).
  ///
  /// `hasNext` is a BOOL, not a cursor: the server computes it as
  /// `total - range * page > 0` and sends a plain boolean (routes/messages/
  /// index.js's GET /conversations). This used to be exposed as
  /// `String? next` via `result["next"]?.toString()`, which turned a `false`
  /// into the non-null string "false" - so "is there another page" was
  /// permanently true, and the Messages list re-fetched a nonexistent page
  /// every single time it was scrolled to the bottom. Parsed the same way as
  /// getArchivesRequest below, which always had it right.
  Future<({List<MessageItem> items, int total, bool hasNext})?>
      getConversationListRequest(
          {String type = "common", int page = 1, int range = 20}) async {
    ContentValidator()
        .printer('${_endpoints.apiUrl}${_endpoints.getConversationList}');
    try {
      final response = await _dio.get(_endpoints.getConversationList,
          options: Options(headers: {
            'type': type,
            'page': page.toString(),
            'range': range.toString(),
          }));

      final result = response.data["result"];
      if (result is! Map) return null;
      final items = result["items"];
      if (items is! List) return null;

      final parsed = items
          .whereType<Map>()
          .map((item) => MessageItem.fromJson(Map<String, dynamic>.from(item)))
          .toList();

      // Seed which conversations have a call running, the same way the
      // channels list seeds it for voice channels. Web does this from the
      // identical payload (ConversationV2.tsx / Messages.tsx bulk-set
      // previewparticipants off `voice_participants`).
      //
      // Without it presence would only ever be known for calls that started
      // while this app was already running and listening - so opening the app
      // mid-call would show nothing live, and the call button would ring a
      // conversation that is already talking.
      for (final item in parsed) {
        if (item.conversationID.isEmpty) continue;
        VoiceRoomPresence.instance
            .seedParticipants(item.conversationID, item.voiceParticipants);
      }

      return (
        items: parsed,
        total: _intValue(result["total"]),
        hasNext: result["next"] == true,
      );
    } catch (e) {
      if (kDebugMode) {
        print("ERROR");
        print(e);
      }
      return null;
    }
  }

  /// Archived conversations - GET /m/archives (page/range as headers, same as
  /// getConversationListRequest). Same item shape, but they live under
  /// result["archives"] and `next` is a bool. Mirrors webapp's
  /// ManualInitConversationListRequest.
  Future<({List<MessageItem> items, bool hasNext, int total})?>
      getArchivesRequest(
          {required String myEntityId, int page = 1, int range = 20}) async {
    try {
      final response = await _dio.get(_endpoints.archives,
          options: Options(headers: {
            'page': page.toString(),
            'range': range.toString(),
          }));
      final result = response.data["result"];
      if (result is! Map) return null;
      final archives = result["archives"];
      if (archives is! List) return null;
      return (
        items: archives.whereType<Map>().map((item) {
          final m = Map<String, dynamic>.from(item);
          // /m/archives returns the raw users/groupdetails/serverdetails
          // shape, NOT the resolved `details` object /m/conversations gives -
          // so synthesize `details` here (the same display resolution the
          // webapp's ArchivedMessages does inline), or every card renders as
          // "?"/no-name.
          m["details"] = _archiveDetails(m, myEntityId);
          return MessageItem.fromJson(m);
        }).toList(),
        hasNext: result["next"] == true,
        total: _intValue(result["total"]),
      );
    } catch (e) {
      if (kDebugMode) print("ERROR getArchives: $e");
      return null;
    }
  }

  /// Resolve a /m/conversations-style `details` object from an archive item's
  /// raw shape: single -> the OTHER participant; group -> groupdetails;
  /// channel/server -> serverdetails (falling back to groupdetails).
  static Map<String, dynamic> _archiveDetails(
      Map<String, dynamic> item, String myEntityId) {
    final type = (item["conversationType"] ?? "single").toString();

    String cleanProfile(dynamic v) {
      final s = v?.toString();
      return (s == null || s.isEmpty || s == "N/A") ? "none" : s;
    }

    if (type == "single") {
      final users = (item["users"] as List?)?.whereType<Map>().toList() ?? [];
      Map other = users.firstWhere(
        (u) => (u["entityID"] ?? u["_id"])?.toString() != myEntityId,
        orElse: () => users.isNotEmpty ? users.first : const {},
      );
      final fullname = other["fullname"] is Map ? other["fullname"] as Map : {};
      final first = (fullname["firstName"] ?? "").toString();
      final middle = (fullname["middleName"] ?? "").toString();
      final last = (fullname["lastName"] ?? "").toString();
      final displayName = [
        first,
        if (middle.isNotEmpty && middle != "N/A") middle,
        last,
      ].where((s) => s.trim().isNotEmpty).join(" ");
      final entityId = (other["entityID"] ?? other["_id"] ?? "").toString();
      return {
        "id": entityId,
        "entity_id": entityId,
        "username": (other["userID"] ?? other["username"] ?? "").toString(),
        "display_name": displayName,
        "profile": cleanProfile(other["profile"]),
        // The archives row carries these under the same camelCase keys the
        // /m/conversations counterpart query does (entityType/realmType/
        // isVerified) - ConversationDisplayDetails.fromJson reads the
        // snake_case names /m/conversations sends, so without this remap a
        // bot or page in the archived list showed no icon and no badge even
        // though the server was already sending the values.
        "type": other["entityType"],
        "realm_type": other["realmType"],
        "is_verified": other["isVerified"] == true,
      };
    }

    final conversationId = (item["conversationID"] ?? "").toString();
    if (type == "group") {
      final gd = item["groupdetails"] is Map ? item["groupdetails"] as Map : {};
      return {
        "id": conversationId,
        "entity_id": conversationId,
        "username": "",
        "display_name": (gd["groupName"] ?? "").toString(),
        "profile": cleanProfile(gd["profile"]),
      };
    }

    // channel / server
    final sd = item["serverdetails"] is Map ? item["serverdetails"] as Map : {};
    final gd = item["groupdetails"] is Map ? item["groupdetails"] as Map : {};
    return {
      "id": conversationId,
      "entity_id": conversationId,
      "username": "",
      "display_name": (sd["serverName"] ?? gd["groupName"] ?? "").toString(),
      "profile": cleanProfile(sd["profile"]),
    };
  }

  /// POST /m/history {conversationID, action} - archive | unarchive | clear
  /// (clear = delete the conversation for the user). Mirrors webapp's
  /// UpdateChatHistoryRequest.
  Future<bool> updateChatHistoryRequest(String conversationID, String action) {
    return reportedAction(
      () => _dio.post(_endpoints.chatHistory,
          data: {'conversationID': conversationID, 'action': action}),
      failure: switch (action) {
        'archive' => "We couldn't archive that conversation.",
        'unarchive' => "We couldn't unarchive that conversation.",
        'clear' => "We couldn't delete that conversation.",
        _ => "We couldn't update that conversation.",
      },
    );
  }

  /// One-time snapshot of which contacts are currently online, plus a
  /// last-seen timestamp for the rest (GET /u/activecontacts) - matches
  /// webapp's ActiveContactsRequest, called once on app init. Live changes
  /// after that arrive via individual "active_users" SSE events instead
  /// (see sse_events.dart), since this snapshot alone would go stale the
  /// moment anyone connects/disconnects. Plain {status, result: [{_id,
  /// sessionStatus, sessiondate}]} JSON, not JWT-signed.
  Future<Map<String, PresenceInfo>> getActiveContactsRequest() async {
    try {
      final response = await _dio.get(_endpoints.activeContacts);
      if (response.data["status"] != true) return {};
      final result = response.data["result"];
      if (result is! List) return {};
      final presence = <String, PresenceInfo>{};
      for (final row in result.whereType<Map>()) {
        final entityId = row["_id"]?.toString();
        if (entityId == null || entityId.isEmpty) continue;
        final online = row["sessionStatus"] == true;
        final sessiondate =
            row["sessiondate"] is Map ? row["sessiondate"] as Map : null;
        presence[entityId] = PresenceInfo(
          online: online,
          lastSeen: online
              ? null
              : parseServerTimestamp(sessiondate?["date"]?.toString()),
        );
      }
      return presence;
    } catch (e) {
      if (kDebugMode) {
        print("ERROR");
        print(e);
      }
      return {};
    }
  }

  int _intValue(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  /// Must resolve before initConversationRequest/getConversationInfoRequest
  /// are called - see the doc comment on Endpoints.getConversationSetup.
  /// Unlike those two, the response here is plain JSON, not a signed JWT.
  Future<Map<String, dynamic>?> getConversationSetupRequest(
      String conversationID) async {
    ContentValidator().printer(
        '${_endpoints.apiUrl}${_endpoints.getConversationSetup}$conversationID');
    try {
      final response =
          await _dio.get('${_endpoints.getConversationSetup}$conversationID');
      if (response.data["status"] != true) return null;
      final result = response.data["result"];
      return result is Map ? Map<String, dynamic>.from(result) : null;
    } catch (e) {
      if (kDebugMode) {
        print("ERROR");
        print(e);
      }
      return null;
    }
  }

  /// page is required, not optional - routes/users/index.js's
  /// GET /initConversation/:conversationID does
  /// `$skip: (parseInt(page) - 1) * parseInt(range)` with no fallback.
  /// Without a page header that's NaN, the Mongo aggregation rejects, and
  /// the route responds {status:false} - silently, no thrown exception on
  /// this end, which is why this returned null with nothing printed.
  /// Matches webapp's InitConversationRequest (page: page || 1).
  Future<EncodedResponse?> initConversationRequest(
      String conversationID, int range,
      {int page = 1}) async {
    ContentValidator().printer(
        '${_endpoints.apiUrl}${_endpoints.initConversation}$conversationID');
    try {
      final response =
          await _dio.get('${_endpoints.initConversation}$conversationID',
              options: Options(headers: {
                'page': page.toString(),
                'range': range.toString(),
              }));
      if (response.data["status"] == false) return null;
      return EncodedResponse(response.data["result"]);
    } catch (e) {
      if (kDebugMode) {
        print("ERROR");
        print(e);
      }
      return null;
    }
  }

  /// [getConversationInfoRequest] decoded into a model.
  ///
  /// The unwrap is deliberately self-detecting rather than a fixed depth: a
  /// normally-populated response is double-wrapped ({data: {data: {...}}}),
  /// but the degenerate formatConnectionData([]) case yields {} with no
  /// nested "data" to unwrap. See getConversationInfoProcess in
  /// conversation_view.dart, which still has its own copy of this walk - the
  /// two must agree, and this is the one new callers should use.
  Future<ConversationInfoModel?> getConversationInfoModelRequest(
      String conversationID, String conversationType) async {
    final response =
        await getConversationInfoRequest(conversationID, conversationType);
    if (response == null) return null;
    final decoded = JwtCodec.decode(response.result);
    final level1 = decoded?["data"];
    final raw =
        (level1 is Map && level1["data"] is Map) ? level1["data"] : level1;
    if (raw is! Map) return null;
    return ConversationInfoModel.fromJson(Map<String, dynamic>.from(raw));
  }

  /// The "/command" menu for one conversation.
  ///
  /// Plain JSON, not JWT-encoded: nothing here is a secret. The server sends
  /// an allow-listed shape - name, description, responder, owning bot - and
  /// never the webhook url or its headers, which carry credentials.
  ///
  /// An empty list on any failure. A composer with no menu is a composer
  /// where commands must be typed in full, which is how it worked before -
  /// not a reason to show an error over the message thread.
  Future<List<ChatCommand>> getConversationCommandsRequest(
      String conversationID) async {
    if (conversationID.isEmpty) return const [];
    try {
      final response = await _dio
          .get('${_endpoints.getConversationCommands}$conversationID/commands');
      if (response.data is! Map || response.data["status"] == false) {
        return const [];
      }
      final raw = response.data["commands"];
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map(
              (entry) => ChatCommand.fromJson(Map<String, dynamic>.from(entry)))
          .where((command) => command.name.isNotEmpty)
          .toList();
    } catch (e) {
      if (kDebugMode) {
        print("failed to load the command menu: $e");
      }
      return const [];
    }
  }

  /// One page of the files shared in a conversation, for the info screen's
  /// media strip and the Photos/Videos/Audio/Files screen behind it.
  ///
  /// Its own endpoint, fetched only when one of those is open: the list used
  /// to ride along, whole, on every /conversationinfo call. Plain JSON.
  ///
  /// [cursor] is the previous page's `nextCursor`. Null on any failure, so
  /// the caller can tell "failed" from "nothing shared".
  Future<ConversationFilesPage?> getConversationFilesRequest({
    required String conversationID,
    required String conversationType,
    required List<ConversationFileKind> kinds,
    String? cursor,
    int? limit,
  }) async {
    try {
      final response = await _dio.get(
        '${_endpoints.getConversationFiles}$conversationID/$conversationType',
        queryParameters: {
          'types': kinds.map((kind) => kind.wire).join(','),
          if (limit != null) 'limit': limit,
          if (cursor != null) 'cursor': cursor,
        },
      );
      if (response.data is! Map || response.data["status"] != true) {
        return null;
      }
      return ConversationFilesPage.fromJson(
          Map<String, dynamic>.from(response.data));
    } catch (e) {
      if (kDebugMode) {
        print("failed to load conversation files: $e");
      }
      return null;
    }
  }

  Future<EncodedResponse?> getConversationInfoRequest(
      String conversationID, String conversationType) async {
    ContentValidator().printer(
        '${_endpoints.apiUrl}${_endpoints.getConversationInfo}$conversationID/$conversationType');
    try {
      final response = await _dio.get(
          '${_endpoints.getConversationInfo}$conversationID/$conversationType');
      if (response.data["status"] == false) return null;
      return EncodedResponse(response.data["result"]);
    } catch (e) {
      if (kDebugMode) {
        print("ERROR");
        print(e);
      }
      return null;
    }
  }

  /// Response is {status, message, seen: messageIDs} (server/routes/users/
  /// index.js) - `seen` echoes back the full input messageIDs list, not a
  /// JWT-encoded payload like most other endpoints in this file. Used to
  /// prune whichever of those IDs the caller was still waiting to confirm,
  /// matching webapp's SeenMessageRequest .then(response => ...response
  /// .seen...). Previously this wrapped response.data["message"] (a plain
  /// status string) in an EncodedResponse, which is the wrong field
  /// entirely and nothing meaningful could be built on top of it.
  Future<List<String>?> seenNewMessagesRequest(
      ISeenNewMessagesRequest payload, int range) async {
    ContentValidator()
        .printer('${_endpoints.apiUrl}${_endpoints.seenNewMessages}');
    try {
      final response = await _dio.post(_endpoints.seenNewMessages,
          data: {"token": JwtCodec.sign(payload.toJson())},
          options: Options(headers: {'range': range.toString()}));
      if (response.data["status"] == false) return null;
      final seen = response.data["seen"];
      if (seen is! List) return null;
      return seen.map((id) => id.toString()).toList();
    } catch (e) {
      if (kDebugMode) {
        print("ERROR");
        print(e);
      }
      return null;
    }
  }

  Future<EncodedResponse?> isTypingRequest(IisTypingRequest payload) async {
    ContentValidator()
        .printer('${_endpoints.apiUrl}${_endpoints.postIsTyping}');
    try {
      final response = await _dio.post(_endpoints.postIsTyping,
          data: {"token": JwtCodec.sign(payload.toJson())});
      if (response.data["status"] == false) return null;
      return EncodedResponse(response.data["message"]);
    } catch (e) {
      if (kDebugMode) {
        print("ERROR");
        print(e);
      }
      return null;
    }
  }

  Future<EncodedResponse?> sendMessageRequest(
      ISendMessagePayload payload) async {
    ContentValidator()
        .printer('${_endpoints.apiUrl}${_endpoints.sendNewMessage}');
    try {
      final response = await _dio.post(_endpoints.sendNewMessage,
          data: {"token": JwtCodec.sign(payload.toJson())});
      if (response.data["status"] == false) return null;
      return EncodedResponse(response.data["message"]);
    } catch (e) {
      if (kDebugMode) {
        print("ERROR");
        print(e);
      }
      return null;
    }
  }

  /// How many destinations one "Send in message" may reach - the server's
  /// SEND_POST_MAX_CONVERSATIONS, which rejects more.
  static const sendPostMaxConversations = 10;

  /// Who "Send in message" can reach, filtered by [query]: people and pages
  /// (ANYONE matching, not only existing chats), your group chats, and the
  /// server channels you are in (server: GET /u/sendPostTargets).
  Future<SendPostTargets?> getSendPostTargetsRequest(String query) async {
    ContentValidator()
        .printer('${_endpoints.apiUrl}${_endpoints.sendPostTargets}');
    try {
      final response = await _dio
          .get(_endpoints.sendPostTargets, queryParameters: {'q': query});
      final result = response.data["result"];
      if (response.data["status"] == false || result is! Map) return null;
      return SendPostTargets.fromJson(Map<String, dynamic>.from(result));
    } catch (e) {
      if (kDebugMode) {
        print("ERROR");
        print(e);
      }
      return null;
    }
  }

  /// "Send in message" (webapp SendPostRequest): the post to each of
  /// [targets] as a message replying to it, with [note] as its text. A person
  /// or page is reached even with no chat yet - the server opens one the way
  /// /m/crtc does.
  ///
  /// Null when the request itself fails; otherwise how many went through and
  /// how many did not. It counts as ONE share of the post however many chats
  /// it reaches.
  Future<({int sent, int failed})?> sendPostRequest({
    String? postId,
    Map<String, dynamic>? sharedEvent,
    required List<SendPostTarget> targets,
    String note = "",
  }) async {
    assert((postId == null) != (sharedEvent == null));
    ContentValidator().printer('${_endpoints.apiUrl}${_endpoints.sendPost}');
    return reportedRequest(
      () => _dio.post(_endpoints.sendPost, data: {
        "token": JwtCodec.sign({
          if (postId != null) "postID": postId,
          if (sharedEvent != null) "sharedEvent": sharedEvent,
          "targets": targets.map((target) => target.toJson()).toList(),
          "content": note,
        }),
      }),
      failure: sharedEvent == null
          ? "We couldn't send that post."
          : "We couldn't send that event.",
      parse: (response) {
        final result = response.data["result"];
        if (result is! Map) return null;
        final results = result["results"] is List
            ? (result["results"] as List).whereType<Map>()
            : const <Map>[];
        return (
          sent: result["sent"] is int ? result["sent"] as int : 0,
          failed: results.where((entry) => entry["status"] != true).length,
        );
      },
    );
  }

  /// Matches webapp's SendFilesRequest (ConversationV2.tsx). The files go
  /// straight to storage first (core/media/media_uploader.dart), each pending
  /// bubble showing its own progress through UploadProgress (keyed by its
  /// pending id); then the server turns each upload into a message, under the
  /// message id it reserved for it. pendingIDs are index-aligned with
  /// filePaths. [voiceNote] uploads under the voice note limit.
  Future<bool> sendFilesRequest({
    required String conversationID,
    required bool isReply,
    required String replyingTo,
    required String conversationType,
    required List<String> pendingIDs,
    required List<String> filePaths,
    bool voiceNote = false,
  }) async {
    ContentValidator().printer('${_endpoints.apiUrl}${_endpoints.sendFiles}');
    try {
      final uploaded = await MediaUploader(api: _dio).upload(
        purpose: voiceNote ? UploadFeature.voiceNote : UploadFeature.message,
        paths: filePaths,
        context: {'conversationID': conversationID},
        progressKeys: pendingIDs,
      );
      final response = await _dio.post(_endpoints.sendFiles, data: {
        'conversationID': conversationID,
        'uploadIDs': [for (final u in uploaded) u.uploadId],
        'pendingIDs': pendingIDs,
        'isReply': isReply,
        'replyingTo': replyingTo,
        'conversationType': conversationType,
      });
      return response.data["status"] != false;
    } on UploadFailure catch (e) {
      CLAlerts.error(e.message);
      return false;
    } catch (e) {
      if (kDebugMode) {
        print("ERROR");
        print(e);
      }
      return false;
    }
  }

  /// Matches webapp's ReactToMessageRequest (POST /m/addreaction, JWT-signed
  /// body, x-access-token auth via ApiClient's interceptor) - server just
  /// pushes newreaction onto the message's reactions array and broadcasts a
  /// bare SSE signal (routes/messages/index.js), no data comes back in the
  /// response worth reading, hence the bool return.
  Future<bool> reactToMessageRequest(IReactToMessageRequest payload) async {
    ContentValidator().printer('${_endpoints.apiUrl}${_endpoints.addReaction}');
    try {
      final response = await _dio.post(_endpoints.addReaction,
          data: {"token": JwtCodec.sign(payload.toJson())});
      return response.data["status"] != false;
    } catch (e) {
      if (kDebugMode) {
        print("ERROR");
        print(e);
      }
      return false;
    }
  }

  /// Set the acting entity's reaction: pass an emoji to add or change it, or
  /// null to remove. Mirrors webapp's SetMessageReactionRequest.
  ///
  /// No entity id is sent - the server reads it from the JWT, which is what
  /// makes this only ever able to touch your own reaction. `userID` is the
  /// user_account row id, kept because the server stores it alongside for the
  /// reactor-name lookup (see the note in _submitReaction).
  Future<bool> setMessageReactionRequest({
    required String conversationID,
    required String messageID,
    required String userID,
    required String? emoji,
  }) async {
    try {
      final response = await _dio.post(_endpoints.setReaction, data: {
        "token": JwtCodec.sign({
          "conversationID": conversationID,
          "messageID": messageID,
          "userID": userID,
          "emoji": emoji,
        })
      });
      return response.data?["status"] != false;
    } catch (e) {
      if (kDebugMode) {
        print("ERROR setMessageReaction: $e");
      }
      return false;
    }
  }

  /// Matches webapp's DeleteMessageRequest (POST /m/deletemessage,
  /// JWT-signed body) - server enforces sender-only ownership and does a
  /// soft delete (isDeleted: true), then broadcasts it over the same
  /// "messages_list" SSE channel with deletedMessageID set. No optimistic
  /// local mutation here - the actual isDeleted flip happens when that SSE
  /// event round-trips back in conversation_view.dart, same as webapp.
  Future<bool> deleteMessageRequest(IDeleteMessageRequest payload) async {
    ContentValidator()
        .printer('${_endpoints.apiUrl}${_endpoints.deleteMessage}');
    try {
      final response = await _dio.post(_endpoints.deleteMessage,
          data: {"token": JwtCodec.sign(payload.toJson())});
      return response.data["status"] != false;
    } catch (e) {
      if (kDebugMode) {
        print("ERROR");
        print(e);
      }
      return false;
    }
  }

  /// Reply assist v2 - sends the ANCHOR message and lets the server build the
  /// context window itself (10 messages above, 10 below), matching the webapp
  /// (`ReplyAssistRequest(conversationID, isReplying.replyingTo)`).
  ///
  /// Replaces the v1 `messageIDs` payload, where the client shipped a
  /// hand-picked list. Two context-building paths existed server side because
  /// of that, and the two clients produced different answers for the same
  /// conversation. The legacy branch in server/routes/promptings/index.js can
  /// only be deleted a release AFTER this ships - older builds keep sending
  /// `messageIDs` until users update.
  Future<MessageBasedResponse?> postReplyAssistRequest(
      String conversationID, String messageID) async {
    ContentValidator().printer('${_endpoints.apiUrl}${_endpoints.replyAssist}');
    try {
      final response = await _dio.post(_endpoints.replyAssist,
          data: jsonEncode({
            "conversationID": conversationID,
            "messageID": messageID,
          }));
      if (response.data["status"] == false) return null;
      return MessageBasedResponse(response.data["message"]);
    } catch (e) {
      if (kDebugMode) {
        print("ERROR");
        print(e);
      }
      return null;
    }
  }

  /// Get-or-create a direct-message conversation with another entity -
  /// matches webapp's CreateInitialConversation, used by a profile's
  /// "Message" button when there's no existing conversation/connection to
  /// route to yet.
  ///
  /// Every "Message" button funnels through here, and starting a chat is a
  /// permission the server enforces (conversations.create) - so a failure is
  /// reported, with the server's reason. Pass [report] false where the caller
  /// words its own failure (a moment reply saying it couldn't reach them).
  Future<String?> createInitialConversationRequest(String otherEntityID,
      {bool report = true}) async {
    Future<Response<dynamic>> send() =>
        _dio.post('/m/crtc', data: {'otherEntityID': otherEntityID});
    String? idFrom(Response<dynamic> response) {
      final id = response.data is Map
          ? response.data["conversationID"]?.toString()
          : null;
      return id == null || id.isEmpty ? null : id;
    }

    if (report) {
      return reportedRequest(send,
          failure: "We couldn't open that conversation.", parse: idFrom);
    }
    try {
      final response = await send();
      if (response.data["status"] == false) return null;
      return idFrom(response);
    } catch (e) {
      if (kDebugMode) {
        print("ERROR");
        print(e);
      }
      return null;
    }
  }
}
