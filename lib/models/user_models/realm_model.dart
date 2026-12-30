import 'package:chatterloop_app/models/user_models/realm_policy_model.dart';

/// Item from GET /api/realm/my-list (Django, RealmSerializer - fields =
/// "__all__" plus annotated is_admin/is_member/is_follower/followers_count/
/// members). Not wrapped in {status, result} - plain DRF paginated response
/// {count, next, previous, results}, same as SearchResultUser. Only the
/// fields the entity switcher actually needs are modeled here.
class RealmSummary {
  /// Also the value community_realm.realm_id always mirrors (Realm.save()
  /// enforces that invariant) - this is what POST /api/user/entity/switch
  /// expects as `realm_id`, not the realm's own entity id.
  final String id;
  final String name;
  final String? slug;
  final String? profile;
  final String type;
  final bool isAdmin;

  const RealmSummary({
    required this.id,
    required this.name,
    this.slug,
    this.profile,
    required this.type,
    required this.isAdmin,
  });

  factory RealmSummary.fromJson(Map<String, dynamic> json) {
    return RealmSummary(
      id: (json["id"] ?? "").toString(),
      name: (json["name"] ?? "").toString(),
      slug: json["slug"]?.toString(),
      profile: json["profile"]?.toString(),
      type: (json["type"] ?? "page").toString(),
      isAdmin: json["is_admin"] == true,
    );
  }
}

/// GET `/api/user/auth/<slug>/` (Django, UserAuthentication.get) when the
/// looked-up account is a realm/page rather than a personal user - same
/// RealmSerializer field shape as RealmSummary above (fields="__all__" plus
/// the annotated counts), just with a few more display fields the read-only
/// realm profile screen wants that the switcher list doesn't need. Response
/// itself is {"data": {...}}, matching PublicProfile's envelope.
class RealmProfile {
  final RealmCapabilities capabilities;
  final Map<String, bool> features;
  final String? myRoleName;
  final String id;

  /// The realm's ENTITY id (RealmSerializer's `entity`). This - not `id` -
  /// is what follow and contact actions key on, since both are
  /// entity<->entity operations.
  final String entityId;
  final String name;
  final String? slug;
  final String? profile;
  final String? coverPhoto;
  final String? description;
  final String type;

  /// Set when this realm sits under another one - a group with a parent is a
  /// CHANNEL, which webapp treats as its own kind for the manage form (see
  /// realmFormFields). Nothing else distinguishes the two.
  ///
  /// The parent's ID. It arrives as an OBJECT (`{id, name, ...}`), not a string,
  /// which is worth stating because `json["parent"]?.toString()` on a Map yields
  /// the whole JSON - and that is what ended up printed under the realm's name
  /// where its parent was meant to be.
  final String? parent;

  /// The parent's display name, for the line under a channel's own name.
  final String? parentName;

  /// Page-only contact address, and group/server privacy. Both are manage-form
  /// fields rather than profile ones, which is why they were absent until the
  /// manage screen needed them.
  final String? email;
  final bool isPrivate;
  final bool requestPending;

  final int followersCount;

  /// Annotated onto the serializer alongside followers_count - the "7 member/s"
  /// line on a server card. Servers count members, not followers.
  final int membersCount;

  /// Whether the acting entity is already in this realm. Drives Join vs Leave
  /// on a directory card.
  final bool isMember;

  final bool isAdmin;

  /// MY role here: "owner" | "admin" | "moderator" | "member", or null when
  /// I am not a member. [isAdmin] cannot answer this - it is true for owner
  /// AND admin alike, while every rule that matters turns on the difference:
  /// only an owner may remove or re-role a fellow admin, transfer the realm,
  /// and only an owner is blocked from leaving it.
  ///
  /// Server-side it resolves acting-AS-the-realm to "owner", matching what
  /// the write routes allow (see community/annotations.py).
  final String? myRole;
  final int? myRoleId;

  /// Realm.is_verified - the same blue badge a person's profile gets. Arrives
  /// on every realm payload (RealmSerializer is fields="__all__"); the app
  /// simply wasn't reading it, so verified pages showed no badge anywhere.
  final bool isVerified;

  /// Whether the viewing entity already follows this realm - annotated onto
  /// the serializer alongside is_admin/is_member. Drives which of
  /// Follow/Following the profile shows.
  final bool isFollower;

