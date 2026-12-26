import 'dart:math' as math;

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/profile_api.dart';
import 'package:chatterloop_app/models/user_models/user_auth_model.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

const _markerBounds = Rect.fromLTRB(-10, -10, 10, 10);
const _floatingPinHeight = 36.0;
const _floatingPinSize = Size(28, _floatingPinHeight);
const _pinHeadY = 13.0;
const _pinHeadLift = _floatingPinHeight - _pinHeadY;
const _floatingCardSpacing = 8.0;
const _profileBounds = Rect.fromLTWH(16, 14, 184, 106);
const _speedBounds = Rect.fromLTWH(-122, -54, 106, 40);

EdgeInsets mapFeedFollowInsets({
  required bool showProfile,
  required bool showSpeed,
  bool floatingPin = false,
}) {
  final spacing = floatingPin ? _floatingCardSpacing : 0.0;
  var bounds = _markerBounds;
  if (showProfile) {
    bounds = bounds.expandToInclude(_profileBounds.translate(spacing, 0));
  }
  if (showSpeed) {
    bounds = bounds.expandToInclude(_speedBounds.translate(-spacing, 0));
  }
  // Camera padding moves the marker by half the difference between each
  // pair of opposing insets. Offset it by the center of the callout group.
  final center = bounds.center;
  return EdgeInsets.fromLTRB(
    math.max(0, -2 * center.dx),
    math.max(0, -2 * center.dy) + (floatingPin ? 2 * _pinHeadLift : 0),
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

const mapFeedDefault3DTilt = 60.0;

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
    this.showFloatingPin = false,
    this.profileApi,
  });

  final ValueListenable<Offset?> point;
  final UserAccount user;
  final double? speedKmh;
  final bool showProfile;
  final bool showSpeed;
  final bool showFloatingPin;
  final ProfileApi? profileApi;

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
    if (before.entityId != after.entityId ||
        before.activeDisplayName != after.activeDisplayName ||
        before.activeUsername != after.activeUsername ||
        before.activeAvatarSrc != after.activeAvatarSrc ||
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
          final pin = widget.showFloatingPin;
          final spacing = pin ? _floatingCardSpacing : 0.0;
          return ValueListenableBuilder<Offset?>(
            valueListenable: widget.point,
            child: _speed(context),
            builder: (context, point, speedCard) {
              // The diagonal offsets share the center of the visible marker.
              final anchor = point == null || !pin
                  ? point
                  : point - const Offset(0, _pinHeadLift);
              final offset = anchor ?? Offset.zero;
              final profile = _profileBounds.shift(offset + Offset(spacing, 0));
              if (widget.showProfile &&
                  point != null &&
                  viewport.overlaps(profile)) {
                _profileCard ??= RepaintBoundary(
                  child: _LocationProfileCard(
                    key: ValueKey(widget.user.entityId), user: widget.user, profileApi: widget.profileApi,
                  ),
                );
              }
              return Stack(clipBehavior: Clip.none, children: [
                if (widget.showFloatingPin &&
                    point != null &&
                    viewport.contains(point))
                  Positioned(
                    left: point.dx - _floatingPinSize.width / 2,
                    top: point.dy - _floatingPinSize.height,
                    child: CustomPaint(
                      key: const ValueKey('floating-location-pin'),
                      size: _floatingPinSize,
                      painter: const _FloatingLocationPin(),
                    ),
                  ),
                if (_profileCard != null)
                  _callout(
                    context,
                    palette,
                    viewport,
                    anchor,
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
                    anchor,
                    _speedBounds.shift(offset - Offset(spacing, 0)),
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
                        palette.surface3,
                        tipDistance: widget.showFloatingPin ? 20 : 10),
                  ),
                ),
              Positioned.fromRect(
                key: ValueKey(profile ? 'location-profile' : 'location-speed'),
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

class _LocationProfileCard extends StatefulWidget {
  const _LocationProfileCard({super.key, required this.user, this.profileApi});

  final UserAccount user;
  final ProfileApi? profileApi;

  @override
  State<_LocationProfileCard> createState() => _LocationProfileCardState();
}

class _LocationProfileCardState extends State<_LocationProfileCard> {
  String? _realmCover;

  @override
  void initState() {
    super.initState();
    if (widget.user.isActingAsEntity) _loadRealmCover();
  }

  Future<void> _loadRealmCover() async {
    final profile = await (widget.profileApi ?? ProfileApi()).getRealmProfileRequest(widget.user.activeUsername);
    if (mounted && profile?.entityId == widget.user.entityId) {
      setState(() => _realmCover = profile?.coverPhoto);
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.user;
    final palette = cl(context);
    final cover = user.isActingAsEntity ? _realmCover : user.coverphoto;
    final name = user.isActingAsEntity ? user.activeEntity?.name : user.personalDisplayName;
    final displayName = name?.isNotEmpty == true ? name! : user.activeUsername;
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
                child: cover != null && cover.isNotEmpty && cover != 'none' && cover != 'N/A'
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
                      id: user.activeAvatarSeed,
                      entityId: user.entityId,
                      name: displayName,
                      src: user.activeAvatarSrc == 'N/A' ? null : user.activeAvatarSrc,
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
                  Text(displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w700)),
                  Text('${user.activeHandle} (You)',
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

class _FloatingLocationPin extends CustomPainter {
  const _FloatingLocationPin();

  static final _shape = Path()
    ..moveTo(14, 0)
    ..cubicTo(6.8, 0, 1, 5.8, 1, 13)
    ..cubicTo(1, 20.5, 6.5, 26.5, 12.5, 35.2)
    ..quadraticBezierTo(14, 36.8, 15.5, 35.2)
    ..cubicTo(21.5, 26.5, 27, 20.5, 27, 13)
    ..cubicTo(27, 5.8, 21.2, 0, 14, 0)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawShadow(_shape, Colors.black54, 4, false);
    canvas.drawPath(_shape, Paint()..color = const Color(0xff20bd7c));
    canvas.drawCircle(
        Offset(size.width / 2, _pinHeadY), 8, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_FloatingLocationPin oldDelegate) => false;
}

class _LocationPointers extends CustomPainter {
  const _LocationPointers(
      this.marker, this.profile, this.speed, this.surface, this.cover,
      {required this.tipDistance});

  final Offset marker;
  final Rect? profile;
  final Rect? speed;
  final Color surface;
  final Color cover;
  final double tipDistance;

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
    final y = marker.dy < card.top ? card.top + 1 : card.bottom - 1;
    final base = Offset(marker.dx.clamp(card.left + 14, card.right - 14), y);
    final direction = base - marker;
    if (direction.distance <= tipDistance) return;
    final tip = marker + direction * (tipDistance / direction.distance);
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
      cover != oldDelegate.cover ||
      tipDistance != oldDelegate.tipDistance;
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
