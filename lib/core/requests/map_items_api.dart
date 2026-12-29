import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import 'api_client.dart';
import 'event_api.dart';
import 'map_directions_api.dart';
import 'map_item_icon.dart';

export 'map_item_icon.dart';

typedef Json = Map<String, dynamic>;

class MapEventPin {
  const MapEventPin(
      {required this.id,
      required this.point,
      required this.host,
      required this.events,
      this.placeId,
      this.main = false,
      this.live = false,
      this.opacity = 1});

  factory MapEventPin.fromJson(Json json) => MapEventPin(
        id: json['id'].toString(),
        placeId: json['place_id']?.toString(),
        point: LatLng((json['latitude'] as num).toDouble(),
            (json['longitude'] as num).toDouble()),
        host:
            EventHost.fromJson(Map<String, dynamic>.from(json['host'] as Map)),
        events: (json['events'] as List? ?? const [])
            .whereType<Map>()
            .map((event) =>
                CalendarEvent.fromJson(Map<String, dynamic>.from(event)))
            .toList(growable: false),
        main: json['effective_priority'] == 'main',
        live: json['marker_badge'] == 'play',
        opacity: (json['opacity'] as num? ?? 1).clamp(0, 1).toDouble(),
      );

  final String id;
  final LatLng point;
  final String? placeId;
  final EventHost host;
  final List<CalendarEvent> events;
  final bool main;
  final bool live;
  final double opacity;
}

class MapItemSource {
  const MapItemSource(this.id, this.name, this.handle, this.avatar,
      this.isRealm, this.canCreate, this.canSavePrivate,
      {this.realmType, this.isVerified = false, this.isBot = false});

  factory MapItemSource.fromJson(Json json) => MapItemSource(
        json['entity_id'] as String,
        json['name'] as String,
        json['handle'] as String? ?? '',
        json['avatar_url'] as String?,
        json['type'] == 'realm',
        json['can_create'] == true,
        json['can_save_private'] == true,
        realmType: json['realm_type'] as String?,
        isVerified: json['is_verified'] == true,
        isBot: json['type'] == 'bot',
      );

  final String id;
  final String name;
  final String handle;
  final String? avatar;
  final bool isRealm;
  final bool canCreate;
  final bool canSavePrivate;
  final String? realmType;
  final bool isVerified;
  final bool isBot;

  String get type => isRealm
      ? 'realm'
      : isBot
          ? 'bot'
          : 'user';
}

enum MapItemAudience {
  private,
  connections,
  members;

  String label(bool realm) => switch (this) {
        private => realm ? 'Private' : 'Only me',
        connections => 'Connections',
        members => 'Members',
      };
}

enum MapItemPriority {
  main('Main'),
  high('High'),
  scheduled('Scheduled'),
  low('Low');

  const MapItemPriority(this.label);
  final String label;
}

class MapItem {
  const MapItem(this.id, this.place, this.description, this.icon, this.audience,
      this.source, this.canEdit,
      {this.priority = MapItemPriority.low,
      this.sharedPlace,
      this.useCustomPlaceIcon = false});

  factory MapItem.fromJson(Json json) => MapItem(
        json['id'] as String,
        MapPlace.fromJson(json),
        json['description'] as String,
        MapItemIcon.fromJson(json['icon'] as Json),
        MapItemAudience.values.byName(json['audience'] as String),
        MapItemSource.fromJson(json['source'] as Json),
        json['can_edit'] == true,
        useCustomPlaceIcon: json['use_custom_place_icon'] == true,
        sharedPlace: json['place'] is Json
            ? MapPlace.fromJson(json['place'] as Json)
            : null,
        priority: MapItemPriority.values
                .where((value) => value.name == json['priority'])
                .firstOrNull ??
            MapItemPriority.low,
      );

  final String id;
  final MapPlace place;
  final String description;
  final MapItemIcon icon;
  final MapItemAudience audience;
  final MapItemSource source;
  final bool canEdit;
  final MapItemPriority priority;
  final MapPlace? sharedPlace;
  final bool useCustomPlaceIcon;

  bool get alwaysShowsAtEdge =>
      canEdit && source.type == 'user' && priority == MapItemPriority.main;

  MapPlace get destination => MapPlace(place.name, place.address, place.point,
      itemId: id,
      itemIcon: icon,
      placeId: place.placeId,
      type: sharedPlace?.type ?? place.type,
      isVerified: place.isVerified);
}

typedef MapItemPage = ({List<MapItem> items, bool more});
typedef MapItemSources = ({MapItemSource personal, List<MapItemSource> realms});
typedef MapPlaceConnectionsPage = ({
  List<MapItemSource> people,
  int count,
  bool more
});
typedef MapItemsViewport = ({
  List<MapItem> items,
  List<MapPlace> places,
  List<MapEventPin> events,
  MapItemSource? source
});

class MapItemsApi {
  MapItemsApi({Dio? client}) : _client = client ?? ApiClient.userService.dio;

  final Dio _client;
  static const _root = '/api/maps';
  static final _options = Options(receiveTimeout: const Duration(seconds: 15));

