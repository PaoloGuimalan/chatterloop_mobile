import 'package:chatterloop_app/core/requests/api_client.dart';
import 'package:chatterloop_app/core/requests/map_directions_api.dart';
import 'package:chatterloop_app/core/requests/map_item_icon.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/models/user_models/realm_model.dart';
import 'package:dio/dio.dart';

typedef EventJson = Map<String, dynamic>;
typedef EventPage<T> = ({List<T> items, bool more});
typedef ProfileEventsPage = ({
  ProfileEventOwner owner,
  List<ProfileEvent> items,
  bool more,
});

String eventLocation(String eventId, {String? occurrenceKey}) => Uri(
      pathSegments: ['', 'events', eventId],
      queryParameters:
          occurrenceKey == null ? null : {'occurrence': occurrenceKey},
    ).toString();

enum ProfileEventScope { all, hosted, joined }

class ProfileEventOwner {
  ProfileEventOwner.fromJson(EventJson json)
      : id = '${json['id'] ?? ''}',
        name = '${json['name'] ?? ''}',
        handle = '${json['handle'] ?? ''}',
        type = '${json['type'] ?? ''}',
        profile = json['profile'] as String?;

  final String id;
  final String name;
  final String handle;
  final String type;
  final String? profile;
}

class ProfileEvent {
  ProfileEvent.fromJson(EventJson json)
      : id = '${json['id'] ?? ''}',
        occurrence = json['occurrence_id'] as String?,
        title = '${json['title'] ?? ''}',
        startsAt = _date(json['starts_at']),
        endsAt = _date(json['ends_at']),
        venue = json['venue_label'] as String?,
        access = '${json['access'] ?? 'public'}',
        hosted = json['relation'] == 'hosted';

  final String id;
  final String? occurrence;
  final String title;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final String? venue;
  final String access;
  final bool hosted;

  String get location => eventLocation(id, occurrenceKey: occurrence);
}

enum CalendarScope {
  all('All events'),
  hosted('Hosted'),
  joined('Joined'),
  invitations('Invitations');

  const CalendarScope(this.label);
  final String label;
}

class CalendarEvent {
  const CalendarEvent({
    required this.id,
    required this.title,
    required this.host,
    this.community,
    this.group,
    this.occurrenceKey,
    this.description,
    this.access = 'public',
    this.status = 'upcoming',
    this.attendance = 'none',
    this.joined = false,
    this.canManage = false,
    this.canJoin = false,
    this.canRequest = false,
    bool? canLeave,
    this.inviteId,
    this.startsAt,
    this.endsAt,
    this.timeZone = '',
    this.repeatFrequency = 'none',
    this.repeatWeekdays = const [],
    this.meetingFormat,
    this.venue,
    this.conference,
    this.externalMeetingUrl,
    this.announcementAudience,
    this.startsLocal,
    this.endsLocal,
    this.isRescheduled = false,
  }) : canLeave = canLeave ?? (joined && !canManage);

  factory CalendarEvent.fromJson(EventJson json) => CalendarEvent(
        id: '${json['id']}',
        occurrenceKey: json['occurrence_id'] as String?,
        title: json['title'] as String? ?? 'Event',
        description: json['description'] as String?,
        access: json['access'] as String? ?? 'public',
        status: json['status'] as String? ?? 'upcoming',
        attendance: json['attendance'] as String? ?? 'none',
        joined: json['joined'] == true,
        canManage: json['can_manage'] == true,
        canJoin: json['can_join'] == true,
        canRequest: json['can_request'] == true,
        canLeave: json['can_leave'] as bool?,
        inviteId: json['invite_id'] as String?,
        startsAt: _date(json['starts_at']),
        endsAt: _date(json['ends_at']),
        timeZone: json['time_zone'] as String? ?? '',
        repeatFrequency: json['repeat_frequency'] as String? ?? 'none',
        repeatWeekdays: (json['repeat_weekdays'] as List? ?? const [])
            .whereType<int>()
            .where((day) => day >= 0 && day <= 6)
            .toList(),
        meetingFormat: json['meeting_format'] as String?,
        host: EventHost.fromJson(_json(json['host']) ?? const {}),
        community: switch (_json(json['community'])) {
          final community? => EventHost.fromJson(community),
          null => null,
        },
        group: switch (_json(json['group'])) {
          final group? => EventHost.fromJson(group),
          null => null,
        },
        venue: switch (_json(json['venue'])) {
          final venue? => EventVenue.fromJson(venue),
          null => null,
        },
        conference: switch (_json(json['conference'])) {
          final conference? => EventConference.fromJson(conference),
          null => null,
        },
        externalMeetingUrl: json['external_meeting_url'] as String?,
        announcementAudience: json['announcement_audience'] as String?,
        startsLocal: json['starts_local'] as String?,
        endsLocal: json['ends_local'] as String?,
        isRescheduled: json['is_rescheduled'] == true,
      );

