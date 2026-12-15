import 'dart:convert';

import 'package:chatterloop_app/models/map_theme.dart';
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
    'data': mapFeedLocationData()
  };
  layers.removeWhere((layer) => layer['id'] == mapFeedLocationSource);
  final buildingsIndex =
      layers.indexWhere((layer) => layer['id'] == mapFeedBuildingsLayer);
  // Draw buildings over the ground-level location marker when they overlap.
  layers.insert(buildingsIndex, {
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
