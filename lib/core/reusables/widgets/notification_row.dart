// One notification row - Flutter counterpart of webapp's NotificationRow.
//
// Two sizes, both from the mockup: `preview` is the compact row inside a
// section card on the Notifications screen; `detail` is the larger bordered
// row in a section's "See all" list, which also carries the type badge on the
// avatar. Unread rows sit on a brand tint in both.

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/utils/date_words.dart';
import 'package:chatterloop_app/core/utils/notification_actions.dart';
import 'package:chatterloop_app/models/notifications_models/notifications_v2_model.dart';
import 'package:chatterloop_app/views/calendar/event_widgets.dart'
    show EventGlyph;
import 'package:flutter/material.dart';

/// type -> the small badge glyph on the avatar (detail rows only).
({IconData icon, Color Function(CLPalette) color}) _typeBadge(String type) {
  return switch (type) {
    "post_reaction" => (icon: Icons.favorite, color: (p) => p.pink),
    "post_comment" => (icon: Icons.mode_comment, color: (p) => p.green),
    "tag_notification" => (icon: Icons.alternate_email, color: (p) => p.gold),
    "shared_post_notification" => (icon: Icons.cached, color: (p) => p.brand),
    "contact_request" => (icon: Icons.person_add, color: (p) => p.brand),
    "follow" => (icon: Icons.person_add, color: (p) => p.green),
    // A follow of a private profile, awaiting approval - distinct glyph from
    // a plain "follow", which is already established.
    "follow_request" => (icon: Icons.lock_person, color: (p) => p.brand),
    "info_contact_accept" => (icon: Icons.how_to_reg, color: (p) => p.green),
    "info_contact_decline" => (icon: Icons.close, color: (p) => p.text3),
    "poke" => (icon: Icons.touch_app, color: (p) => p.gold),
    "realm_invite" => (icon: Icons.group_add, color: (p) => p.brand),
    _ => (icon: Icons.notifications, color: (p) => p.text3),
  };
}

DateTime? _parseNotificationAt(NotificationV2 n) {
  // 1) Direct ISO support (if backend ever sends it)
  final iso = DateTime.tryParse(n.date);
  if (iso != null) return iso;

  // 2) Parse MM/DD/YYYY + optional h:mm AM/PM
  final dateParts = n.date.split('/');
  if (dateParts.length != 3) return null;

  final month = int.tryParse(dateParts[0]);
  final day = int.tryParse(dateParts[1]);
  final year = int.tryParse(dateParts[2]);
  if (month == null || day == null || year == null) return null;

  var hour = 0;
  var minute = 0;

  final rawTime = n.time?.trim();
  if (rawTime != null && rawTime.isNotEmpty) {
    final m =
        RegExp(r'^(\d{1,2}):(\d{2})(?:\s*([AaPp][Mm]))?$').firstMatch(rawTime);
    if (m != null) {
      hour = int.tryParse(m.group(1)!) ?? 0;
      minute = int.tryParse(m.group(2)!) ?? 0;
      final ampm = m.group(3)?.toLowerCase();

      if (ampm == 'pm' && hour < 12) hour += 12;
      if (ampm == 'am' && hour == 12) hour = 0;
    }
  }

  return DateTime(year, month, day, hour, minute);
}

class CLNotificationRow extends StatelessWidget {
  final NotificationV2 notification;

  /// Larger row with the type badge and a border, for the See-all list.
  final bool detail;

  /// An accept/decline for THIS row is in flight.
  final bool busy;
  final ValueChanged<NotificationV2> onAccept;
  final ValueChanged<NotificationV2> onDecline;

  /// Runs a server-driven action. Absent = fall back to onAccept/onDecline.
  final void Function(NotificationV2, NotificationAction)? onAction;

  /// Row tap - only called when the server gave this platform a destination.
  final ValueChanged<NotificationV2>? onOpen;

