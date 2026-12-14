import 'dart:math' as math;

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/models/user_models/user_auth_model.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

const _markerBounds = Rect.fromLTRB(-10, -10, 10, 10);
const _profileBounds = Rect.fromLTWH(16, 14, 184, 106);
const _speedBounds = Rect.fromLTWH(-122, -54, 106, 40);

EdgeInsets mapFeedFollowInsets({
  required bool showProfile,
  required bool showSpeed,
}) {
  var bounds = _markerBounds;
  if (showProfile) bounds = bounds.expandToInclude(_profileBounds);
  if (showSpeed) bounds = bounds.expandToInclude(_speedBounds);
  // Camera padding moves the marker by half the difference between each
  // pair of opposing insets. Offset it by the center of the callout group.
  final center = bounds.center;
  return EdgeInsets.fromLTRB(
    math.max(0, -2 * center.dx),
    math.max(0, -2 * center.dy),
    math.max(0, 2 * center.dx),
    math.max(0, 2 * center.dy),
  );
}

double? mapFeedSpeedKmh(double metersPerSecond) =>
    metersPerSecond.isFinite && metersPerSecond >= 0
        ? metersPerSecond * 3.6
        : null;

double mapFeedFollowZoom(double? speedKmh) {
  if (speedKmh == null || !speedKmh.isFinite) return 17;
  const closestZoom = 18.0;
  const farthestZoom = 16.75;
  return closestZoom + (farthestZoom - closestZoom) * _speedProgress(speedKmh);
}

const mapFeedDefault3DTilt = 45.0;

double mapFeedFollowTilt(double? speedKmh) {
  const stationaryTilt = 30.0;
  const highwayTilt = 58.0;
  return stationaryTilt +
      (highwayTilt - stationaryTilt) * _speedProgress(speedKmh);
}

double _speedProgress(double? speedKmh) {
  const walkingSpeed = 5.0;
  const highwaySpeed = 105.0;
  if (speedKmh == null || !speedKmh.isFinite) return 0;
  return ((speedKmh - walkingSpeed) / (highwaySpeed - walkingSpeed))
      .clamp(0.0, 1.0);
}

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
    return ClipRect(
      child: IgnorePointer(
        child: LayoutBuilder(builder: (context, constraints) {
          final viewport = Offset.zero & constraints.biggest;
          return ValueListenableBuilder<Offset?>(
            valueListenable: widget.point,
            child: _speed(context),
            builder: (context, point, speedCard) {
              // These offsets are relative to the native map's projected point.
              // The viewport clips the cards as they pan past its edges.
              final profile = _profileBounds.shift(point ?? Offset.zero);
              if (widget.showProfile &&
                  point != null &&
                  viewport.overlaps(profile)) {
                _profileCard ??= RepaintBoundary(
                  child: _LocationProfileCard(user: widget.user),
                );
              }
              return Stack(clipBehavior: Clip.none, children: [
                if (_profileCard != null)
                  _callout(
                    context,
                    palette,
                    viewport,
                    point,
                    profile,
                    visible: widget.showProfile,
                    profile: true,
                    child: _profileCard!,
                  ),
                if (speedCard != null)
                  _callout(
                    context,
                    palette,
                    viewport,
                    point,
                    _speedBounds.shift(point ?? Offset.zero),
                    visible: widget.showSpeed,
                    profile: false,
                    child: speedCard,
                  ),
              ]);
            },
          );
        }),
      ),
    );
  }

  Widget _callout(BuildContext context, CLPalette palette, Rect viewport,
      Offset? point, Rect bounds,
      {required bool visible, required bool profile, required Widget child}) {
    return Positioned.fill(
      key: ValueKey(profile),
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: visible && point != null ? 1 : 0),
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 240),
        curve: Curves.easeInOut,
        child: child,
        builder: (context, opacity, card) => Offstage(
          offstage: point == null || opacity == 0,
          child: Opacity(
            opacity: opacity,
            child: Stack(clipBehavior: Clip.none, children: [
              if (point != null)
                Positioned.fill(
                  child: CustomPaint(
                    painter: _LocationPointers(
                        point,
                        profile ? bounds : null,
                        profile ? null : bounds,
                        palette.surface,
                        palette.surface3),
                  ),
                ),
              Positioned.fromRect(
                key: profile ? const ValueKey('location-profile') : null,
                rect: bounds,
                child:
                    Offstage(offstage: !viewport.overlaps(bounds), child: card),
              ),
            ]),
          ),
        ),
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
