import 'package:chatterloop_app/core/requests/api_client.dart';
import 'package:dio/dio.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import 'map_item_icon.dart';

enum MapTransport {
  car('drive', 'Car'),
  motorcycle('motorcycle', 'Motorcycle'),
  scooter('scooter', 'Scooter'),
  walk('walk', 'Walk'),
  hike('hike', 'Hike'),
  transit('transit', 'Transit');

  const MapTransport(this.value, this.label);

  final String value;
  final String label;
}

enum MapAvoid {
  tolls('Avoid tolls'),
  ferries('Avoid ferries'),
  highways('Avoid highways');

  const MapAvoid(this.label);

  final String label;

  bool appliesTo(MapTransport mode) =>
      this == ferries || mode == MapTransport.car;
}

enum MapPlaceType {
  amenity,
  building,
  street,
  suburb,
  district,
  postcode,
  city,
  county,
  state,
  country,
  unknown;

  static MapPlaceType fromJson(Object? value) =>
      values.where((type) => type.name == value).firstOrNull ?? unknown;
}

typedef MapPlaceBookmarker = ({
  String id,
  String name,
  String? avatar,
  String? realmType
});

class MapPlaceBookmarks {
  const MapPlaceBookmarks(this.count, this.people);

  factory MapPlaceBookmarks.fromJson(Map<String, dynamic> json) =>
      MapPlaceBookmarks(
        json['count'] as int,
        [
          for (final person in (json['people'] as List).cast<Map>())
            (
              id: person['entity_id'] as String,
              name: person['name'] as String,
              avatar: person['avatar_url'] as String?,
              realmType: person['realm_type'] as String?,
            ),
        ],
      );

  final int count;
  final List<MapPlaceBookmarker> people;
}

class MapPlace {
  const MapPlace(this.name, this.address, this.point,
      {this.isDroppedPin = false,
      this.itemId,
      this.itemIcon,
      this.placeId,
      this.placeToken,
      this.type = MapPlaceType.unknown,
      this.connectionBookmarks,
      this.realmBookmarks,
      this.isSavedByViewer = false,
      this.personalBookmarkIcon,
      this.realmBookmarkIcon,
      this.isVerified = false});

  factory MapPlace.droppedPin(LatLng point) => MapPlace(
        'Dropped pin',
        '${point.latitude.toStringAsFixed(5)}, ${point.longitude.toStringAsFixed(5)}',
        point,
        isDroppedPin: true,
      );

  factory MapPlace.fromJson(Map<String, dynamic> json) => MapPlace(
        json['name'] as String,
        json['address'] as String,
        LatLng(_coordinate(json['latitude'], 90),
            _coordinate(json['longitude'], 180)),
        isDroppedPin: json['is_dropped_pin'] == true,
        itemId: json['item_id'] as String?,
        placeId: json['place_id'] as String?,
        placeToken: json['place_token'] as String?,
        type: MapPlaceType.fromJson(json['type']),
        connectionBookmarks:
            json['connection_bookmarks'] is Map<String, dynamic>
                ? MapPlaceBookmarks.fromJson(
                    json['connection_bookmarks'] as Map<String, dynamic>)
                : null,
        realmBookmarks: json['realm_bookmarks'] is Map<String, dynamic>
            ? MapPlaceBookmarks.fromJson(
                json['realm_bookmarks'] as Map<String, dynamic>)
            : null,
        isSavedByViewer: json['is_saved_by_viewer'] == true,
        personalBookmarkIcon:
            json['personal_bookmark_icon'] is Map<String, dynamic>
                ? MapItemIcon.fromJson(
                    json['personal_bookmark_icon'] as Map<String, dynamic>)
                : null,
        realmBookmarkIcon: json['realm_bookmark_icon'] is Map<String, dynamic>
            ? MapItemIcon.fromJson(
                json['realm_bookmark_icon'] as Map<String, dynamic>)
            : null,
        isVerified: json['is_verified'] == true ||
            (json['place'] is Map &&
                (json['place'] as Map)['is_verified'] == true),
        itemIcon: json['item_icon'] is Map<String, dynamic>
            ? MapItemIcon.fromJson(json['item_icon'] as Map<String, dynamic>)
            : null,
      );

  final String name;
  final String address;
  final LatLng point;
  final bool isDroppedPin;
  final String? itemId;
  final MapItemIcon? itemIcon;
  final String? placeId;
  final String? placeToken;
  final MapPlaceType type;
  final bool isVerified;
  final MapPlaceBookmarks? connectionBookmarks;
  final MapPlaceBookmarks? realmBookmarks;
  final bool isSavedByViewer;
  final MapItemIcon? personalBookmarkIcon;
  final MapItemIcon? realmBookmarkIcon;
  MapItemIcon? get bookmarkIcon => personalBookmarkIcon ?? realmBookmarkIcon;

  MapPlace withOwnBookmark(MapItemIcon? icon) => MapPlace(
        name,
        address,
        point,
        isDroppedPin: isDroppedPin,
        itemId: itemId,
        itemIcon: itemIcon,
        placeId: placeId,
        placeToken: placeToken,
        type: type,
        isVerified: isVerified,
        connectionBookmarks: connectionBookmarks,
        realmBookmarks: realmBookmarks,
        isSavedByViewer: true,
        personalBookmarkIcon: icon,
        realmBookmarkIcon: realmBookmarkIcon,
      );