  /// Connection state between the acting entity and this page. A Connection
  /// is entity<->entity, so a page can be a contact; the backend returns the
  /// same `connection` block the user profile does. All null when there is
  /// no connection (or when viewing your own page).
  final bool hasConnection;
  final bool? connectionAccomplished;
  final String? connectionId;
  final bool? isConnectionInitiator;

  const RealmProfile({
    this.capabilities = const RealmCapabilities(),
    this.features = const {},
    this.myRoleName,
    required this.id,
    required this.entityId,
    required this.name,
    this.slug,
    this.profile,
    this.coverPhoto,
    this.description,
    required this.type,
    this.parent,
    this.parentName,
    this.email,
    this.isPrivate = false,
    this.requestPending = false,
    required this.followersCount,
    this.membersCount = 0,
    this.isMember = false,
    required this.isAdmin,
    this.myRole,
    this.myRoleId,
    this.isVerified = false,
    this.isFollower = false,
    this.hasConnection = false,
    this.connectionAccomplished,
    this.connectionId,
    this.isConnectionInitiator,
  });

  factory RealmProfile.fromJson(Map<String, dynamic> json) {
    final connection = json["connection"] is Map
        ? Map<String, dynamic>.from(json["connection"])
        : const <String, dynamic>{};
    return RealmProfile(
      capabilities: RealmCapabilities.fromJson(json['capabilities']),
      features: json['features'] is Map
          ? Map.unmodifiable((json['features'] as Map)
              .map((key, value) => MapEntry(key.toString(), value == true)))
          : const {},
      myRoleName: json['my_role_name']?.toString(),
      id: (json["id"] ?? "").toString(),
      entityId: (json["entity"] ?? "").toString(),
      name: (json["name"] ?? "").toString(),
      slug: json["slug"]?.toString(),
      profile: json["profile"]?.toString(),
      coverPhoto: json["cover_photo"]?.toString(),
      description: json["description"]?.toString(),
      type: (json["type"] ?? "page").toString(),
      // An object, a bare id, or absent - all three arrive depending on the
      // endpoint, so unwrap rather than stringify.
      parent: json["parent"] is Map
          ? (json["parent"]["id"] ?? json["parent"]["realm_id"] ?? "")
              .toString()
          : json["parent"]?.toString(),
      parentName:
          json["parent"] is Map ? json["parent"]["name"]?.toString() : null,
      email: json["email"]?.toString(),
      isPrivate: json["is_private"] == true,
      requestPending: json["request_pending"] == true,
      followersCount: json["followers_count"] is int
          ? json["followers_count"]
          : int.tryParse(json["followers_count"]?.toString() ?? '') ?? 0,
      membersCount: json["members"] is int
          ? json["members"]
          : int.tryParse(json["members"]?.toString() ?? '') ?? 0,
      isMember: json["is_member"] == true,
      isAdmin: json["is_admin"] == true,
      myRole: json["my_role"]?.toString(),
      myRoleId: int.tryParse(json["my_role_id"]?.toString() ?? ""),
      isVerified: json["is_verified"] == true,
      isFollower: json["is_follower"] == true,
      hasConnection: connection["is_connection_present"] == true,
      connectionAccomplished: connection["is_connection_handshaked"] as bool?,
      connectionId: connection["connection_id"]?.toString(),
      isConnectionInitiator:
          connection["is_user_connection_initiator"] as bool?,
    );
  }
}

/// One person in a realm's roster - a member or a follower.
///
/// The two endpoints wrap their person differently (a member carries a
/// `entity`/`role`/`member_id`, a follower a `follower`/`follow_id`), but what
/// a ROW needs is identical, so both parse into this. [removalId] is whichever
/// id that list's remove call takes, which is the one place they genuinely
/// differ:
///
///   members   DELETE /realms/remove-user {realm_id, account_ids} - and
///             despite that field name it wants the ENTITY id. Web passes
///             `member.entity.id`, not `member.entity.details.id`. Sending the
///             account id is a request that returns fine and removes nobody.
///   followers DELETE /api/realm/realm-followers {realm_id, follow_id} - the
///             FOLLOW row's id.
class RealmPerson {
  final String entityId;
  final String accountId;
  final String displayName;
  final String handle;
  final String? profile;
  final bool isVerified;

