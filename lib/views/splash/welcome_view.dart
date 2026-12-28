import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:flutter/material.dart';

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen>
    with SingleTickerProviderStateMixin {
  static const _logoSize = 120.0;

  late final _floatController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  late final _logoPosition = _floatController
      .drive(CurveTween(curve: Curves.easeInOut))
      .drive(Tween(begin: Offset.zero, end: const Offset(0, -7 / _logoSize)));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _floatController.reset();
    } else if (!_floatController.isAnimating) {
      _floatController.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _floatController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    return Scaffold(
      backgroundColor: p.bg,
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SlideTransition(
              position: _logoPosition,
              child: const CLLogoTile(size: _logoSize),
            ),
            const SizedBox(height: 16),
            Text(
              "Chatterloop",
              style: TextStyle(
                  fontSize: CLType.hero,
                  fontWeight: FontWeight.w800,
                  color: p.text,
                  letterSpacing: -0.5),
            ),
            const SizedBox(height: 4),
            Text("Link · Share · Explore",
                style: TextStyle(fontSize: CLType.body, color: p.text2)),
          ],
        ),
      ),
    );
  }
}
