import 'dart:math' as math;

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/models/user_models/user_auth_model.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

double? mapFeedSpeedKmh(double metersPerSecond) =>
    metersPerSecond.isFinite && metersPerSecond >= 0
        ? metersPerSecond * 3.6
        : null;

double mapFeedFollowZoom(double? speedKmh) => switch (speedKmh) {
      null => 17,
      < 5 => 18,
      < 15 => 17,
      < 40 => 16,
      < 80 => 15,
      _ => 14,
    };

class MapFeedLocationOverlays extends StatefulWidget {
  const MapFeedLocationOverlays({
    super.key,
    required this.point,
    required this.user,
    required this.speedKmh,
    required this.showProfile,
    required this.showSpeed,
  });

  final ValueListenable<Offset?> point;
  final UserAccount user;
  final double? speedKmh;
  final bool showProfile;
  final bool showSpeed;

  @override
  State<MapFeedLocationOverlays> createState() =>
      _MapFeedLocationOverlaysState();
}

class _MapFeedLocationOverlaysState extends State<MapFeedLocationOverlays> {
  Widget? _profileCard;

  @override
  void didUpdateWidget(covariant MapFeedLocationOverlays oldWidget) {
    super.didUpdateWidget(oldWidget);
    final before = oldWidget.user;
    final after = widget.user;
    if (before.id != after.id ||
        before.personalEntityId != after.personalEntityId ||
        before.personalDisplayName != after.personalDisplayName ||
        before.username != after.username ||
        before.profile != after.profile ||
        before.coverphoto != after.coverphoto) {
      _profileCard = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    const profileSize = Size(184, 106);
    const speedSize = Size(106, 40);
    return ClipRect(
      child: IgnorePointer(
        child: LayoutBuilder(builder: (context, constraints) {
          final viewport = Offset.zero & constraints.biggest;
          return ValueListenableBuilder<Offset?>(
            valueListenable: widget.point,
            child: widget.showSpeed ? _speed(context) : null,
            builder: (context, point, speedCard) {
              // These offsets are relative to the native map's projected point.
              // The viewport clips the cards as they pan past its edges.
              final profile = widget.showProfile && point != null
                  ? (point + const Offset(16, 14)) & profileSize
                  : null;
              final speed = speedCard != null && point != null
                  ? (point -
                          Offset(16 + speedSize.width, 14 + speedSize.height)) &
                      speedSize
                  : null;
              if (profile != null && viewport.overlaps(profile)) {
                _profileCard ??= RepaintBoundary(
                  child: _LocationProfileCard(user: widget.user),
                );
              }
              return Stack(clipBehavior: Clip.none, children: [
                if (point != null)
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _LocationPointers(point, profile, speed,
                          palette.surface, palette.surface3),
                    ),
                  ),
                if (_profileCard != null)
                  Positioned.fromRect(
                    key: const ValueKey('location-profile'),
                    rect: profile ?? (Offset.zero & profileSize),
                    child: Offstage(
                      offstage: profile == null || !viewport.overlaps(profile),
                      child: _profileCard,
                    ),
                  ),
                if (speed != null && speedCard != null)
                  Positioned.fromRect(rect: speed, child: speedCard),
              ]);
            },
          );
        }),
      ),
    );
  }

  Widget _speed(BuildContext context) {
    final palette = cl(context);
    final speedKmh = widget.speedKmh;
    return _card(
        palette,
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          CustomPaint(
              size: const Size(24, 20),
              painter: _SpeedGauge(
                progress: ((speedKmh ?? 0) / 200).clamp(0.0, 1.0),
                track: palette.surface3,
                fill: palette.gold,
              )),
          const SizedBox(width: 7),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text('${speedKmh?.round() ?? '—'} km/h',
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w700)),
            ),
          ),
        ]));
  }
}

class _LocationProfileCard extends StatelessWidget {
  const _LocationProfileCard({required this.user});

  final UserAccount user;

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    final cover = user.coverphoto;
    return _card(
        palette,
        Stack(children: [
          Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 58,
              child: ColoredBox(
                color: palette.surface3,
                child: cover != null && cover.isNotEmpty && cover != 'none'
                    ? CLNetworkImage(
                        src: cover, height: 58, placeholderHeight: 58)
                    : null,
              )),
          Positioned(
              top: 43,
              left: 9,
              child: DecoratedBox(
                decoration: BoxDecoration(
                    shape: BoxShape.circle, color: palette.surface),
                child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: CLAvatar(
                      id: user.id,
                      entityId: user.personalEntityId ?? user.id,
                      name: user.personalDisplayName,
                      src: user.profile == 'none' ? null : user.profile,
                      size: 37,
                    )),
              )),
          Positioned(
              top: 63,
              left: 57,
              right: 8,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(user.personalDisplayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w700)),
                  Text('@${user.username} (You)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: palette.text2)),
                ],
              )),
        ]));
  }
}

Widget _card(CLPalette palette, Widget child) => Material(
      color: palette.surface,
      elevation: 3,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: child,
    );

class _LocationPointers extends CustomPainter {
  const _LocationPointers(
      this.marker, this.profile, this.speed, this.surface, this.cover);

  final Offset marker;
  final Rect? profile;
  final Rect? speed;
  final Color surface;
  final Color cover;

  @override
  void paint(Canvas canvas, Size size) {
    final profileCard = profile;
    final speedCard = speed;
    if (profileCard != null) {
      _drawPointer(
          canvas, profileCard, marker.dy < profileCard.top ? cover : surface);
    }
    if (speedCard != null) _drawPointer(canvas, speedCard, surface);
  }

  void _drawPointer(Canvas canvas, Rect card, Color color) {
    if (card.width < 28 ||
        (marker.dy >= card.top && marker.dy <= card.bottom)) {
      return;
    }
    final edge = marker.dy < card.top ? card.top + 1 : card.bottom - 1;
    final base = Offset(marker.dx.clamp(card.left + 14, card.right - 14), edge);
    final direction = base - marker;
    if (direction.distance <= 10) return;
    final tip = marker + direction * (10 / direction.distance);
    final path = Path()
      ..moveTo(base.dx - 8, base.dy)
      ..lineTo(tip.dx, tip.dy)
      ..lineTo(base.dx + 8, base.dy)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_LocationPointers oldDelegate) =>
      marker != oldDelegate.marker ||
      profile != oldDelegate.profile ||
      speed != oldDelegate.speed ||
      surface != oldDelegate.surface ||
      cover != oldDelegate.cover;
}

class _SpeedGauge extends CustomPainter {
  const _SpeedGauge(
      {required this.progress, required this.track, required this.fill});
  final double progress;
  final Color track;
  final Color fill;

  @override
  void paint(Canvas canvas, Size size) {
    final arc = Rect.fromCenter(
        center: Offset(size.width / 2, 14), width: 19, height: 19);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round
      ..color = track;
    canvas.drawArc(arc, math.pi, math.pi, false, paint);
    if (progress > 0) {
      canvas.drawArc(
          arc, math.pi, math.pi * progress, false, paint..color = fill);
    }
  }

  @override
  bool shouldRepaint(_SpeedGauge oldDelegate) =>
      progress != oldDelegate.progress ||
      track != oldDelegate.track ||
      fill != oldDelegate.fill;
}
