import 'package:flutter/material.dart';

const _day = (
  land: '#a8b0ae',
  suburb: '#adb7b6',
  water: '#368fa1',
  river: '#438fa2',
  green: '#6b9e82',
  sand: '#d5cb9f',
  building: '#7c91a2',
  wall: '#7f94a4',
  roof: '#b6c3ca',
  road: '#e3e9e7',
  artery: '#fff0cb',
  casing: '#7a9198',
  path: '#c2cdca',
  text: '#243c48',
  halo: '#e2e7e5',
  rail: '#647b86',
  light: ('#f8f4e9', .46),
  raster: (.54, -.78, .33, .87, -.24),
);

const _night = (
  land: '#283142',
  suburb: '#303c4c',
  water: '#123b51',
  river: '#164958',
  green: '#315653',
  sand: '#6c696b',
  building: '#465a72',
  wall: '#445b74',
  roof: '#768aab',
  road: '#8495ac',
  artery: '#e0c7a7',
  casing: '#263244',
  path: '#63788c',
  text: '#eef0f8',
  halo: '#243342',
  rail: '#4a6c84',
  light: ('#dee6fa', .36),
  raster: (.48, -.61, .05, .43, -.12),
);

void applyViceCityStyle(
  Map<String, dynamic> style, {
  required Brightness brightness,
  required String satelliteUrl,
  required String buildingsLayer,
}) {
  const satelliteSource = 'chatterloop-vice-city-satellite';
  final dark = brightness == Brightness.dark;
  final palette = dark ? _night : _day;
  final (lightColor, lightIntensity) = palette.light;
  final (opacity, saturation, minimum, maximum, contrast) = palette.raster;

  style['name'] = dark ? 'Vice City Night' : 'Vice City Day';
  style['sources'][satelliteSource] = {
    'type': 'raster',
    'url': satelliteUrl,
    'tileSize': 512,
    'attribution': '© MapTiler',
  };
  style['light'] = {
    'anchor': 'viewport',
    'color': lightColor,
    'intensity': lightIntensity,
    'position': [1.3, 205, 46],
  };

  final layers = <dynamic>[];
  for (final layer in style['layers'] as List<dynamic>) {
    if (layer is! Map<String, dynamic>) {
      throw const FormatException('Invalid map style layer.');
    }
    final paint =
        (layer['paint'] ??= <String, dynamic>{}) as Map<String, dynamic>;
    switch (layer['id']) {
      case 'Background':
        paint['background-color'] = palette.land;
        layers.add(layer);
        layers.add({
          'id': 'Satellite detail',
          'type': 'raster',
          'source': satelliteSource,
          'paint': {
            'raster-opacity': opacity,
            'raster-saturation': saturation,
            'raster-brightness-min': minimum,
            'raster-brightness-max': maximum,
            'raster-contrast': contrast,
          },
        });
        continue;
      case 'Residential':
        paint.addAll({'fill-color': palette.suburb, 'fill-opacity': .28});
      case 'Glacier' || 'Forest' || 'Grass' || 'Wood':
        paint.addAll({'fill-color': palette.green, 'fill-opacity': .64});
      case 'Sand':
        paint.addAll({'fill-color': palette.sand, 'fill-opacity': .81});
      case 'Water':
        paint.addAll({'fill-color': palette.water, 'fill-opacity': .95});
      case 'River' || 'River intermittent':
        paint['line-color'] = palette.river;
      case 'Bridge' || 'Pier':
        paint['fill-color'] = palette.road;
      case 'Road network':
        layers.add({
          ...layer,
          'id': 'Road casing',
          'paint': {
            ...paint,
            'line-color': palette.casing,
            'line-opacity': .74,
            'line-width': _casingWidth(paint['line-width']),
          },
        });
        paint['line-color'] = [
          'match',
          ['get', 'class'],
          ['motorway', 'trunk', 'primary'],
          palette.artery,
          palette.road,
        ];
        paint['line-opacity'] = 1;
      case 'Railway' || 'Transit' || 'Transit tunnel' || 'Aeroway':
        paint['line-color'] = palette.rail;
      case 'Path minor' || 'Path':
        paint['line-color'] = palette.path;
      case 'Building':
        paint.addAll({'fill-color': palette.building, 'fill-opacity': .77});
      case final id when id == buildingsLayer:
        const height = [
          'coalesce',
          ['get', 'render_height'],
          0,
        ];
        paint.addAll({
          'fill-extrusion-color': [
            'interpolate',
            ['linear'],
            height,
            0,
            palette.wall,
            85,
            palette.roof,
          ],
          'fill-extrusion-height': [
            'interpolate',
            ['linear'],
            ['zoom'],
            15,
            0,
            16,
            height,
          ],
          'fill-extrusion-base': [
            'coalesce',
            ['get', 'render_min_height'],
            0,
          ],
          'fill-extrusion-opacity': 1,
        });
    }
    if (layer['type'] == 'symbol' && paint.containsKey('text-color')) {
      paint.addAll({
        'text-color': palette.text,
        'text-halo-color': palette.halo,
        'text-halo-width': 1.25,
        'text-halo-blur': .35,
      });
    }
    layers.add(layer);
  }
  style['layers'] = layers;
}

Object _casingWidth(Object? roadWidth) {
  if (roadWidth is num) return roadWidth + 1;
  if (roadWidth is! List ||
      roadWidth.length < 5 ||
      roadWidth.first != 'interpolate') {
    return roadWidth ?? 2;
  }
  // Keep the zoom expression at the top level by widening each stop output.
  final width = List<dynamic>.of(roadWidth);
  for (var i = 4; i < width.length; i += 2) {
    final zoom = width[i - 1] as num;
    width[i] = ['+', width[i], ((zoom - 10) * .23).clamp(.25, 2.8)];
  }
  return width;
}
