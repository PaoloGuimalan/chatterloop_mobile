import 'package:chatterloop_app/core/design/theme_provider.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:flutter/material.dart';

class MapAnimationsScreen extends StatefulWidget {
  const MapAnimationsScreen({super.key});

  @override
  State<MapAnimationsScreen> createState() => _MapAnimationsScreenState();
}

class _MapAnimationsScreenState extends State<MapAnimationsScreen> {
  bool _saving = false;

  Future<void> _save(ThemeController preferences, bool enabled) async {
    setState(() => _saving = true);
    try {
      await preferences.setMapMarkerFocusTransition(enabled);
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Couldn’t save the marker focus transition setting.'),
        ));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    final preferences = ThemeScope.of(context);
    return CLScreen(
      backgroundColor: palette.bg,
      appBar: AppBar(title: const Text('Animations')),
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
                title: Text('Marker focus transition',
                    style: TextStyle(
                        fontSize: CLType.title,
                        fontWeight: FontWeight.w600,
                        color: palette.text)),
                subtitle: Text(
                  'Zoom out, glide, and zoom back in when switching to a marker '
                  'outside the current view. Turn off to use the standard transition.',
                  style: TextStyle(
                      fontSize: CLType.caption,
                      color: palette.text2,
                      height: 1.4),
                ),
                value: preferences.mapMarkerFocusTransition,
                onChanged: _saving ? null : (value) => _save(preferences, value),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