  const CLNotificationRow({
    super.key,
    required this.notification,
    this.detail = false,
    required this.busy,
    required this.onAccept,
    required this.onDecline,
    this.onAction,
    this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    final n = notification;
    final badge = _typeBadge(n.type);

    // Bold sender name + the stored sentence. The details text starts with the
    // sender's @handle ("@maria reacted ..."), so strip it when there's a real
    // display name to show instead - graceful fallback otherwise.
    final isEventAnnouncement = n.type == 'event_post_created';
    final senderName = isEventAnnouncement
        ? (n.headline.trim().isEmpty ? 'New event' : n.headline.trim())
        : (n.fromUser?.displayName.isNotEmpty == true)
            ? n.fromUser!.displayName
            : n.headline;
    var details = n.details;
    final handle = n.fromUser?.handle;
    if (handle != null && handle.isNotEmpty) {
      details = details.replaceFirst(
          RegExp('^@$handle\\s+', caseSensitive: false), "");
    }
    // Narrowed to what this build can actually carry out - see
    // isRunnableAction. Platform filtering already happened at parse time.
    final serverActions = onAction == null
        ? const <NotificationAction>[]
        : n.actions.where(isRunnableAction).toList();

    final parsedAt = _parseNotificationAt(n);
    final timeLabel = parsedAt != null
        ? timeSince(
            parsedAt) // or timeSinceShort(parsedAt) if you want shorter labels
        : ((n.time != null && n.time!.isNotEmpty)
            ? "${n.date} · ${n.time}"
            : n.date);

    final avatarSize = detail ? 44.0 : 38.0;

    // Tappable ONLY when the server gave this platform a destination. A row
    // that lights up and then goes nowhere is worse than one that never
    // responded.
    final destination = n.redirect;
    final isTappable = destination != null && onOpen != null;

    final radius = BorderRadius.circular(detail ? CLRadii.md : CLRadii.sm);
    final background = n.isRead ? p.surface : p.brandSoft;
    // Only the detail rows carry a border; BorderSide.none keeps ONE shape
    // description for both cases, which Material needs (it accepts `shape` or
    // `borderRadius`, never both).
    final borderSide = detail
        ? BorderSide(color: n.isRead ? p.border : Colors.transparent)
        : BorderSide.none;

    // The background is NOT painted here any more when the row is tappable -
    // the Material below paints it instead. It used to be a Container colour
    // sitting inside the Material, which meant the ink splash rendered
    // underneath an opaque box and was never visible: the row responded to
    // taps and looked completely dead doing it.
    final content = Padding(
      padding: EdgeInsets.all(detail ? 10 : 9),
      child: Row(
        // Top-aligned, matching the web notification row. A notification's
        // text runs to two or three lines while the avatar is one fixed
        // square, so centring floated the avatar down beside the middle of
        // the sentence instead of sitting beside its first line.
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: avatarSize,
            height: avatarSize,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                if (n.type.startsWith('event_') || n.redirect?.type == 'event')
                  EventGlyph(size: avatarSize)
                else
                  CLAvatar(
                    id: n.fromUser?.entityId ?? n.fromUserID,
                    // Presence only on the COMPACT row. The detail row puts the
                    // notification's type badge at right:-3/bottom:-3 below,
                    // which is exactly where the presence marker sits - two
                    // things in one corner, the badge drawn over the dot. The
                    // badge is the more useful of the two here: a notification
                    // is about something that already happened, so what kind of
                    // event it was beats whether the sender is online now.
                    //
                    // `fromUserID` is deliberately NOT a fallback: it is an
                    // account id on older rows, and presence is keyed by entity
                    // id, so passing it would not light the dot - it would only
                    // look like it should.
                    entityId: detail ? null : n.fromUser?.entityId,
                    name: senderName,
                    src: n.fromUser?.profile,
                    // So a platform bot reads as the platform rather than as a
                    // person with the initials "CM".
                    kind: n.fromUser?.type,
                    size: avatarSize,
                  ),
                if (detail &&
                    !n.type.startsWith('event_') &&
                    n.redirect?.type != 'event')
                  Positioned(
                    right: -3,
                    bottom: -3,
                    child: Container(
                      width: 20,
                      height: 20,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: p.surface,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.10),
                            blurRadius: 3,
                            offset: const Offset(0, 1),
                          ),
                        ],
                      ),
                      child: Icon(badge.icon, size: 13, color: badge.color(p)),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text.rich(
                  TextSpan(children: [
                    TextSpan(
                      text: senderName,
                      style:
                          TextStyle(fontWeight: FontWeight.w700, color: p.text),
                    ),
                    // Verified check beside the NAME, matching the webapp.
                    // `is_verified` on a notification sender means "show a
                    // check" - the server maps it from is_badged for a user
                    // and is_verified for a realm. An Account's own
                    // is_verified is the email-confirmation gate, unrelated.
                    if (!isEventAnnouncement && n.fromUser?.isVerified == true)
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 3, right: 1),
                          child: Icon(Icons.verified, size: 13, color: p.brand),
                        ),
                      ),
                    // Realm kind markers sit beside any verification badge.
                    if (!isEventAnnouncement && n.fromUser?.type == 'realm')
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 3, right: 1),
                          child: Icon(
                            n.fromUser?.realmType == 'community'
                                ? Icons.groups_outlined
                                : Icons.flag_outlined,
                            size:
                                n.fromUser?.realmType == 'community' ? 17 : 13,
                            color: p.text3,
                          ),
                        ),
                      ),
                    if (!isEventAnnouncement && n.fromUser?.type == 'bot')
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Padding(
                          padding: const EdgeInsets.only(left: 3, right: 1),
                          child:
                              Icon(Icons.smart_toy, size: 13, color: p.text3),
                        ),
                      ),
                    if (details.isNotEmpty)
                      TextSpan(
                        text: " $details",
                        style: TextStyle(color: p.text2),
                      ),
                  ]),
                  style: TextStyle(fontSize: detail ? 13.5 : 13, height: 1.35),
                ),
                const SizedBox(height: 2),
                Text(
                  timeLabel,
                  style: TextStyle(fontSize: CLType.meta, color: p.text3),
                ),
              ],
            ),
          ),
          // Server-driven buttons, already filtered to this platform at parse
          // time and narrowed here to the kinds this build can carry out. An
          // unrunnable entry renders nothing rather than a button that does
          // nothing - which is what keeps a shipped app safe when the server
          // starts sending a kind it has never heard of.
          if (serverActions.isNotEmpty) ...[
            const SizedBox(width: 8),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < serverActions.length; i++) ...[
                  if (i > 0) const SizedBox(height: 6),
                  CLMiniBtn(
                    label: serverActions[i].name,
                    // `style` is a hint; anything unrecognised takes the
                    // neutral outline rather than guessing at emphasis.
                    variant: serverActions[i].style == 'primary'
                        ? CLBtnVariant.primary
                        : CLBtnVariant.outline,
                    onPressed:
                        busy ? null : () => onAction!(n, serverActions[i]),
                  ),
                ],
              ],
            ),
          ]
          // LEGACY fallback: an older server sends no `actions`, so the
          // hardcoded pair stays until that server is everywhere. Delete this
          // branch once it is.
          else if (n.isActionable) ...[
            const SizedBox(width: 8),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CLMiniBtn(
                  label: "Confirm",
                  onPressed: busy ? null : () => onAccept(n),
                ),
                const SizedBox(height: 6),
                CLMiniBtn(
                  label: "Decline",
                  variant: CLBtnVariant.outline,
                  onPressed: busy ? null : () => onDecline(n),
                ),
              ],
            ),
          ],
        ],
      ),
    );

    if (!isTappable) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: radius,
          border: Border.fromBorderSide(borderSide),
        ),
        child: content,
      );
    }

    return _PressableRow(
      background: background,
      pressedOverlay: p.brand,
      radius: radius,
      borderSide: borderSide,
      onTap: () => onOpen!(n),
      child: content,
    );
  }
}

