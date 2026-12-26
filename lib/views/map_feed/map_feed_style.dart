import 'dart:convert';

import 'package:chatterloop_app/core/requests/map_directions_api.dart';
import 'package:chatterloop_app/models/map_theme.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:maplibre_gl/maplibre_gl.dart' show LatLng;

import 'map_palm_tree_icon.dart';
import 'map_place_icon.dart';

// MapTiler's public client key also serves the web Map Feed. Builds can
// supply a platform-specific public key using --dart-define.
const _mapTilerClientKey = String.fromEnvironment(
  'MAPTILER_API_KEY',
  defaultValue: 'AqtwgEiGiqzjVxuM07x4',
);
const mapFeedBuildingsLayer = 'chatterloop-3d-buildings';
const mapFeedTransparentBuildingsLayer = 'chatterloop-3d-buildings-transparent';
const mapFeedLocationSource = 'chatterloop-current-location';
const mapFeedRouteSource = 'chatterloop-directions';
const mapFeedRouteSelectedLayer = 'chatterloop-route-selected';
const mapFeedRouteAlternativesLayer = 'chatterloop-route-alternatives';
const mapFeedDottedRouteSelectedLayer = 'chatterloop-route-walking';
const mapFeedDottedRouteAlternativesLayer =
    'chatterloop-route-alternatives-walking';

Map<String, dynamic> mapFeedRouteData(List<MapRoute> routes, int selected,
    {bool guiding = false,
    MapTransport transport = MapTransport.car,
    ({List<LatLng> completed, List<LatLng> remaining})? progress}) {
  final dotted =
      transport == MapTransport.walk || transport == MapTransport.hike;
  return {
    'type': 'FeatureCollection',
    'features': [
      for (final (index, route) in routes.indexed)
        if (!guiding || index == selected)
          {
            'type': 'Feature',
            'geometry': {
              'type': 'LineString',
              'coordinates': [
                for (final point
                    in (index == selected ? progress?.remaining : null) ??
                        route.points)
                  [point.longitude, point.latitude],
              ],
            },
            'properties': {
              'route': index,
              'selected': index == selected,
              'dotted': dotted
            },
          },
      if (progress != null)
        {
          'type': 'Feature',
          'geometry': {
            'type': 'LineString',
            'coordinates': [
              for (final point in progress.completed)
                [point.longitude, point.latitude]
            ],
          },
          'properties': {'completed': true, 'dotted': dotted},
        },
    ],
  };
}

Map<String, dynamic> mapFeedLocationData({
  double? latitude,
  double? longitude,
  bool following = false,
}) =>
    {
      'type': 'FeatureCollection',
      'features': [
        if (latitude != null && longitude != null)
          {
            'type': 'Feature',
            'geometry': {
              'type': 'Point',
              'coordinates': [longitude, latitude]
            },
            'properties': {'color': following ? '#20bd7c' : '#e69500'},
          },
      ],
    };

Future<String> _loadDefaultStyle(bool dark) async {
  final styleName = dark ? 'basic-v2-dark' : 'basic-v2';
  final response = await http
      .get(Uri.https('api.maptiler.com', '/maps/$styleName/style.json',
          {'key': _mapTilerClientKey}))
      .timeout(const Duration(seconds: 12));
  if (response.statusCode != 200) {
    throw http.ClientException(
        'Map style request failed (${response.statusCode}).');
  }

  return response.body;
}

