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

  Future<void> _select(ThemeController controller, MapFeedTheme? theme) async {
    if (theme == null || theme == controller.mapFeedTheme || _saving) return;
    setState(() => _saving = true);
    try {
      await controller.setMapFeedTheme(theme);
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Couldn’t save the map theme.')),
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
              child: RadioGroup<MapFeedTheme>(
                groupValue: controller.mapFeedTheme,
                onChanged: (theme) => _select(controller, theme),
                child: Column(
                  children: [
                    for (final theme in MapFeedTheme.values)
                      RadioListTile<MapFeedTheme>(
                        title: Text(theme.label),
                        value: theme,
                        enabled: !_saving,
                        activeColor: palette.brand,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
