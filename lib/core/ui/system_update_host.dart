// The update screen. Mounted once, above the router (main.dart's builder), so
// it can cover any screen - the login screen included - without being a route
// that a back press or a redirect could take away.
//
// Required updates cover the app with no way past. Optional ones can be
// skipped, and stay skipped for that build.

import 'dart:math' as math;

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/system_update_api.dart';
import 'package:chatterloop_app/core/ui/system_update_controller.dart';
import 'package:chatterloop_app/core/utils/app_version.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

class SystemUpdateHost extends StatefulWidget {
  final SystemUpdateController controller;
  final Widget child;

  const SystemUpdateHost({
    super.key,
    required this.controller,
    required this.child,
  });

  @override
  State<SystemUpdateHost> createState() => _SystemUpdateHostState();
}

class _SystemUpdateHostState extends State<SystemUpdateHost>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.controller.check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) widget.controller.checkOnResume();
  }

  Future<void> _openStore(SystemUpdateInfo update) async {
    var url = update.storeUrl;
    // Android's listing follows from the package name. iOS needs the App
    // Store id, which only the release row can supply.
    if (url.isEmpty &&
        AppVersion.platform == 'android' &&
        AppVersion.packageName.isNotEmpty) {
      url =
          'https://play.google.com/store/apps/details?id=${AppVersion.packageName}';
    }
    if (url.isEmpty) return;
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      child: widget.child,
      builder: (context, child) {
        final update = widget.controller.update;
        return Stack(
          children: [
            child!,
            if (update != null)
              Positioned.fill(
                child: _SystemUpdateScreen(
                  update: update,
                  onUpdate: () => _openStore(update),
                  onSkip:
                      update.required ? null : widget.controller.skipOptional,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _SystemUpdateScreen extends StatelessWidget {
  final SystemUpdateInfo update;
  final VoidCallback onUpdate;

  /// Null for a required update - there is no way past it.
  final VoidCallback? onSkip;

  const _SystemUpdateScreen({
    required this.update,
    required this.onUpdate,
    required this.onSkip,
  });

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    final title = update.title.isNotEmpty
        ? update.title
        : update.required
            ? 'Update required'
            : 'Update available';
    final message = update.required
        ? 'This version of Chatterloop is no longer supported. Update to '
            'version ${update.version} to keep using the app.'
        : 'Version ${update.version} of Chatterloop is available.';

    const pad = 24.0;

    return Material(
      color: p.bg,
      child: SafeArea(
        // Centred as ONE block - logo, words, notes and buttons together -
        // rather than spread by Spacers, which parked the buttons at the
        // bottom edge, far from what they act on.
        //
        // At least the screen's height, so a short page sits in the middle;
        // anything taller (landscape, long notes) scrolls instead of being
        // squeezed into the height that is there.
        child: LayoutBuilder(
          builder: (context, viewport) => SingleChildScrollView(
            padding: const EdgeInsets.all(pad),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                  minHeight: math.max(0, viewport.maxHeight - pad * 2)),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CLLogoTile(size: 88),
                      const SizedBox(height: 24),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: CLType.hero,
                          fontWeight: FontWeight.w800,
                          color: p.text,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        message,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: CLType.body,
                          color: p.text2,
                          height: 1.4,
                        ),
                      ),
                      if (update.details.isNotEmpty) ...[
                        const SizedBox(height: 20),
                        // Capped, and scrolls inside its card past that: long
                        // release notes must not push the buttons a page away.
                        ConstrainedBox(
                          constraints: BoxConstraints(
                              maxHeight:
                                  math.min(240, viewport.maxHeight * 0.4)),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: p.surface,
                              borderRadius: BorderRadius.circular(CLRadii.md),
                              border: Border.all(color: p.border),
                            ),
                            child: SingleChildScrollView(
                              child: Text(
                                update.details,
                                style: TextStyle(
                                  fontSize: CLType.bodySm,
                                  color: p.text2,
                                  height: 1.45,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 28),
                      CLBtn(
                        label: 'Update now',
                        onPressed: onUpdate,
                        size: CLBtnSize.lg,
                        block: true,
                      ),
                      if (onSkip != null) ...[
                        const SizedBox(height: 8),
                        CLBtn(
                          label: 'Not now',
                          onPressed: onSkip,
                          variant: CLBtnVariant.ghost,
                          size: CLBtnSize.lg,
                          block: true,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
