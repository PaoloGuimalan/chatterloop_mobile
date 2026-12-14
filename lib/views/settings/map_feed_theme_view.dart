import 'package:chatterloop_app/core/design/theme_provider.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:flutter/material.dart';

class MapFeedThemeScreen extends StatefulWidget {
  const MapFeedThemeScreen({super.key});

  @override
  State<MapFeedThemeScreen> createState() => _MapFeedThemeScreenState();
}

class _MapFeedThemeScreenState extends State<MapFeedThemeScreen> {
  bool _saving = false;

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
              child: SwitchListTile(
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                title: Text(
                  'Day and Night cycle',
                  style: TextStyle(
                    fontSize: CLType.title,
                    fontWeight: FontWeight.w600,
                    color: palette.text,
                  ),
                ),
                subtitle: Text(
                  'Light from 6 AM to 6 PM local time, dark overnight.',
                  style: TextStyle(
                    fontSize: CLType.caption,
                    color: palette.text2,
                    height: 1.4,
                  ),
                ),
                value: controller.mapDayNightCycle,
                onChanged: _saving
                    ? null
                    : (value) =>
                        _save(() => controller.setMapDayNightCycle(value)),
              ),
            ),
          ),
          const SizedBox(height: 12),
          CLCard(
            padding: const EdgeInsets.all(4),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  for (final theme in MapFeedTheme.values) ...[
                    if (theme != MapFeedTheme.values.first)
                      Divider(
                        height: 9,
                        indent: 12,
                        endIndent: 12,
                        color: palette.border,
                      ),
                    _ThemeOption(
                      theme: theme,
                      selected: theme == controller.mapFeedTheme,
                      onTap: _saving
                          ? null
                          : () =>
                              _save(() => controller.setMapFeedTheme(theme)),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 0),
            child: Text(
              controller.mapDayNightCycle
                  ? 'Map Feed’s theme button is disabled while the cycle is on.'
                  : 'Map Feed follows the app’s Light or Dark mode.',
              style: TextStyle(fontSize: CLType.caption, color: palette.text2),
            ),
          ),
        ],
      ),
    );
  }
}

class _ThemeOption extends StatelessWidget {
  const _ThemeOption({
    required this.theme,
    required this.selected,
    required this.onTap,
  });

  final MapFeedTheme theme;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    final (icon, description) = switch (theme) {
      MapFeedTheme.standard => (
          Icons.map_outlined,
          'The original street map with simple colors and clear labels.',
        ),
      MapFeedTheme.viceCity => (
          Icons.location_city_outlined,
          'A coastal palette with high-contrast roads and cool blue water.',
        ),
    };
    final radius = BorderRadius.circular(CLRadii.sm);
    return MergeSemantics(
      child: Semantics(
        checked: selected,
        inMutuallyExclusiveGroup: true,
        enabled: onTap != null,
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
                          theme.label,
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