  /// "user", "realm" or "bot" - the kind of entity this row is. Empty when
  /// the payload didn't carry it, which reads as "person" and matches how
  /// these rows behaved before bots could be members.
  final String entityType;

  /// A realm member's own type ("page", "server", ...). Null for a person or
  /// a bot. Only a PAGE is flagged - the rest are not members of things.
  final String? realmType;

  bool get isPage =>
      realmType == 'page' || (isRealmEntity && realmType == null);

  bool get isRealmEntity => entityType == 'realm';

  /// Members only; null for a follower, who has no role. "admin" or "member".
  final String? role;
  final int? roleId;

  /// The MEMBER ROW's id, which the role endpoint takes (member_id). Members
  /// only.
  final String memberId;
  final bool canRemove;

  /// The realm id carried ON THE ROW (`member.realm`). Web passes this to both
  /// remove and role rather than the realm the screen was opened with, and so
  /// does this - they are the same value in the normal case, and where they
  /// aren't, the row is the one telling the truth about where it lives.
  final String realmId;

  /// What this list's remove endpoint wants. Empty when the payload didn't
  /// carry it, which is what disables the row's remove action.
  final String removalId;

  const RealmPerson({
    required this.entityId,
    required this.accountId,
    required this.displayName,
    required this.handle,
    this.profile,
    this.isVerified = false,
    this.entityType = '',
    this.realmType,
    this.role,
    this.roleId,
    this.memberId = '',
    this.canRemove = false,
    this.realmId = '',
    this.removalId = '',
  });

  bool get isRealmAdmin => role == 'admin';

  bool get isBot => entityType == 'bot';

  /// Both shapes nest the person under `details` - a user contact preview
  /// (id/username/first_name/last_name/profile) for a follower, and the same
  /// under a flexible entity for a member. Everything below is defensive: a
  /// row whose person didn't resolve renders as an unnamed entry rather than
  /// taking the whole list down.
  static ({
    String id,
    String name,
    String handle,
    String? profile,
    bool badged,
    String? realmType,
  }) _person(dynamic raw) {
    final map =
        raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    final details =
        map["details"] is Map ? Map<String, dynamic>.from(map["details"]) : map;

    // A realm has a `name`; a user has first/middle/last. Whichever is
    // present is the display name.
    final realmName = (details["name"] ?? "").toString();
    final name = realmName.isNotEmpty
        ? realmName
        : [
            (details["first_name"] ?? "").toString(),
            (details["middle_name"] ?? "").toString(),
            (details["last_name"] ?? "").toString(),
          ].where((part) => part.isNotEmpty && part != "N/A").join(" ");

    final profile = details["profile"]?.toString();
    final realmType = details["type"]?.toString();
    return (
      id: (details["id"] ?? "").toString(),
      name: name,
      handle: (details["username"] ?? details["slug"] ?? "").toString(),
      profile: (profile == null || profile.isEmpty || profile == "N/A")
          ? null
          : profile,
      badged: details["is_badged"] == true || details["is_verified"] == true,
      realmType: (realmType == null || realmType.isEmpty) ? null : realmType,
    );
  }

  factory RealmPerson.fromMemberJson(Map<String, dynamic> json) {
    final entity = json["entity"];
    final person = _person(entity);
    final entityId = entity is Map ? (entity["id"] ?? "").toString() : "";
    return RealmPerson(
      entityId: entityId,
      accountId: person.id,
      displayName: person.name,
      handle: person.handle,
      profile: person.profile,
      isVerified: person.badged,
      entityType: entity is Map ? (entity["type"] ?? "").toString() : "",
      realmType: person.realmType,
      role: json["role"]?.toString(),
      roleId: int.tryParse(json["role_id"]?.toString() ?? ""),
      memberId: (json["member_id"] ?? "").toString(),
      canRemove: json["can_remove"] == true,
      realmId: (json["realm"] ?? "").toString(),
      // The ENTITY id, despite the endpoint calling the field `account_ids` -
      // web passes `member.entity.id` there, not `entity.details.id`. Sending
      // the account id instead is a request that succeeds and removes nobody.
      removalId: entityId,
    );
  }

