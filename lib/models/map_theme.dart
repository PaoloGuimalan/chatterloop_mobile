import 'package:flutter/material.dart';

class MapThemeInfo {
  const MapThemeInfo(
      {required this.id, required this.name, required this.description});

  final int id;
  final String name;
  final String description;

  factory MapThemeInfo.fromJson(Object? json) {
    if (json
        case {
          'id': final int id,
          'name': final String name,
          'description': final String description
        } when id > 0 && name.trim().isNotEmpty) {
      return MapThemeInfo(id: id, name: name, description: description);
    }
    throw const FormatException('Invalid map theme details.');
  }

  Map<String, Object> toJson() =>
      {'id': id, 'name': name, 'description': description};
}

class DownloadedMapTheme {
  const DownloadedMapTheme._(this.info, this._light, this._dark);

  final MapThemeInfo info;
  final Map<String, dynamic> _light;
  final Map<String, dynamic> _dark;

  factory DownloadedMapTheme.fromJson(Object? json) {
    final info = MapThemeInfo.fromJson(json);
    if (json
        case {
          'light_style': final Map<String, dynamic> light,
          'dark_style': final Map<String, dynamic> dark,
        }) {
      validateMapStyle(light);
      validateMapStyle(dark);
      return DownloadedMapTheme._(info, light, dark);
    }
    throw const FormatException('Both map theme variants are required.');
  }

  Map<String, dynamic> styleFor(Brightness brightness) =>
      brightness == Brightness.dark ? _dark : _light;

  Map<String, Object> toJson() => {
        ...info.toJson(),
        'light_style': _light,
        'dark_style': _dark,
      };
}

void validateMapStyle(Object? style) {
  if (style
      case {
        'version': 8,
        'sources': Map(),
        'layers': final List<dynamic> layers
      }) {
    if (layers.every((layer) =>
        layer is Map && layer['id'] is String && layer['type'] is String)) {
      return;
    }
  }
  throw const FormatException('Invalid MapLibre style v8 data.');
}