  final String id;
  final String title;
  final EventHost host;
  final EventHost? community;
  final EventHost? group;
  final String? occurrenceKey;
  final String? description;
  final String access;
  final String status;
  final String attendance;
  final bool joined;
  final bool canManage;
  final bool canJoin;
  final bool canRequest;
  final bool canLeave;
  final String? inviteId;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final String timeZone;
  final String repeatFrequency;
  final List<int> repeatWeekdays;
  final String? meetingFormat;
  final EventVenue? venue;
  final EventConference? conference;
  final String? externalMeetingUrl;
  final String? announcementAudience;
  final String? startsLocal;
  final String? endsLocal;
  final bool isRescheduled;

  bool get isRecurring => repeatFrequency != 'none';
  bool get isOver => status == 'ended' || status == 'canceled';
  bool get isRestricted => access == 'private' && !joined && !canManage;
  EventHost? get hostingCommunity =>
      community ?? (host.type == 'community' ? host : null);
  EventHost? get hostingRealm {
    final parent = community ?? group;
    return host.isProfile &&
            parent != null &&
            parent.name.isNotEmpty &&
            parent.entityId != host.entityId
        ? parent
        : null;
  }

  EventJson get shareReference => {
        'event_id': id,
        if (occurrenceKey != null) 'occurrence_id': occurrenceKey,
      };
  String get location => eventLocation(id, occurrenceKey: occurrenceKey);
}

class EventHost {
  const EventHost({
    required this.name,
    required this.type,
    this.entityId,
    this.realmId,
    this.profile,
    this.hostAsOptions = const [],
    this.isVerified = false,
    this.activeHostVerified,
  });

  factory EventHost.fromJson(EventJson json, {bool? activeHostVerified}) =>
      EventHost(
        entityId: json['entity_id']?.toString(),
        realmId: (json['realm_id'] ?? json['id'])?.toString(),
        type: json['type'] as String? ?? 'user',
        name: json['name'] as String? ?? '',
        profile: json['profile'] as String?,
        hostAsOptions: (json['host_as_options'] as List? ?? const [])
            .whereType<String>()
            .where((mode) => mode == 'community' || mode == 'self')
            .toList(),
        isVerified: json['is_verified'] == true,
        activeHostVerified: activeHostVerified,
      );

  final String? entityId;
  final String? realmId;
  final String type;
  final String name;
  final String? profile;
  final List<String> hostAsOptions;
  final bool isVerified;
  final bool? activeHostVerified;

  bool get isProfile => type == 'user' || type == 'page';

  String get typeLabel => switch (type) {
        'community' => 'Community',
        'group' => 'Group chat',
        'page' => 'Active page',
        _ => 'Personal profile',
      };
}

class EventVenue {
  const EventVenue({
    required this.label,
    this.address = '',
    this.instructions = '',
    this.latitude,
    this.longitude,
    this.placeId,
    this.placeToken,
    this.mapItemId,
    this.type = MapPlaceType.unknown,
    this.isVerified = false,
    this.personalBookmarkIcon,
  });

  factory EventVenue.fromJson(EventJson json) => EventVenue(
        label: (json['label'] ?? json['name']) as String? ?? '',
        address: json['address'] as String? ?? '',
        instructions: json['instructions'] as String? ?? '',
        placeId: json['place_id']?.toString(),
        placeToken: json['place_token'] as String?,
        type: MapPlaceType.fromJson(json['type']),
        isVerified: json['is_verified'] == true,
        personalBookmarkIcon: switch (json['personal_bookmark_icon']) {
          final EventJson icon => MapItemIcon.fromJson(icon),
          _ => null,
        },
        latitude: _coordinate(json['latitude'], 90),
        longitude: _coordinate(json['longitude'], 180),
      );

  final String label;
  final String address;
  final String instructions;
  final double? latitude;
  final double? longitude;
  final String? placeId;
  final String? placeToken;
  final String? mapItemId;
  final MapPlaceType type;
  final bool isVerified;
  final MapItemIcon? personalBookmarkIcon;

