import 'dart:async';

import 'package:chatterloop_app/core/design/theme_provider.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/map_themes_api.dart';
import 'package:chatterloop_app/models/map_theme.dart';
import 'package:flutter/material.dart';

class MapFeedThemeScreen extends StatefulWidget {
  const MapFeedThemeScreen({super.key, this.api});

  final MapThemesApi? api;

  @override
  State<MapFeedThemeScreen> createState() => _MapFeedThemeScreenState();
}

class _MapFeedThemeScreenState extends State<MapFeedThemeScreen> {
  bool _saving = false;
  late final _api = widget.api ?? MapThemesApi();
  late Future<List<MapThemeInfo>> _catalog = _api.list();
  final _saved = <int, MapThemeInfo>{};
  final _downloading = <int>{};
  bool _readingLocal = false;
  bool _localLoaded = false;
  bool _localFailed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_localLoaded && !_readingLocal) {
      unawaited(_readLocal(ThemeScope.of(context)));
    }
  }

  Future<void> _readLocal(ThemeController controller) async {
    _readingLocal = true;
    try {
      final themes = await controller.mapThemeStore.listSaved();
      if (!mounted) return;
      setState(() {
        _localLoaded = true;
        _localFailed = false;
        _saved.addEntries(themes.map((theme) => MapEntry(theme.id, theme)));
      });
    } on Exception {
      if (mounted) setState(() => _localFailed = true);
    } finally {
      _readingLocal = false;
    }
  }

  Future<void> _download(ThemeController controller, MapThemeInfo info) async {
    if (_saved.containsKey(info.id) || _downloading.contains(info.id)) return;
    setState(() => _downloading.add(info.id));
    try {
      final theme = await _api.download(info.id);
      await controller.mapThemeStore.save(theme);
      if (mounted) setState(() => _saved[info.id] = theme.info);
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Couldn’t download ${info.name}.')),
        );
      }
    } finally {
      if (mounted) setState(() => _downloading.remove(info.id));
    }
  }

  Future<void> _save(Future<void> Function() save) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await save();
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Couldn’t save the map theme setting.')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = ThemeScope.of(context);
    final palette = cl(context);
    final cycleStatus = controller.mapDayNightCycle
        ? 'Map Feed’s theme button is disabled.'
        : 'Map Feed currently follows the app theme.';
    final saved = _saved.values.toList()
      ..sort((first, second) =>
          first.name.toLowerCase().compareTo(second.name.toLowerCase()));
    return CLScreen(
      appBar: AppBar(title: const Text('Themes')),
      backgroundColor: palette.bg,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          CLCard(
            padding: EdgeInsets.zero,
            child: Material(
              type: MaterialType.transparency,
              borderRadius: BorderRadius.circular(CLRadii.md),
              clipBehavior: Clip.antiAlias,
              child: Column(children: [
                _themeSwitch(
                  palette,
                  title: 'Day and Night cycle',
                  description:
                      'Light from 6 AM to 6 PM local time, dark overnight. '
                      '$cycleStatus',
                  value: controller.mapDayNightCycle,
                  save: controller.setMapDayNightCycle,
                ),
                Divider(
                  height: 1,
                  indent: 14,
                  endIndent: 14,
                  color: palette.border,
                ),
                _themeSwitch(
                  palette,
                  title: 'Building transparency',
                  description: 'See through 3D buildings during navigation.',
                  value: controller.mapBuildingTransparency,
                  save: controller.setMapBuildingTransparency,
                ),
                Divider(
                  height: 1,
                  indent: 14,
                  endIndent: 14,
                  color: palette.border,
                ),
                _themeSwitch(
                  palette,
                  title: '3D location marker',
                  description: 'Show a floating pin above buildings in 3D.',
                  value: controller.mapLocationMarker3D,
                  save: controller.setMapLocationMarker3D,
                ),
              ]),
            ),
          ),
          const SizedBox(height: 18),
          _heading(palette, 'Saved on this device'),
          _themeCard(palette, [
            _ThemeOption(
              name: 'Default',
              description:
                  'The original street map with simple colors and clear labels.',
              icon: Icons.map_outlined,
              selected: controller.mapFeedTheme == null,
              onTap: _saving
                  ? null
                  : () => _save(() => controller.setMapFeedTheme(null)),
            ),
            for (final theme in saved)
              _ThemeOption(
                name: theme.name,
                description: theme.description,
                icon: Icons.location_city_outlined,
                selected: theme.id == controller.mapFeedTheme?.info.id,
                onTap: _saving
                    ? null
                    : () => _save(() => controller.setMapFeedTheme(theme.id)),
              ),
            if (_localFailed)
              _errorRow(palette, 'Couldn’t read saved themes.', () {
                setState(() => _localFailed = false);
                unawaited(_readLocal(controller));
              }),
          ]),
          const SizedBox(height: 18),
          _heading(palette, 'Available to download'),
          FutureBuilder<List<MapThemeInfo>>(
            future: _catalog,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done ||
                  (!_localLoaded && !_localFailed)) {
                return _themeCard(palette, const [
                  _ThemeDownloadSkeleton(),
                  _ThemeDownloadSkeleton(),
                ]);
              }
              if (snapshot.hasError) {
                return _themeCard(palette, [
                  _errorRow(palette, 'Couldn’t load available themes.',
                      () => setState(() => _catalog = _api.list())),
                ]);
              }
              final catalog = snapshot.data ?? const <MapThemeInfo>[];
              final available =
                  catalog.where((theme) => !_saved.containsKey(theme.id));
              return _themeCard(palette, [
                if (available.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(10),
                    child: Text(
                      catalog.isEmpty
                          ? 'No themes available to download.'
                          : 'All available themes are saved on this device.',
                      style: TextStyle(
                          fontSize: CLType.bodySm, color: palette.text2),
                    ),
                  ),
                for (final theme in available)
                  _ThemeOption(
                    name: theme.name,
                    description: theme.description,
                    icon: Icons.location_city_outlined,
                    action: IconButton(
                      tooltip: 'Download ${theme.name}',
                      color: palette.brand,
                      onPressed:
                          _downloading.contains(theme.id) || !_localLoaded
                              ? null
                              : () => _download(controller, theme),
                      icon: _downloading.contains(theme.id)
                          ? const SizedBox.square(
                              dimension: 20,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.download_outlined, size: 22),
                    ),
                  ),
              ]);
            },
          ),
        ],
      ),
    );
  }

  Widget _themeSwitch(
    CLPalette palette, {
    required String title,
    required String description,
    required bool value,
    required Future<void> Function(bool) save,
  }) =>
      SwitchListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        title: Text(
          title,
          style: TextStyle(
            fontSize: CLType.title,
            fontWeight: FontWeight.w600,
            color: palette.text,
          ),
        ),
        subtitle: Text(
          description,
          style: TextStyle(
            fontSize: CLType.caption,
            color: palette.text2,
            height: 1.4,
          ),
        ),
        value: value,
        onChanged: _saving ? null : (value) => _save(() => save(value)),
      );

  Widget _heading(CLPalette palette, String label) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(label,
            style: TextStyle(
                fontSize: CLType.bodySm,
                fontWeight: FontWeight.w700,
                color: palette.text2)),
      );

  Widget _themeCard(CLPalette palette, List<Widget> rows) => CLCard(
        padding: const EdgeInsets.all(4),
        child: Material(
          type: MaterialType.transparency,
          child: Column(children: [
            for (var index = 0; index < rows.length; index++) ...[
              if (index > 0)
                Divider(
                    height: 9,
                    indent: 12,
                    endIndent: 12,
                    color: palette.border),
              rows[index],
            ],
          ]),
        ),
      );

  Widget _errorRow(CLPalette palette, String message, VoidCallback retry) =>
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(children: [
          Expanded(
              child: Text(message,
                  style: TextStyle(
                    fontSize: CLType.bodySm,
                    color: palette.text2,
                  ))),
          TextButton(onPressed: retry, child: const Text('Retry')),
        ]),
      );
}

