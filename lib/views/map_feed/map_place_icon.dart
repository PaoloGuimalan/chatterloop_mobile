import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/requests/map_directions_api.dart';
import 'package:chatterloop_app/core/requests/map_item_icon.dart';
import 'package:flutter/material.dart';

import 'map_item_art.dart';

const mapPlaceIconAttribution =
    '<a href="https://fontawesome.com/icons/map-location-dot">Map Location Dot by Font Awesome</a> '
    '(<a href="https://creativecommons.org/licenses/by/4.0/">CC BY 4.0</a>)';

Color mapPlaceBackground(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? const Color(0xff3b2b55)
        : const Color(0xfff0e7ff);

Color mapPlaceForeground(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? const Color(0xffd5bbff)
        : const Color(0xff6540a1);

// The same Font Awesome 576 × 512 glyph as react-icons/fa6's FaMapLocationDot.
final _placePath = Path()
  ..fillType = PathFillType.evenOdd
  ..moveTo(408, 120)
  ..relativeCubicTo(0, 54.6, -73.1, 151.9, -105.2, 192)
  ..relativeCubicTo(-7.7, 9.6, -22, 9.6, -29.6, 0)
  ..cubicTo(241.1, 271.9, 168, 174.6, 168, 120)
  ..cubicTo(168, 53.7, 221.7, 0, 288, 0)
  ..cubicTo(354.3, 0, 408, 53.7, 408, 120)
  ..close()
  ..moveTo(416, 200.4)
  ..relativeCubicTo(3.5, -6.9, 6.7, -13.8, 9.6, -20.6)
  ..relativeCubicTo(.5, -1.2, 1, -2.5, 1.5, -3.7)
  ..relativeLineTo(116, -46.4)
  ..cubicTo(558.9, 123.4, 576, 135, 576, 152)
  ..lineTo(576, 422.8)
  ..relativeCubicTo(0, 9.8, -6, 18.6, -15.1, 22.3)
  ..lineTo(416, 503)
  ..close()
  ..moveTo(137.6, 138.3)
  ..relativeCubicTo(2.4, 14.1, 7.2, 28.3, 12.8, 41.5)
  ..relativeCubicTo(2.9, 6.8, 6.1, 13.7, 9.6, 20.6)
  ..lineTo(160, 451.8)
  ..lineTo(32.9, 502.7)
  ..cubicTo(17.1, 509, 0, 497.4, 0, 480.4)
  ..lineTo(0, 209.6)
  ..relativeCubicTo(0, -9.8, 6, -18.6, 15.1, -22.3)
  ..close()
  ..moveTo(327.8, 332)
  ..relativeCubicTo(13.9, -17.4, 35.7, -45.7, 56.2, -77)
  ..lineTo(384, 504.3)
  ..lineTo(192, 449.4)
  ..lineTo(192, 255)
  ..relativeCubicTo(20.5, 31.3, 42.3, 59.6, 56.2, 77)
  ..relativeCubicTo(20.5, 25.6, 59.1, 25.6, 79.6, 0)
  ..close()
  ..addOval(Rect.fromCircle(center: const Offset(288, 112), radius: 40));

class MapPlaceIcon extends StatelessWidget {
  const MapPlaceIcon(
      {super.key,
      this.type = MapPlaceType.unknown,
      this.size = 21,
      this.color,
      this.bookmarkIcon});

  final MapPlaceType type;
  final double size;
  final Color? color;
  final MapItemIcon? bookmarkIcon;

  @override
  Widget build(BuildContext context) {
    final ink = color ?? mapPlaceForeground(context);
    if (bookmarkIcon case final selected?) {
      return MapItemArt(selected, size: size, color: ink);
    }
    final icon = switch (type) {
      MapPlaceType.amenity => Icons.storefront,
      MapPlaceType.building => Icons.corporate_fare,
      MapPlaceType.street => Icons.signpost,
      MapPlaceType.suburb => Icons.holiday_village,
      MapPlaceType.district => Icons.grid_view,
      MapPlaceType.postcode => Icons.markunread_mailbox,
      MapPlaceType.city => Icons.location_city,
      MapPlaceType.county => Icons.account_tree,
      MapPlaceType.state => Icons.flag,
      MapPlaceType.country => Icons.public,
      MapPlaceType.unknown => null,
    };
    return icon != null
        ? Icon(icon, size: size, color: ink)
        : Center(
            child: CustomPaint(
                size: Size.square(size), painter: _PlacePainter(ink)));
  }
}

class _PlacePainter extends CustomPainter {
  const _PlacePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 576;
    canvas.translate(0, (size.height - 512 * scale) / 2);
    canvas.scale(scale);
    canvas.drawPath(_placePath, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_PlacePainter oldDelegate) => color != oldDelegate.color;
}

class MapPlaceBadge extends StatelessWidget {
  const MapPlaceBadge({super.key, required this.verified});

  final bool verified;

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    return Material(
      color: palette.surface,
      elevation: 1,
      shape: CircleBorder(side: BorderSide(color: palette.border)),
      child: SizedBox.square(
          dimension: 16,
          child: Icon(Icons.verified,
              size: 13,
              color: verified ? palette.brand : palette.text3,
              semanticLabel: verified ? 'Verified place' : 'Unverified place')),
    );
  }
}

class MapPlaceSearchIcon extends StatelessWidget {
  const MapPlaceSearchIcon(
      {super.key,
      required this.type,
      required this.suggested,
      this.verified = false,
      this.bookmarkIcon});

  final MapPlaceType type;
  final bool suggested;
  final bool verified;
  final MapItemIcon? bookmarkIcon;

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    return SizedBox.square(
      dimension: 32,
      child: Stack(clipBehavior: Clip.none, children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color:
                  suggested ? mapPlaceBackground(context) : palette.brandSoft,
              borderRadius: BorderRadius.circular(8),
            ),
            child: !suggested && type == MapPlaceType.unknown
                ? Icon(Icons.location_on, color: palette.brand, size: 17)
                : MapPlaceIcon(
                    type: type,
                    size: 18,
                    color: suggested ? null : palette.brand,
                    bookmarkIcon: suggested ? bookmarkIcon : null),
          ),
        ),
        if (suggested)
          Positioned(
              top: -3, right: -3, child: MapPlaceBadge(verified: verified)),
      ]),
    );
  }
}

class PlaceBookmarkBadge extends StatelessWidget {
  const PlaceBookmarkBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    return Material(
      color: palette.surface,
      elevation: 1,
      shape: CircleBorder(side: BorderSide(color: palette.border)),
      child: SizedBox.square(
        dimension: 16,
        child: Icon(Icons.bookmark,
            size: 12,
            color: mapPlaceForeground(context),
            semanticLabel: 'Saved in Your Places'),
      ),
    );
  }
}