  Future<Json> _get(String path, CancelToken cancel,
      [Map<String, Object>? query]) async {
    final response = await _client.get<Json>('$_root/$path',
        queryParameters: query, options: _options, cancelToken: cancel);
    return response.data!;
  }

  Future<List<MapItemIcon>> icons(CancelToken cancel) async =>
      (await _get('pin-icons/', cancel))['icons']
          .cast<Json>()
          .map<MapItemIcon>(MapItemIcon.fromJson)
          .toList(growable: false);

  Future<MapPlace> placeDetails(String id, CancelToken cancel,
          {String? handle}) async =>
      MapPlace.fromJson(await _get('places/${Uri.encodeComponent(id)}/', cancel,
          {if (handle != null) 'handle': handle}));

  Future<MapPlaceConnectionsPage> placeBookmarks(
      String id, int page, CancelToken cancel,
      {bool realms = false, String? handle}) async {
    final json =
        await _get('places/${Uri.encodeComponent(id)}/bookmarks/', cancel, {
      'page': page,
      if (realms) 'source': 'realms',
      if (handle != null) 'handle': handle,
    });
    return (
      people: (json['results'] as List)
          .cast<Json>()
          .map(MapItemSource.fromJson)
          .toList(growable: false),
      count: json['count'] as int,
      more: json['next'] != null,
    );
  }

  Future<MapItemSources> sources(CancelToken cancel) async {
    final realms = <MapItemSource>[];
    for (var page = 1;; page++) {
      final json =
          await _get('items/sources/', cancel, {'page': page, 'page_size': 50});
      realms.addAll(
          (json['results'] as List).cast<Json>().map(MapItemSource.fromJson));
      if (json['next'] == null) {
        return (
          personal: MapItemSource.fromJson(json['personal'] as Json),
          realms: realms
        );
      }
    }
  }

  Future<MapItemPage> list(
      Map<String, Object> filter, int page, CancelToken cancel) async {
    final json = await _get('items/', cancel, {...filter, 'page': page});
    return (items: _readItems(json['results']), more: json['next'] != null);
  }

  Future<MapItemsViewport> viewport(
      LatLngBounds bounds, double zoom, String? handle, CancelToken cancel,
      {List<LatLng>? footprint, bool includeEvents = false}) async {
    final west = bounds.southwest.longitude;
    final east = bounds.northeast.longitude;
    final fullWorld = east - west >= 360 || east == west;
    final json = await _get('items/viewport/', cancel, {
      'west': fullWorld ? -180 : west,
      'east': fullWorld ? 180 : east,
      'south': bounds.southwest.latitude,
      'north': bounds.northeast.latitude,
      'zoom': zoom,
      if (includeEvents) 'include_events': true,
      if (handle != null) 'handle': handle,
      if (footprint != null)
        'footprint': jsonEncode([
          for (final vertex in footprint) [vertex.longitude, vertex.latitude],
        ]),
    });
    final source = json['source'] as Json?;
    return (
      items: _readItems(json['items']),
      places: [
        for (final place in (json['places'] as List? ?? const []).cast<Json>())
          MapPlace.fromJson(place),
      ],
      events: [
        for (final entry
            in (json['event_pins'] as List? ?? const []).whereType<Map>())
          MapEventPin.fromJson(Map<String, dynamic>.from(entry)),
      ],
      source: source == null ? null : MapItemSource.fromJson(source),
    );
  }

  Future<MapItem> save({
    required MapPlace place,
    required String requestId,
    required String name,
    required String description,
    required String icon,
    bool? useCustomPlaceIcon,
    required MapItemAudience audience,
    MapItemPriority priority = MapItemPriority.low,
    String? owner,
    MapItem? existing,
  }) async {
    final fields = {
      'name': name,
      'description': description,
      'address': place.isDroppedPin
          ? ''
          : String.fromCharCodes(place.address.runes.take(500)),
      'icon_key': icon,
      if (useCustomPlaceIcon != null)
        'use_custom_place_icon': useCustomPlaceIcon,
      'audience': audience.name,
      'priority': priority.name,
    };
    final response = existing == null
        ? await _client.post<Json>('$_root/items/', options: _options, data: {
            ...fields,
            'id': requestId,
            if (owner != null) 'entity_id': owner,
            if (place.placeId != null) 'place_id': place.placeId,
            if (place.placeToken != null && place.placeId == null)
              'place_token': place.placeToken,
            if (place.placeId == null && place.placeToken == null) ...{
              'latitude': place.point.latitude,
              'longitude': place.point.longitude,
            },
          })
        : await _client.patch<Json>('$_root/items/${existing.id}/',
            options: _options, data: fields);
    return MapItem.fromJson(response.data!);
  }

  Future<void> delete(MapItem item) =>
      _client.delete<void>('$_root/items/${item.id}/', options: _options);

  static List<MapItem> _readItems(Object? data) =>
      (data as List).cast<Json>().map(MapItem.fromJson).toList(growable: false);

  static String error(Object error, String fallback) {
    final body = error is DioException ? error.response?.data : null;
    if (body is Map) {
      for (final value in body.values) {
        if (value is String) return value;
        if (value is List && value.isNotEmpty && value.first is String) {
          return value.first as String;
        }
      }
    }
    return fallback;
  }
}