class _ThemeOption extends StatelessWidget {
  const _ThemeOption({
    required this.name,
    required this.description,
    required this.icon,
    this.selected = false,
    this.onTap,
    this.action,
  });

  final String name;
  final String description;
  final IconData icon;
  final bool selected;
  final VoidCallback? onTap;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    final radius = BorderRadius.circular(CLRadii.sm);
    return MergeSemantics(
      child: Semantics(
        checked: action == null ? selected : null,
        inMutuallyExclusiveGroup: action == null,
        enabled: action == null ? onTap != null : null,
        child: Ink(
          decoration: BoxDecoration(
            color: selected ? palette.brandSoft : Colors.transparent,
            borderRadius: radius,
          ),
          child: InkWell(
            onTap: onTap,
            borderRadius: radius,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
              child: Row(
                children: [
                  Icon(icon,
                      size: 20,
                      color: selected ? palette.brand : palette.text2),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          style: TextStyle(
                            fontSize: CLType.title,
                            fontWeight: FontWeight.w600,
                            color: palette.text,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          description,
                          style: TextStyle(
                            fontSize: CLType.caption,
                            color: palette.text2,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  action ??
                      Icon(
                        selected
                            ? Icons.check_circle
                            : Icons.radio_button_unchecked,
                        size: 20,
                        color: selected ? palette.brand : palette.text3,
                      ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ThemeDownloadSkeleton extends StatelessWidget {
  const _ThemeDownloadSkeleton();

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.symmetric(horizontal: 10, vertical: 16),
        child: Row(children: [
          CLSkeleton(width: 20, height: 20),
          SizedBox(width: 12),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                CLSkeleton(width: 110, height: 13),
                SizedBox(height: 7),
                CLSkeleton(width: 192, height: 11),
              ])),
          SizedBox(width: 8),
          CLSkeleton(width: 24, height: 24),
          SizedBox(width: 10),
        ]),
      );
}
