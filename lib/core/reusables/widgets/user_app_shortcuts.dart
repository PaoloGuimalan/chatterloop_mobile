import 'package:chatterloop_app/core/design/rails.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/core/requests/event_api.dart';
import 'package:chatterloop_app/core/ui/cl_alerts.dart';
import 'package:chatterloop_app/core/utils/endpoints.dart';
import 'package:chatterloop_app/views/calendar/event_widgets.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

class UserAppShortcuts extends StatefulWidget {
  final VoidCallback onSettings;
  final VoidCallback? onCommunities;
  final bool isActingAsPage;
  final Future<bool> Function()? calendarAvailability;
  const UserAppShortcuts(
      {super.key,
      required this.onSettings,
      this.onCommunities,
      this.isActingAsPage = false,
      this.calendarAvailability});

  @override
  State<UserAppShortcuts> createState() => _UserAppShortcutsState();
}

class _UserAppShortcutsState extends State<UserAppShortcuts> {
  bool _checkingCalendar = false;

  Future<void> _openCalendar() async {
    if (_checkingCalendar) return;
    final entityId = appStore.state.userAuth.user.entityId;
    _checkingCalendar = true;
    try {
      final available =
          await (widget.calendarAvailability ?? EventApi.checkAvailability)();
      if (!mounted || appStore.state.userAuth.user.entityId != entityId) return;
      if (available) {
        context.push('/calendar');
      } else {
        CLAlerts.show('Calendar is not available yet.',
            type: CLAlertType.warning);
      }
    } catch (_) {
      if (!mounted || appStore.state.userAuth.user.entityId != entityId) return;
      CLAlerts.show('Couldn’t check Calendar access. Try again.',
          type: CLAlertType.error);
    } finally {
      _checkingCalendar = false;
    }
  }

  Future<void> _openPages() async {
    try {
      if (await launchUrl(Uri.parse('${Endpoints.origin}/pages'),
          mode: LaunchMode.externalApplication)) {
        return;
      }
    } catch (_) {}
    CLAlerts.show("Couldn't open Pages. Please try again.",
        type: CLAlertType.error);
  }

  @override
  Widget build(BuildContext context) {
    final textScaler = MediaQuery.textScalerOf(context);
    final tileHeight = 62 + textScaler.scale(CLType.caption) * 2.5;
    final user = appStore.state.userAuth.user;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const CLSectionHeader(title: 'Apps'),
        GridView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            crossAxisSpacing: 8,
            mainAxisSpacing: 8,
            mainAxisExtent: tileHeight,
          ),
          children: [
            _tile(context, widget.isActingAsPage ? 'Manage realm' : 'Settings',
                'settings', widget.onSettings),
            _tile(context, 'Servers', 'servers',
                () => context.push('/server-browser')),
            _tile(context, 'Community', 'community',
                widget.onCommunities ?? () => context.push('/communities')),
            _tile(context, 'Pages', 'pages', _openPages),
            if (user.allowedModules.contains('module.diary.access'))
              _tile(context, 'Diary', 'diary', () => context.push('/diary')),
            if (user.allowedModules.contains('module.notes.access'))
              _tile(context, 'Notes', 'notes', () => context.push('/notes')),
            _tile(context, 'Calendar', 'calendar', _openCalendar),
          ],
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _tile(BuildContext context, String label, String iconName,
      VoidCallback? onTap) {
    final p = cl(context);
    return Opacity(
      opacity: onTap == null ? 0.55 : 1,
      child: Material(
        color: p.surface2,
        borderRadius: BorderRadius.circular(CLRadii.md),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(CLRadii.md),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 40,
                  height: 40,
                  child: Center(
                    child: switch (iconName) {
                      'calendar' => const EventGlyph(bare: true),
                      'community' => Icon(Icons.groups,
                          size: 28,
                          color: Theme.of(context).colorScheme.primary),
                      _ => Image.asset('assets/images/app-icon-$iconName.png',
                          width: 28, height: 28, excludeFromSemantics: true),
                    },
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: CLType.caption,
                    height: 1.25,
                    fontWeight: FontWeight.w600,
                    color: onTap == null ? p.text3 : p.text,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
