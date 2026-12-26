import 'package:flutter/material.dart';

const mapPalmTreeAttribution =
    '<a href="https://game-icons.net/1x1/delapouite/palm-tree.html">'
    'Palm tree by Delapouite</a> '
    '(<a href="https://creativecommons.org/licenses/by/3.0/">CC BY 3.0</a>)';

// The original 512 × 512 path used by react-icons/gi's GiPalmTree.
final _palmTreePath = Path()
  ..moveTo(179.125, 20.625)
  ..relativeCubicTo(-28.052, .12, -54.046, 5.813, -66.72, 9.78)
  ..relativeCubicTo(0, 0, 114.968, 19.51, 124.532, 98.876)
  ..cubicTo(149.573, 3.32, 54.28, 155.657, 54.28, 155.657)
  ..relativeCubicTo(19.868, -5.212, 76.76, -20.682, 114.75, -14.156)
  ..relativeCubicTo(25.992, 4.465, 51.33, 28.03, 50.236, 27.733)
  ..relativeCubicTo(-61.943, 15.24, -160.35, 290.92, -143.64, 313.308)
  ..relativeCubicTo(14.9, 17.12, 29.816, 11.28, 44.718, 2.595)
  ..relativeCubicTo(7.376, -58.425, 64.938, -314.765, 135.375, -294.072)
  ..relativeCubicTo(.01, .003, .02, -.003, .03, 0)
  ..relativeCubicTo(5.93, 2.03, 11.54, 5.59, 11.844, 11.03)
  ..relativeCubicTo(.58, 10.363, -6.11, 27.3, -4.53, 39.063)
  ..relativeCubicTo(3.662, 27.296, 9.007, 36.79, 16.78, 46.313)
  ..relativeCubicTo(18.564, -10.435, 36.326, -48.057, 40, -67.564)
  ..relativeCubicTo(16.634, 7.284, 43.373, 24.155, 65.187, 86.813)
  ..relativeCubicTo(11.404, -58.716, -5.042, -105.03, -59.03, -125.595)
  ..relativeCubicTo(23.38, -10.105, 125.142, 41.03, 137.563, 69.53)
  ..cubicTo(475.648, 199.264, 390.167, 136.378, 319, 139.72)
  ..relativeCubicTo(13.644, -3.56, 28.638, .6, 42.906, -9.907)
  ..relativeCubicTo(19.146, -14.098, 41.474, -26.24, 62.28, -39.282)
  ..relativeCubicTo(-69.972, -30.435, -134.545, -15.407, -139.092, 16.095)
  ..relativeCubicTo(-3.573, -69.916, -57.83, -86.204, -105.97, -86)
  ..close();

class MapPalmTreeIcon extends StatelessWidget {
  const MapPalmTreeIcon({super.key, required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Center(
        widthFactor: 1,
        heightFactor: 1,
        child: CustomPaint(
          size: Size.square(size),
          painter: _PalmTreePainter(color),
        ),
      );
}

class _PalmTreePainter extends CustomPainter {
  const _PalmTreePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 512, size.height / 512);
    canvas.drawPath(_palmTreePath, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PalmTreePainter oldDelegate) =>
      oldDelegate.color != color;
}