  EventJson toPayload(String directions) => {
        if (mapItemId != null)
          'map_item_id': mapItemId
        else if (placeId != null)
          'place_id': placeId
        else if (placeToken != null)
          'place_token': placeToken
        else ...{'latitude': latitude, 'longitude': longitude},
        if (mapItemId == null && label.isNotEmpty) 'label': label,
        if (mapItemId == null && address.isNotEmpty) 'address': address,
        'instructions': directions,
      };
}

class EventConference {
  const EventConference(this.id, this.name, this.slug);

  factory EventConference.fromJson(EventJson json) => EventConference(
        json['id']?.toString() ?? '',
        json['name'] as String? ?? '',
        json['slug'] as String? ?? '',
      );

  final String id;
  final String name;
  final String slug;
}

class EventInvite {
  const EventInvite(
      {required this.id,
      required this.status,
      required this.name,
      this.profile,
      this.createdAt});

  factory EventInvite.fromJson(EventJson json) {
    final person = _json(_json(json['target_entity'])?['details']);
    final name = (person?['name'] as String?)?.trim() ??
        [person?['first_name'], person?['last_name']]
            .whereType<String>()
            .join(' ')
            .trim();
    return EventInvite(
      id: '${json['id']}',
      status: json['status'] as String? ?? 'pending',
      name: name.isNotEmpty
          ? name
          : (json['target_email'] ?? person?['username'] ?? 'Guest').toString(),
      profile: (person?['profile'] ?? person?['avatar_url']) as String?,
      createdAt: _date(json['created_at']),
    );
  }

  final String id;
  final String status;
  final String name;
  final String? profile;
  final DateTime? createdAt;
}

class EventContact {
  const EventContact(this.id, this.name, this.handle, this.profile);

  final String id;
  final String name;
  final String handle;
  final String? profile;
}

class EventNotification {
  const EventNotification({
    required this.id,
    required this.type,
    required this.description,
    this.actor,
    this.createdAt,
    this.requestId,
    this.requestStatus,
  });

  factory EventNotification.fromJson(EventJson json) => EventNotification(
        id: json['id'].toString(),
        type: json['type'] as String? ?? '',
        description: json['description'] as String? ?? '',
        actor: json['is_anonymous'] != true && json['actor'] is Map
            ? RealmPerson.fromMemberJson({'entity': json['actor']})
            : null,
        createdAt: _date(json['created_at']),
        requestId: json['request_id']?.toString(),
        requestStatus: json['request_status'] as String?,
      );

  final String id;
  final String type;
  final String description;
  final RealmPerson? actor;
  final DateTime? createdAt;
  final String? requestId;
  final String? requestStatus;

  bool get canReview =>
      type == 'event_join_request' &&
      requestId != null &&
      requestStatus == 'pending';
}

typedef EventNotificationsPage = ({
  List<EventNotification> items,
  bool more,
  int count,
  int? activityRevision,
});

class EventApi {
  EventApi({required Dio client, bool Function()? isCurrent})
      : _client = client,
        _isCurrent = isCurrent;

  static const _root = '/api/events/';
  static final _options = Options(receiveTimeout: const Duration(seconds: 20));
  final Dio _client;
  final bool Function()? _isCurrent;

  static Future<EventApi> open() async {
    final user = appStore.state.userAuth.user;
    bool isCurrent() {
      final current = appStore.state.userAuth.user;
      return current.id == user.id && current.entityId == user.entityId;
    }

    final token = await ApiClient.userService.readToken();
    if (token == null || !isCurrent()) {
      throw StateError('Active account changed.');
    }
    return EventApi(
        client: ApiClient.userService.forToken(token), isCurrent: isCurrent);
  }

  static Future<bool> available() async {
    try {
      return await checkAvailability();
    } catch (_) {
      return false;
    }
  }

  static Future<bool> checkAvailability() async {
    try {
      final client = await open();
      final now = DateTime.now();
      await client.calendar(now, now.add(const Duration(seconds: 1)));
      return true;
    } on DioException catch (error) {
      if (error.response?.statusCode == 404) return false;
      rethrow;
    }
  }

  Future<EventJson> _request(String path,
      {Map<String, Object?>? query,
      EventJson? data,
      String method = 'GET'}) async {
    if (_isCurrent?.call() == false) {
      throw StateError('Active account changed.');
    }
    final response = await _client.request<EventJson>(path,
        queryParameters: query,
        data: data,
        options: _options.copyWith(method: method));
    if (_isCurrent?.call() == false) {
      throw StateError('Active account changed.');
    }
    return response.data ?? const {};
  }

