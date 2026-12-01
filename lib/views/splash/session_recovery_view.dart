import 'package:chatterloop_app/core/design/theme_provider.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:flutter/material.dart';

class SessionRecoveryScreen extends StatefulWidget {
  const SessionRecoveryScreen({
    super.key,
    required this.onRetry,
    required this.onLogout,
  });

  final Future<void> Function() onRetry;
  final Future<void> Function() onLogout;

  @override
  State<SessionRecoveryScreen> createState() => _SessionRecoveryScreenState();
}

class _SessionRecoveryScreenState extends State<SessionRecoveryScreen> {
  bool _retrying = false;
  bool _loggingOut = false;
  bool _logoutFailed = false;

  Future<void> _tryAgain() async {
    setState(() {
      _retrying = true;
      _logoutFailed = false;
    });
    try {
      await widget.onRetry();
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  Future<void> _logOut() async {
    setState(() {
      _loggingOut = true;
      _logoutFailed = false;
    });
    try {
      await widget.onLogout();
    } catch (_) {
      if (mounted) {
        setState(() {
          _logoutFailed = true;
          _loggingOut = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    final dark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: p.bg,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 424),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(22, 17, 22, 22),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            const SizedBox(width: 48),
                            Expanded(
                              child: Text(
                                'Chatterloop',
                                textAlign: TextAlign.center,
                                style: clWordmark(
                                  fontSize: CLType.screenTitle,
                                  color: p.text,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: dark
                                  ? 'Switch to light mode'
                                  : 'Switch to dark mode',
                              icon: Icon(
                                dark ? Icons.light_mode : Icons.dark_mode,
                                color: p.text2,
                              ),
                              onPressed: () => ThemeScope.of(context).toggle(),
                            ),
                          ],
                        ),
                        Expanded(
                          child: Center(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 22),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 62,
                                    height: 62,
                                    decoration: BoxDecoration(
                                      color: p.brandSoft,
                                      borderRadius:
                                          BorderRadius.circular(CLRadii.lg),
                                    ),
                                    child: Icon(
                                      Icons.cloud_off_outlined,
                                      size: 28,
                                      color: p.brand,
                                    ),
                                  ),
                                  const SizedBox(height: 19),
                                  Text(
                                    'We couldn’t connect',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: p.text,
                                      fontSize: CLType.hero,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.5,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  ConstrainedBox(
                                    constraints:
                                        const BoxConstraints(maxWidth: 248),
                                    child: Semantics(
                                      liveRegion: true,
                                      child: Text(
                                        _logoutFailed
                                            ? 'Couldn’t log out. Please try again.'
                                            : 'Check your connection or try again in a moment.',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: p.text2,
                                          fontSize: CLType.body,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        CLBtn(
                          label: _retrying ? 'Checking…' : 'Try again',
                          iconL: Icons.refresh,
                          onPressed:
                              _retrying || _loggingOut ? null : _tryAgain,
                          size: CLBtnSize.lg,
                          block: true,
                        ),
                        const SizedBox(height: 8),
                        CLBtn(
                          label: 'Log out',
                          onPressed: _loggingOut ? null : _logOut,
                          variant: CLBtnVariant.ghost,
                          size: CLBtnSize.lg,
                          block: true,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
