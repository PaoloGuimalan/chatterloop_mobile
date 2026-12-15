import 'dart:convert';
import 'dart:io';

import 'package:chatterloop_app/models/map_theme.dart';
import 'package:path_provider/path_provider.dart';

class MapThemeStore {
  const MapThemeStore({this.supportDirectory = getApplicationSupportDirectory});

  final Future<Directory> Function() supportDirectory;

  Future<Directory> _directory() async =>
      Directory('${(await supportDirectory()).path}/map-themes');

  Future<List<MapThemeInfo>> listSaved() async {
    final directory = await _directory();
    if (!await directory.exists()) return [];
    final saved = <MapThemeInfo>[];
    await for (final entry in directory.list(followLinks: false)) {
      if (entry is! File || !entry.path.endsWith('.json')) continue;
      final theme = await _read(entry);
      if (theme != null) saved.add(theme.info);
    }
    return saved;
  }

  Future<DownloadedMapTheme?> load(int id) async {
    final directory = await _directory();
    final theme = await _read(File('${directory.path}/$id.json'));
    return theme?.info.id == id ? theme : null;
  }

  Future<DownloadedMapTheme?> _read(File file) async {
    try {
      return DownloadedMapTheme.fromJson(jsonDecode(await file.readAsString()));
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<void> save(DownloadedMapTheme theme) async {
    final directory = await (await _directory()).create(recursive: true);
    final staging = await directory.createTemp('download-');
    final file = File('${staging.path}/theme.json');
    try {
      await file.writeAsString(jsonEncode(theme.toJson()), flush: true);
      await file.rename('${directory.path}/${theme.info.id}.json');
    } finally {
      if (await file.exists()) await file.delete();
      await staging.delete();
    }
  }
}