  String _event(String id, [String? occurrenceKey]) {
    final path = '$_root${Uri.encodeComponent(id)}/';
    return occurrenceKey == null
        ? path
        : '${path}occurrences/${Uri.encodeComponent(occurrenceKey)}/';
  }

  Future<List<CalendarEvent>> calendar(DateTime start, DateTime end,
          {CalendarScope scope = CalendarScope.all}) async =>
      _results(
          await _request(_root, query: {
            'start': start.toUtc().toIso8601String(),
            'end': end.toUtc().toIso8601String(),
            'scope': scope.name,
          }),
          CalendarEvent.fromJson);

  Future<CalendarEvent> detail(String id, {String? occurrenceKey}) async =>
      CalendarEvent.fromJson(await _request(_event(id, occurrenceKey)));

  Future<ProfileEventsPage> profileEvents(String entityId,
      {ProfileEventScope scope = ProfileEventScope.all,
      int page = 1,
      int pageSize = 20}) async {
    final data = await _request(
        '$_root' 'profiles/${Uri.encodeComponent(entityId)}/',
        query: {
          'scope': scope.name,
          'page': page,
          'page_size': pageSize,
        });
    return (
      owner: ProfileEventOwner.fromJson(_json(data['owner']) ?? const {}),
      items: _results(data, ProfileEvent.fromJson),
      more: data['next'] != null,
    );
  }

  Future<CalendarEvent> seriesForEdit(String id) async =>
      CalendarEvent.fromJson(await _request(_event(id), query: {'edit': '1'}));

  Future<CalendarEvent> save(EventJson payload,
          {String? id, String? occurrenceKey}) async =>
      CalendarEvent.fromJson(await _request(
          id == null ? _root : _event(id, occurrenceKey),
          method: id == null ? 'POST' : 'PATCH',
          data: payload));

  Future<void> cancel(String id, {String? occurrenceKey}) async {
    await _request(_event(id, occurrenceKey),
        method: occurrenceKey == null ? 'DELETE' : 'PATCH',
        data: occurrenceKey == null ? null : {'canceled': true});
  }

  Future<void> participate(String id, String action) async {
    await _request('${_event(id)}participation/',
        method: 'POST', data: {'action': action});
  }

  Future<EventPage<EventHost>> hosts(String search, int page) async {
    final data =
        await _request('${_root}hosts/', query: {'q': search, 'page': page});
    return _page(
      data,
      (row) => EventHost.fromJson(row,
          activeHostVerified: data['active_host_is_verified'] as bool?),
    );
  }

  Future<EventPage<EventVenue>> searchPlaces(String search, int page) async {
    if (search.trim().length < 2) {
      return (items: const <EventVenue>[], more: false);
    }
    final json =
        await _request('/api/maps/places', query: {'q': search, 'limit': 10});
    return (
      items: (json['places'] as List? ?? const [])
          .whereType<EventJson>()
          .map(EventVenue.fromJson)
          .where((item) => item.placeId != null || item.placeToken != null)
          .toList(),
      more: false,
    );
  }

  Future<EventPage<EventVenue>> savedVenues(String search, int page,
      {String? entityId}) async {
    final json = await _request('/api/maps/items/', query: {
      'q': search,
      'page': page,
      if (entityId != null) 'entity_id': entityId,
    });
    return _page(json, (row) {
      final item = EventVenue.fromJson(row);
      return EventVenue(
          label: item.label,
          address: item.address,
          latitude: item.latitude,
          longitude: item.longitude,
          mapItemId: row['id'] as String?);
    });
  }

  Future<EventPage<EventHost>> savedSources(int page) async => _page(
      await _request('/api/maps/items/sources/', query: {'page': page}),
      (row) => EventHost(
            entityId: row['entity_id'] as String?,
            name: row['name'] as String? ?? '',
            type: row['realm_type'] as String? ?? 'community',
          ));

  Future<String?> venueTimeZone(EventVenue venue, String deviceTimeZone) async {
    if (venue.latitude == null || venue.longitude == null) return null;
    final json = await _request('${_root}time-zone/', query: {
      'latitude': venue.latitude!,
      'longitude': venue.longitude!,
      if (deviceTimeZone.isNotEmpty) 'device_time_zone': deviceTimeZone,
    });
    return json['time_zone'] as String?;
  }

