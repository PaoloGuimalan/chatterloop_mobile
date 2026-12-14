import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/location/device_location.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/core/utils/map_feed_prefs.dart';
import 'package:flutter/material.dart';

class MapFeedSettingsScreen extends StatefulWidget {
  const MapFeedSettingsScreen({super.key});

  @override
  State<MapFeedSettingsScreen> createState() => _MapFeedSettingsScreenState();
}

class _MapFeedSettingsScreenState extends State<MapFeedSettingsScreen> {
  late final String _entityId;
  bool _shareLocation = false;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _entityId = appStore.state.userAuth.user.entityId;
    _load();
  }

  Future<void> _load() async {
    final share = await MapFeedPrefs.readShare(_entityId);
    if (!mounted) return;
    setState(() {
      _shareLocation = share;
      _loaded = true;
    });
  }

  Future<void> _setShare(bool v) async {
    setState(() => _shareLocation = v);
    await MapFeedPrefs.setShare(_entityId, v);
  }

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    final location = DeviceLocationScope.maybeOf(context);
    final enabled = location?.enabled ?? false;
    final checking = location?.busy ?? false;
    return CLScreen(
      backgroundColor: p.bg,
      appBar: AppBar(title: const Text('Map Feed Access')),
      body: !_loaded
          ? Center(child: CircularProgressIndicator(color: p.brand))
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _toggleSection(
                    p,
                    title: 'Enable location',
                    desc: 'Show your current position and speed on Map Feed.',
                    value: enabled,
                    onLabel: 'Enabled',
                    offLabel: checking ? 'Checking…' : 'Disabled',
                    onChanged:
                        location != null && location.supported && !checking
                            ? location.setEnabled
                            : null,
                  ),
                  if (enabled) ...[
                    const SizedBox(height: 26),
                    _toggleSection(
                      p,
                      title: 'Keep location active in background',
                      desc:
                          'Keep updating after you press Home or switch apps. This setting resets when you close the app. If notifications are allowed, tap Stop location in the notification to turn off location.',
                      value: location?.backgroundEnabled ?? false,
                      onLabel: 'Enabled',
                      offLabel: 'Disabled',
                      onChanged:
                          checking ? null : location?.setBackgroundEnabled,
                    ),
                    const SizedBox(height: 26),
                    _toggleSection(
                      p,
                      title: 'Share location',
                      desc:
                          'Let your friends know where you are, and let anyone nearby see your location.',
                      value: _shareLocation,
                      onLabel: 'Sharing',
                      offLabel: 'Disabled',
                      onChanged: _setShare,
                    ),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _toggleSection(
    CLPalette p, {
    required String title,
    required String desc,
    required bool value,
    required String onLabel,
    required String offLabel,
    required ValueChanged<bool>? onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title,
            style: TextStyle(
                fontSize: CLType.title,
                fontWeight: FontWeight.w700,
                color: p.text)),
        const SizedBox(height: 4),
        Text(desc,
            style: TextStyle(
                fontSize: CLType.bodySm, color: p.text2, height: 1.4)),
        const SizedBox(height: 8),
        Row(
          children: [
            Switch(
              value: value,
              onChanged: onChanged,
              activeTrackColor: p.brand,
            ),
            const SizedBox(width: 6),
            Text(value ? onLabel : offLabel,
                style: TextStyle(
                    fontSize: CLType.body,
                    fontWeight: FontWeight.w600,
                    color: p.text2)),
          ],
        ),
      ],
    );
  }
}