  Map<String, Object> toJson() => {
        'name': name,
        'address': address,
        'latitude': point.latitude,
        'longitude': point.longitude,
        'type': type.name,
        if (isDroppedPin) 'is_dropped_pin': true,
        if (itemId != null) 'item_id': itemId!,
        if (itemIcon != null) 'item_icon': itemIcon!.toJson(),
        if (placeId != null) 'place_id': placeId!,
        if (placeToken != null && placeId == null) 'place_token': placeToken!,
        if (isVerified) 'is_verified': true,
      };
}

class MapRouteStep {
  const MapRouteStep(this.instruction, this.maneuver, this.start, this.end);

  factory MapRouteStep.fromJson(Map<String, dynamic> json) => MapRouteStep(
        json['instruction'] as String,
        json['maneuver'] as String,
        json['start_index'] as int,
        json['end_index'] as int,
      );

  final String instruction;
  final String maneuver;
  final int start;
  final int end;

  Map<String, Object> toJson() => {
        'instruction': instruction,
        'maneuver': maneuver,
        'start_index': start,
        'end_index': end,
      };
}

class MapRoute {
  const MapRoute({
    required this.points,
    required this.steps,
    required this.meters,
    required this.seconds,
    required this.label,
    required this.reason,
    required this.hasTolls,
    required this.usesFerry,
  });

  factory MapRoute.fromJson(Map<String, dynamic> json) {
    final geometry = json['geometry'] as Map<String, dynamic>;
    if (geometry['type'] != 'LineString') {
      throw const FormatException('Invalid route geometry.');
    }
    final points = (geometry['coordinates'] as List<dynamic>).map((value) {
      final point = value as List<dynamic>;
      return LatLng(_coordinate(point[1], 90), _coordinate(point[0], 180));
    }).toList(growable: false);
    final steps = (json['steps'] as List<dynamic>)
        .map((step) => MapRouteStep.fromJson(step as Map<String, dynamic>))
        .toList(growable: false);
    if (points.length < 2 ||
        steps.any((step) =>
            step.start < 0 ||
            step.start > step.end ||
            step.end >= points.length)) {
      throw const FormatException('Invalid route instructions.');
    }
    return MapRoute(
      points: points,
      steps: steps,
      meters: _amount(json['distance_meters']),
      seconds: _amount(json['duration_seconds']),
      label: json['label'] as String,
      reason: json['reason'] as String,
      hasTolls: json['has_tolls'] == true,
      usesFerry: json['uses_ferry'] == true,
    );
  }

  final List<LatLng> points;
  final List<MapRouteStep> steps;
  final double meters;
  final double seconds;
  final String label;
  final String reason;
  final bool hasTolls;
  final bool usesFerry;

  Map<String, Object> toJson() => {
        'geometry': {
          'type': 'LineString',
          'coordinates': [
            for (final point in points) [point.longitude, point.latitude]
          ],
        },
        'steps': [for (final step in steps) step.toJson()],
        'distance_meters': meters,
        'duration_seconds': seconds,
        'label': label,
        'reason': reason,
        'has_tolls': hasTolls,
        'uses_ferry': usesFerry,
      };
}

double _coordinate(Object? value, int limit) {
  final coordinate = (value as num).toDouble();
  if (!coordinate.isFinite || coordinate.abs() > limit) {
    throw const FormatException('Invalid map coordinates.');
  }
  return coordinate;
}

double _amount(Object? value) {
  final amount = (value as num).toDouble();
  if (!amount.isFinite || amount < 0) {
    throw const FormatException('Invalid route estimate.');
  }
  return amount;
}

class MapDirectionsApi {
  MapDirectionsApi({Dio? client})
      : _client = client ?? ApiClient.userService.dio;

  final Dio _client;

  static final _options = Options(
    sendTimeout: const Duration(seconds: 8),
    receiveTimeout: const Duration(seconds: 32),
  );

  Future<List<MapPlace>> search(String query, CancelToken cancel) async {
    final response = await _client.get<Map<String, dynamic>>(
      '/api/maps/places',
      queryParameters: {'q': query},
      options: _options,
      cancelToken: cancel,
    );
    return (response.data?['places'] as List<dynamic>)
        .map((place) => MapPlace.fromJson(place as Map<String, dynamic>))
        .toList(growable: false);
  }

  Future<MapPlace> saveRouteDestination(
      String placeToken, CancelToken cancel) async {
    final response = await _client.post<Map<String, dynamic>>(
      '/api/maps/places/destination/',
      data: {'place_token': placeToken},
      options: Options(receiveTimeout: const Duration(seconds: 12)),
      cancelToken: cancel,
    );
    return MapPlace.fromJson(response.data!);
  }

  Future<List<MapRoute>> directions({
    required LatLng origin,
    required LatLng destination,
    required MapTransport mode,
    required Set<MapAvoid> avoid,
    required bool reroute,
    required CancelToken cancel,
  }) async {
    final response = await _client.post<Map<String, dynamic>>(
      '/api/maps/directions',
      options: _options,
      cancelToken: cancel,
      data: {
        'origin': _point(origin),
        'destination': _point(destination),
        'mode': mode.value,
        'purpose': reroute ? 'reroute' : 'preview',
        'avoid': avoid.map((option) => option.name).toList(growable: false),
      },
    );
    final data = response.data!;
    return [
      MapRoute.fromJson(data),
      for (final alternative in data['alternatives'] as List<dynamic>)
        MapRoute.fromJson(alternative as Map<String, dynamic>),
    ];
  }

  static Map<String, double> _point(LatLng point) => {
        'latitude': point.latitude,
        'longitude': point.longitude,
      };
}