Future<String> loadMapFeedStyle(
  Brightness brightness, {
  DownloadedMapTheme? theme,
}) async {
  final dark = brightness == Brightness.dark;
  final body = theme == null
      ? await _loadDefaultStyle(dark)
      : jsonEncode(theme.styleFor(brightness)).replaceAll(
          '{MAPTILER_API_KEY}', Uri.encodeQueryComponent(_mapTilerClientKey));
  final decoded = jsonDecode(body);
  validateMapStyle(decoded);
  final style = decoded as Map<String, dynamic>;
  final sources = style['sources'] as Map<String, dynamic>;
  final layers = style['layers'] as List<dynamic>;
  final existingBuildings =
      layers.indexWhere((layer) => layer['id'] == mapFeedBuildingsLayer);
  if (existingBuildings == -1) {
    _addBuildingLayer(sources, layers, dark);
  } else {
    final layer = layers[existingBuildings] as Map<String, dynamic>;
    final layout = layer['layout'];
    layer['layout'] = <String, dynamic>{
      if (layout is Map<String, dynamic>) ...layout,
      'visibility': 'none',
    };
  }
  sources[mapFeedLocationSource] = {
    'type': 'geojson',
    'data': mapFeedLocationData(),
    'attribution': '$mapPalmTreeAttribution · $mapPlaceIconAttribution',
  };
  layers.removeWhere((layer) =>
      layer['id'] == mapFeedLocationSource ||
      layer['id'] == mapFeedTransparentBuildingsLayer);
  final buildingsIndex =
      layers.indexWhere((layer) => layer['id'] == mapFeedBuildingsLayer);
  final buildings = layers.removeAt(buildingsIndex) as Map<String, dynamic>;
  sources[mapFeedRouteSource] = {
    'type': 'geojson',
    'data': mapFeedRouteData(const [], 0)
  };
  final routeLayers = [
    for (final dotted in [false, true])
      _routeLine(
          dotted
              ? 'chatterloop-route-completed-walking'
              : 'chatterloop-route-completed',
          true,
          dark ? '#6586b6' : '#92b3e1',
          5,
          property: 'completed',
          dotted: dotted),
    for (final dotted in [false, true])
      _routeLine(
          dotted
              ? mapFeedDottedRouteAlternativesLayer
              : mapFeedRouteAlternativesLayer,
          false,
          dark ? '#7594ba' : '#91b6eb',
          5,
          dotted: dotted),
    _routeLine(
        'chatterloop-route-outline', true, dark ? '#151a23' : '#ffffff', 8),
    _routeLine(
        mapFeedRouteSelectedLayer, true, dark ? '#6aa6fa' : '#1769d1', 5.5),
    _routeLine(mapFeedDottedRouteSelectedLayer, true,
        dark ? '#6aa6fa' : '#1769d1', 5.5,
        dotted: true),
  ];
  layers.insertAll(buildingsIndex, routeLayers);

  // Keep the location dot over street names and beneath either 3D layer.
  final lastStreetLabel = layers.lastIndexWhere(_isStreetLabel);
  final afterRoutes = buildingsIndex + routeLayers.length;
  final markerIndex =
      lastStreetLabel >= afterRoutes ? lastStreetLabel + 1 : afterRoutes;
  final earlierExtrusions = layers
      .take(markerIndex)
      .where((layer) => layer['type'] == 'fill-extrusion')
      .toList();
  layers.removeWhere(earlierExtrusions.contains);
  final buildingPaint = buildings['paint'];
  layers.insertAll(markerIndex - earlierExtrusions.length, [
    {
      'id': mapFeedLocationSource,
      'source': mapFeedLocationSource,
      'type': 'circle',
      'paint': {
        'circle-radius': 8,
        'circle-color': ['get', 'color'],
        'circle-stroke-width': 2,
        'circle-stroke-color': dark ? '#0b0e14' : '#ffffff',
        'circle-opacity': 0.9,
      },
    },
    ...earlierExtrusions,
    buildings,
    {
      ...buildings,
      'id': mapFeedTransparentBuildingsLayer,
      'paint': {
        if (buildingPaint is Map<String, dynamic>) ...buildingPaint,
        'fill-extrusion-opacity': .75,
      },
    },
  ]);
  return jsonEncode(style);
}

final _streetLayerName = RegExp(
  r'(^|[\W_])(road|street|highway|motorway|transportation)s?([\W_]|$)',
  caseSensitive: false,
);

bool _isStreetLabel(dynamic layer) {
  if (layer['type'] != 'symbol' || layer['layout']?['text-field'] == null) {
    return false;
  }
  return _streetLayerName.hasMatch(layer['source-layer'] as String? ?? '') ||
      _streetLayerName.hasMatch(layer['id'] as String);
}

Map<String, dynamic> _routeLine(
        String id, bool selected, String color, double width,
        {String property = 'selected', bool dotted = false}) =>
    {
      'id': id,
      'type': 'line',
      'source': mapFeedRouteSource,
      'filter': [
        'all',
        [
          '==',
          ['geometry-type'],
          'LineString'
        ],
        [
          '==',
          ['get', property],
          selected
        ],
        [
          '==',
          ['get', 'dotted'],
          dotted
        ],
      ],
      'layout': {'line-cap': 'round', 'line-join': 'round'},
      'paint': {
        'line-color': color,
        'line-width': width,
        if (dotted) 'line-dasharray': [0.1, 2],
      },
    };

void _addBuildingLayer(
    Map<String, dynamic> sources, List<dynamic> layers, bool dark) {
  const buildingSource = 'chatterloop-building-tiles';
  sources[buildingSource] = {
    'type': 'vector',
    'url': Uri.https('api.maptiler.com', '/tiles/v3/tiles.json',
        {'key': _mapTilerClientKey}).toString(),
  };
  final buildingIndex = layers.lastIndexWhere(
      (layer) => layer is Map && layer['source-layer'] == 'building');
  layers.insert(buildingIndex < 0 ? layers.length : buildingIndex + 1, {
    'id': mapFeedBuildingsLayer,
    'type': 'fill-extrusion',
    'source': buildingSource,
    'source-layer': 'building',
    'minzoom': 15,
    'layout': {'visibility': 'none'},
    'paint': <String, dynamic>{
      'fill-extrusion-color': [
        'interpolate',
        ['linear'],
        ['get', 'render_height'],
        if (dark) ...[
          0,
          'gray',
          200,
          '#4d4d4d',
          400,
          'lightblue'
        ] else ...[
          0,
          '#f8f4f0',
          100,
          '#e0d7c8',
          300,
          '#b8a896'
        ],
      ],
      'fill-extrusion-height': [
        'interpolate',
        ['linear'],
        ['zoom'],
        15,
        0,
        16,
        ['get', 'render_height'],
      ],
      'fill-extrusion-base': ['get', 'render_min_height'],
    },
  });
}