/// A row that visibly changes colour while it is being pressed.
///
/// An InkWell alone was not enough. Its splash is an ANIMATION, and the tap
/// here navigates immediately - so the ripple is torn down with the screen
/// about a frame after it starts and a click reads as no feedback at all. The
/// highlight it draws on press-down has the same problem in reverse: on a quick
/// tap it fades in and out too fast to see.
///
/// So the press state is held explicitly and the background is blended, which
/// is instant, does not depend on any animation completing, and survives right
/// up to the moment the route changes. The InkWell stays for the ripple on top
/// of it - together they cover a tap, a hold, and a drag-off cancel.
class _PressableRow extends StatefulWidget {
  final Color background;

  /// Blended OVER [background] while pressed, rather than replacing it, so the
  /// unread rows keep reading as unread while they are held.
  final Color pressedOverlay;
  final BorderRadius radius;
  final BorderSide borderSide;
  final VoidCallback onTap;
  final Widget child;

  const _PressableRow({
    required this.background,
    required this.pressedOverlay,
    required this.radius,
    required this.borderSide,
    required this.onTap,
    required this.child,
  });

  @override
  State<_PressableRow> createState() => _PressableRowState();
}

class _PressableRowState extends State<_PressableRow> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final colour = _pressed
        ? Color.alphaBlend(
            widget.pressedOverlay.withValues(alpha: 0.16), widget.background)
        : widget.background;

    return Material(
      // Animated so releasing fades back rather than snapping - fast enough
      // that the press itself still reads as immediate.
      animationDuration: const Duration(milliseconds: 120),
      color: colour,
      shape: RoundedRectangleBorder(
          borderRadius: widget.radius, side: widget.borderSide),
      // Without this the splash paints past the rounded corners into the square
      // bounds of the box.
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap,
        onTapDown: (_) => _setPressed(true),
        onTapUp: (_) => _setPressed(false),
        onTapCancel: () => _setPressed(false),
        // Long-press is not an action here, but declaring it is what keeps the
        // pressed state up for the whole hold instead of the gesture arena
        // cancelling the tap partway through.
        onLongPress: widget.onTap,
        highlightColor: Colors.transparent, // the blended colour above IS this
        splashColor: widget.pressedOverlay.withValues(alpha: 0.14),
        child: widget.child,
      ),
    );
  }
}