  factory RealmPerson.fromFollowerJson(Map<String, dynamic> json) {
    final follower = json["follower"];
    final person = _person(follower);
    return RealmPerson(
      entityId: (follower is Map ? (follower["id"] ?? "").toString() : ""),
      accountId: person.id,
      displayName: person.name,
      handle: person.handle,
      profile: person.profile,
      isVerified: person.badged,
      removalId: (json["follow_id"] ?? "").toString(),
    );
  }
}

/// One person being added to a realm, in the shape /m/addnewmember wants.
///
/// Both ids are carried because the endpoint reads both: `entityID` names the
/// entity, while the top-level `id` (and the sibling `receivers` list) are
/// ACCOUNT ids, which is what the SSE fan-out targets. Web builds this from
/// `cnts.entity.details.id` / `cnts.entity.id`, and mixing the two up produces
/// a request that succeeds and adds nobody - the same trap as remove-user's
/// `account_ids`.
class RealmMemberInvite {
  final String accountId;
  final String entityId;
  final String username;
  final String fullName;

  const RealmMemberInvite({
    required this.accountId,
    required this.entityId,
    required this.username,
    required this.fullName,
  });

  Map<String, dynamic> toJson() => {
        'id': accountId,
        'entityID': entityId,
        'userID': username,
        'fullName': fullName,
      };
}

/// One channel inside a server - webapp's ChannelsListInterface.
///
/// [conversationId] is `groupID`, and it is the same id the conversation screen
/// takes: web navigates to `/servers/<serverID>/<groupID>` and its
/// ServerConversation hands that straight to ConversationV2. So a channel needs
/// no special conversation screen, only a different way in.
class ServerChannel {
  final String id;
  final String serverId;
  final String conversationId;
  final String name;
  final String? profile;

  /// "text" or "voice". Voice channels need the media stack, so callers gate
  /// on this rather than assuming every channel can be opened as a chat.
  final String type;
  final bool isPrivate;

  /// Unread messages waiting in this channel.
  ///
  /// The number lives INSIDE the array, at `messages[0].unread` - the array is
  /// a single-element wrapper. Reading its length instead yields 1 for every
  /// channel with anything unread, which is exactly how it looked: every badge
  /// stuck on "1".
  final int unreadCount;

  /// The clientIds in a voice room at fetch time - the payload's
  /// `voice_participants`, which the server fills from redis
  /// (getAllParticipants) rather than from Postgres. Empty for a text channel.
  ///
  /// The IDS, not a count: they seed VoiceRoomPresence, which then keeps the
  /// number live off the voice-joined / update_participants events. A count
  /// could not be patched by either (see that class).
  final List<String> voiceParticipantIds;

  const ServerChannel({
    required this.id,
    required this.serverId,
    required this.conversationId,
    required this.name,
    this.profile,
    required this.type,
    this.isPrivate = false,
    this.unreadCount = 0,
    this.voiceParticipantIds = const [],
  });

  bool get isVoice => type == 'voice';

  /// `messages` is `[{unread: 12}]`. Defensive at each step - an absent or
  /// reshaped array means "nothing unread" rather than a crash mid-list.
  static int _unreadOf(dynamic messages) {
    if (messages is! List || messages.isEmpty) return 0;
    final first = messages.first;
    if (first is! Map) return 0;
    final unread = first["unread"];
    if (unread is int) return unread;
    return int.tryParse(unread?.toString() ?? '') ?? 0;
  }

  factory ServerChannel.fromJson(Map<String, dynamic> json) {
    final profile = json["profile"]?.toString();
    return ServerChannel(
      id: (json["_id"] ?? "").toString(),
      serverId: (json["serverID"] ?? "").toString(),
      conversationId: (json["groupID"] ?? "").toString(),
      name: (json["groupName"] ?? "").toString(),
      profile: (profile == null || profile.isEmpty || profile == "N/A")
          ? null
          : profile,
      type: (json["type"] ?? "text").toString(),
      // `privacy` true means private, matching the conversation payload's own
      // `privacy` field rather than the realm serializer's `is_private`.
      isPrivate: json["privacy"] == true,
      unreadCount: _unreadOf(json["messages"]),
      voiceParticipantIds: json["voice_participants"] is List
          ? (json["voice_participants"] as List)
              .whereType<Map>()
              .map((item) =>
                  (item["clientID"] ?? item["clientId"] ?? '').toString())
              .where((id) => id.isNotEmpty)
              .toList()
          : const [],
    );
  }
}