  Future<EventPage<EventConference>> conferences(
      String search, int page) async {
    final json = await _request('/api/realm/my-list',
        query: {'type': 'conference', 'search': search, 'page': page});
    return (
      items: _results(json, (row) => row)
          .where((row) =>
              row['my_role'] == 'owner' &&
              row['parent'] == null &&
              row['event'] == null &&
              row['event_id'] == null)
          .map(EventConference.fromJson)
          .toList(),
      more: json['next'] != null,
    );
  }

  Future<EventPage<EventInvite>> invitations(
          String id, String kind, String? status, int page) async =>
      _page(
          await _request('${_event(id)}invites/', query: {
            'kind': kind,
            if (status != null) 'status': status,
            'page': page,
          }),
          EventInvite.fromJson);

  Future<EventPage<RealmPerson>> members(
          String id, String search, int page) async =>
      _page(
          await _request('${_event(id)}members/',
              query: {'search': search, 'page': page}),
          RealmPerson.fromMemberJson);

  Future<void> removeMember(String id, String memberId) async {
    await _request('${_event(id)}members/${Uri.encodeComponent(memberId)}/',
        method: 'DELETE');
  }

  Future<EventNotificationsPage> notifications(String id, int page) async {
    final json =
        await _request('${_event(id)}notifications/', query: {'page': page});
    final result = _page(json, EventNotification.fromJson);
    return (
      items: result.items,
      more: result.more,
      count: (json['count'] as num?)?.toInt() ?? result.items.length,
      activityRevision: (json['activity_revision'] as num?)?.toInt(),
    );
  }

  Future<void> acknowledgeNotifications(
      String id, int activityRevision, List<String> notificationIds) async {
    await _request('${_event(id)}notifications/', method: 'POST', data: {
      'activity_revision': activityRevision,
      'notification_ids': notificationIds,
    });
  }

  Future<EventPage<EventContact>> inviteContacts(String search, int page,
      {String? communityEntityId}) async {
    if (search.trim().isEmpty) {
      return (items: const <EventContact>[], more: false);
    }
    final json = await _request(
        '/api/entity/search/${Uri.encodeComponent(search.trim())}/',
        query: {
          'types': 'user,realm',
          'realm_types': 'page',
          'page': page,
          if (communityEntityId != null)
            'community_entity_id': communityEntityId,
        });
    return _page(
        json,
        (row) => EventContact(
              row['entity_id']?.toString() ?? '',
              row['display_name'] as String? ?? '',
              row['handle'] as String? ?? '',
              row['profile'] as String?,
            ));
  }

  Future<void> invite(String id, {String? target, String? entityId}) async {
    await _request('${_event(id)}invites/', method: 'POST', data: {
      if (target != null) 'target': target,
      if (entityId != null) 'target_entity_id': entityId,
    });
  }

  Future<void> decide(String id, String inviteId, String action) async {
    await _request('${_event(id)}invites/${Uri.encodeComponent(inviteId)}/',
        method: 'PATCH', data: {'action': action});
  }

  static List<T> _results<T>(EventJson json, T Function(EventJson) read) =>
      (json['results'] as List? ?? const [])
          .whereType<EventJson>()
          .map(read)
          .toList();

  static EventPage<T> _page<T>(EventJson json, T Function(EventJson) read) =>
      (items: _results(json, read), more: json['next'] != null);
}

EventJson? _json(Object? value) => value is EventJson ? value : null;

DateTime? _date(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;

double? _coordinate(Object? value, double limit) {
  final number = value is num ? value.toDouble() : double.tryParse('$value');
  return number != null && number.isFinite && number.abs() <= limit
      ? number
      : null;
}

String eventError(Object error, String fallback) {
  if (error is DioException) {
    final response = error.response;
    if (response?.statusCode == 404) return 'This event is unavailable.';
    if (response?.statusCode == 400 ||
        response?.statusCode == 403 ||
        response?.statusCode == 409) {
      String? firstMessage(Object? value) {
        if (value is String && value.isNotEmpty) return value;
        if (value is List && value.isNotEmpty) return firstMessage(value.first);
        if (value is Map && value.isNotEmpty) {
          return firstMessage(
              value['detail'] ?? value['message'] ?? value.values.first);
        }
        return null;
      }

      return firstMessage(response?.data) ?? fallback;
    }
  }
  return fallback;
}