/// Several notifications of the same action on the same thing, as one row -
/// "Maya, Leo and 3 others reacted to your post" - that expands to the
/// notifications themselves. In Connections, one person's requests, accepts
/// and approvals: "Juan sent you a contact request and accepted your request".
/// Counterpart of the webapp's GroupedNotificationRow.
///
/// The server decides what groups (notificationgroups.js). The group's own row
/// NEVER carries buttons: each stays on the member it belongs to, answered
/// there once expanded - two contact requests from one person are two
/// Confirms, each for its own connection. So a group holding something to
/// answer says so, and its row opens the group rather than leaving the screen.
class CLGroupedNotificationRow extends StatelessWidget {
  final NotificationGroup group;
  final bool detail;
  final bool expanded;
  final ValueChanged<String> onToggle;

  /// Whether a member's accept/decline is in flight - keyed per member, as on
  /// the plain rows.
  final bool Function(NotificationV2) busy;
  final ValueChanged<NotificationV2> onAccept;
  final ValueChanged<NotificationV2> onDecline;
  final void Function(NotificationV2, NotificationAction)? onAction;
  final ValueChanged<NotificationV2>? onOpen;

  const CLGroupedNotificationRow({
    super.key,
    required this.group,
    this.detail = false,
    required this.expanded,
    required this.onToggle,
    required this.busy,
    required this.onAccept,
    required this.onDecline,
    this.onAction,
    this.onOpen,
  });

  static String _nameOf(NotificationV2 n) =>
      (n.fromUser?.displayName.isNotEmpty == true)
          ? n.fromUser!.displayName
          : (n.headline.isNotEmpty ? n.headline : "Someone");

  /// The distinct people in the group, newest first.
  List<NotificationV2> get _actors {
    final seen = <String>{};
    final actors = <NotificationV2>[];
    for (final n in group.items) {
      final id = n.fromUser?.entityId ?? n.fromUserID;
      if (seen.add(id)) actors.add(n);
    }
    return actors;
  }

