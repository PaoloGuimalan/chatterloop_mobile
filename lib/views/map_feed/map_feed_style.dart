import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

// MapTiler's public client key also serves the web Map Feed. Builds can
// supply a platform-specific public key using --dart-define.
const _mapTilerClientKey = String.fromEnvironment(
  'MAPTILER_API_KEY',
  defaultValue: 'AqtwgEiGiqzjVxuM07x4',
);
const mapFeedBuildingsLayer = 'chatterloop-3d-buildings';
const mapFeedLocationSource = 'chatterloop-current-location';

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

Future<String> loadMapFeedStyle(Brightness brightness) async {
  final dark = brightness == Brightness.dark;
  final styleName = dark ? 'basic-v2-dark' : 'basic-v2';
  final response = await http
      .get(Uri.https('api.maptiler.com', '/maps/$styleName/style.json',
          {'key': _mapTilerClientKey}))
      .timeout(const Duration(seconds: 12));
  if (response.statusCode != 200) {
    throw http.ClientException(
        'Map style request failed (${response.statusCode}).');
  }

  final style = jsonDecode(response.body);
  if (style is! Map<String, dynamic> ||
      style['sources'] is! Map<String, dynamic> ||
      style['layers'] is! List<dynamic>) {
    throw const FormatException('Invalid MapTiler style.');
  }
  final sources = style['sources'] as Map<String, dynamic>;
  final layers = style['layers'] as List<dynamic>;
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
    'paint': {
      'fill-extrusion-opacity': 0,
      'fill-extrusion-opacity-transition': {'duration': 360, 'delay': 0},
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
  sources[mapFeedLocationSource] = {
    'type': 'geojson',
    'data': mapFeedLocationData()
  };
  layers.add({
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
  });
  return jsonEncode(style);
}