  /// Members still waiting on an answer - the test the member rows use to
  /// show buttons, plus the open flag that answering flips locally.
  int get _toAnswer => group.items
      .where((n) =>
          n.referenceStatus != true &&
          (n.actions.any(isRunnableAction) || n.isActionable))
      .length;

  /// Where the group's own row goes when every member goes to the same place
  /// - a post, whatever comment each one scrolls to. Reactions on a post open
  /// the post; follows open different profiles, so that row only expands.
  NotificationV2? get _sharedDestination {
    String? base(NotificationV2 n) {
      final route = n.redirect?.route;
      if (route == null || route.isEmpty) return null;
      return route.split('?').first.split('#').first;
    }

    final first = base(group.items.first);
    if (first == null) return null;
    return group.items.every((n) => base(n) == first)
        ? group.items.first
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    final actors = _actors;
    final shown =
        actors.take(group.actorCount >= 3 ? 2 : group.actorCount).toList();
    final others =
        (group.actorCount - shown.length).clamp(0, group.actorCount).toInt();
    final toAnswer = _toAnswer;
    // Something inside to answer: the row opens the group, where the buttons
    // are, instead of going somewhere without them.
    final destination =
        onOpen == null || toAnswer > 0 ? null : _sharedDestination;
    final unread = group.unread > 0;
    final latest = group.items.first;
    final parsedAt = _parseNotificationAt(latest);
    final timeLabel = parsedAt != null ? timeSince(parsedAt) : latest.date;
    final avatarSize = detail ? 44.0 : 38.0;

    final bold = TextStyle(fontWeight: FontWeight.w700, color: p.text);
    final spans = <InlineSpan>[];
    for (var i = 0; i < shown.length; i++) {
      if (i > 0) {
        spans.add(TextSpan(
            text: i == shown.length - 1 && others == 0 ? " and " : ", "));
      }
      spans.add(TextSpan(text: _nameOf(shown[i]), style: bold));
    }
    if (others > 0) {
      spans.add(const TextSpan(text: " and "));
      spans.add(TextSpan(
          text: "$others ${others == 1 ? 'other' : 'others'}", style: bold));
    }
    spans.add(TextSpan(
        text: " ${group.action ?? ''}", style: TextStyle(color: p.text2)));

    // Two faces, the second tucked behind the first.
    final faces = SizedBox(
      width: avatarSize + (actors.length > 1 ? 12 : 0),
      height: avatarSize,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (actors.length > 1)
            Positioned(
              left: 12,
              top: 0,
              child: CLAvatar(
                id: actors[1].fromUser?.entityId ?? actors[1].fromUserID,
                name: _nameOf(actors[1]),
                src: actors[1].fromUser?.profile,
                kind: actors[1].fromUser?.type,
                size: avatarSize - 8,
              ),
            ),
          Positioned(
            left: 0,
            top: actors.length > 1 ? 6 : 0,
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: actors.length > 1
                    ? Border.all(color: p.surface, width: 2)
                    : null,
              ),
              child: CLAvatar(
                id: actors.first.fromUser?.entityId ?? actors.first.fromUserID,
                name: _nameOf(actors.first),
                src: actors.first.fromUser?.profile,
                kind: actors.first.fromUser?.type,
                size: actors.length > 1 ? avatarSize - 6 : avatarSize,
              ),
            ),
          ),
        ],
      ),
    );

    final toggle = Semantics(
      button: true,
      expanded: expanded,
      label: expanded ? "Collapse" : "Show all ${group.count}",
      child: InkWell(
        onTap: () => onToggle(group.key),
        borderRadius: BorderRadius.circular(CLRadii.pill),
        child: Container(
          height: 28,
          padding: const EdgeInsets.only(left: 9, right: 4),
          decoration: BoxDecoration(
            color: p.surface,
            border: Border.all(color: p.border),
            borderRadius: BorderRadius.circular(CLRadii.pill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text("${group.count}",
                  style: TextStyle(
                      fontSize: CLType.meta,
                      fontWeight: FontWeight.w700,
                      color: p.text2)),
              AnimatedRotation(
                turns: expanded ? 0.5 : 0,
                duration: const Duration(milliseconds: 200),
                child: Icon(Icons.expand_more, size: 18, color: p.text2),
              ),
            ],
          ),
        ),
      ),
    );

    final header = Padding(
      padding: EdgeInsets.all(detail ? 10 : 9),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          faces,
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text.rich(TextSpan(children: spans),
                    style: TextStyle(
                        fontSize: detail ? 13.5 : 13,
                        height: 1.35,
                        color: p.text2)),
                const SizedBox(height: 2),
                Text.rich(
                  TextSpan(children: [
                    TextSpan(
                        text: group.actorCount < group.count
                            ? "$timeLabel · ${group.count} notifications"
                            : timeLabel),
                    if (toAnswer > 0)
                      TextSpan(
                        text: " · $toAnswer to answer",
                        style: TextStyle(
                            color: p.brand, fontWeight: FontWeight.w600),
                      ),
                  ]),
                  style: TextStyle(fontSize: CLType.meta, color: p.text3),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Padding(padding: const EdgeInsets.only(top: 4), child: toggle),
        ],
      ),
    );

    final radius = BorderRadius.circular(detail ? CLRadii.md : CLRadii.sm);
    final background = unread ? p.brandSoft : p.surface;
    final borderSide = detail
        ? BorderSide(color: unread ? Colors.transparent : p.border)
        : BorderSide.none;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _PressableRow(
          background: background,
          pressedOverlay: p.brand,
          radius: radius,
          borderSide: borderSide,
          onTap: destination != null
              ? () => onOpen!(destination)
              : () => onToggle(group.key),
          child: header,
        ),
        _Expandable(
          expanded: expanded,
          child: Container(
            margin: const EdgeInsets.only(left: 22, top: 4, bottom: 2),
            padding: const EdgeInsets.only(left: 10),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: p.border, width: 2)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (var i = 0; i < group.items.length; i++) ...[
                  if (i > 0) const SizedBox(height: 4),
                  CLNotificationRow(
                    notification: group.items[i],
                    busy: busy(group.items[i]),
                    onAccept: onAccept,
                    onDecline: onDecline,
                    onAction: onAction,
                    onOpen: onOpen,
                  ),
                ],
                if (group.count > group.items.length)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(9, 4, 9, 6),
                    child: Text(
                      "and ${group.count - group.items.length} earlier",
                      style: TextStyle(fontSize: CLType.meta, color: p.text3),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Opens and closes its child by height, and keeps the child while it closes
/// - a group collapsing shows its rows going away, not an emptied box
/// shrinking.
class _Expandable extends StatefulWidget {
  final bool expanded;
  final Widget child;

  const _Expandable({required this.expanded, required this.child});

  @override
  State<_Expandable> createState() => _ExpandableState();
}

class _ExpandableState extends State<_Expandable>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    value: widget.expanded ? 1 : 0,
  );
  late final Animation<double> _curve = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic);

  @override
  void didUpdateWidget(covariant _Expandable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.expanded != oldWidget.expanded) {
      widget.expanded ? _controller.forward() : _controller.reverse();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) => _controller.isDismissed
          ? const SizedBox.shrink()
          : SizeTransition(
              sizeFactor: _curve,
              alignment: Alignment.topCenter,
              child: FadeTransition(opacity: _curve, child: child),
            ),
      child: widget.child,
    );
  }
}

class CLNotificationRowSkeleton extends StatelessWidget {
  final bool detail;

  const CLNotificationRowSkeleton({super.key, this.detail = false});

  @override
  Widget build(BuildContext context) {
    final size = detail ? 44.0 : 38.0;
    return Padding(
      padding: EdgeInsets.all(detail ? 10 : 9),
      child: Row(
        // Same alignment as the real row above - a loader that lays out
        // differently than what replaces it makes the list jump on load.
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CLSkeleton(
              width: size,
              height: size,
              borderRadius: BorderRadius.circular(size / 2)),
          const SizedBox(width: 10),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                CLSkeleton(width: double.infinity, height: 11),
                SizedBox(height: 7),
                CLSkeleton(width: 90, height: 10),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
