import 'package:chatterloop_app/core/configs/mobile_map_feed.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/core/requests/event_api.dart';
import 'package:chatterloop_app/core/routes/map_feed_navigation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

const eventRose = Color(0xffd44774);

List<Widget> _eventIdentityMarkers(BuildContext context, EventHost host,
    {bool compact = false}) {
  if (host.type == 'group') return const [];
  final muted = cl(context).text3;
  return [
    ...clEntityMarkers(context,
        isVerified: host.type != 'bot' && host.isVerified,
        isPage: host.type == 'page',
        isBot: host.type == 'bot',
        badgeSize: compact ? 11 : 13,
        kindSize: compact ? 11 : 13),
    if (host.type == 'community') ...[
      const SizedBox(width: 4),
      Icon(Icons.groups_outlined,
          semanticLabel: 'Community', size: compact ? 13 : 16, color: muted),
    ],
  ];
}

List<InlineSpan> eventRealmNameSpans(BuildContext context, EventHost realm,
    {bool compact = false}) {
  final markers = _eventIdentityMarkers(context, realm, compact: compact);
  return [
    TextSpan(
        text: realm.name, style: const TextStyle(fontWeight: FontWeight.w700)),
    if (markers.isNotEmpty)
      WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: markers,
        ),
      ),
  ];
}

class EventHostByline extends StatelessWidget {
  const EventHostByline(this.host, {super.key, this.compact = false});

  final EventHost? host;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final identity = host;
    if (identity == null || identity.name.isEmpty)
      return const SizedBox.shrink();
    final p = cl(context);
    final style = TextStyle(
      color: p.text2,
      fontSize: compact ? CLType.meta : CLType.caption,
    );
    return Row(
      children: [
        if (!compact) ...[
          Text('Hosted by', style: style),
          const SizedBox(width: 4),
        ],
        Flexible(
          child: Text(identity.name,
              maxLines: 1, overflow: TextOverflow.ellipsis, style: style),
        ),
        ..._eventIdentityMarkers(context, identity, compact: compact),
      ],
    );
  }
}

class EventAnnouncementCard extends StatelessWidget {
  const EventAnnouncementCard(
      {super.key,
      required this.event,
      this.onOpenPost,
      this.showActions = true});

  final CalendarEvent? event;
  final VoidCallback? onOpenPost;
  final bool showActions;

  @override
  Widget build(BuildContext context) {
    final item = event;
    if (item == null) return const EventAnnouncementStatus('Event unavailable');
    final p = cl(context);
    final status = switch (item.status) {
      'canceled' => 'Canceled',
      'ended' => 'Ended',
      'live' => 'In progress',
      _ when item.isRescheduled => 'Rescheduled',
      _ => null,
    };
    final material = MaterialLocalizations.of(context);
    final start = item.startsAt?.toLocal();
    final end = item.endsAt?.toLocal();
    final mapAvailable = supportsMobileMapFeed &&
        appStore.state.userAuth.user.canAccessMobileMap;
    final showLocation = !item.isOver && !item.isRestricted;
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(CLRadii.xs),
    );
    const buttonPadding = EdgeInsets.symmetric(horizontal: 14);
    final secondaryButton = TextButton.styleFrom(
      shape: buttonShape,
      padding: buttonPadding,
      backgroundColor: p.input,
      foregroundColor: p.text,
    );
    String time(DateTime value) =>
        material.formatTimeOfDay(TimeOfDay.fromDateTime(value));

    return ClipRRect(
      borderRadius: BorderRadius.circular(CLRadii.md),
      child: Material(
        color: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(CLRadii.md),
          side: BorderSide(color: p.border),
        ),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              ColoredBox(
                color: item.isOver
                    ? p.input
                    : Color.alphaBlend(
                        eventRose.withValues(alpha: .11), p.surface),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: item.isOver
                            ? p.surface
                            : eventRose.withValues(alpha: .15),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(Icons.event,
                          size: 20, color: item.isOver ? p.text2 : eventRose),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          Text(item.title,
                              style: TextStyle(
                                  fontSize: CLType.title,
                                  color: p.text,
                                  fontWeight: FontWeight.w700)),
                          EventHostByline(item.host),
                        ])),
                  ]),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (status != null || item.access == 'private')
                        Padding(
                          padding: const EdgeInsets.only(bottom: 5),
                          child: Wrap(
                            spacing: 5,
                            runSpacing: 5,
                            children: [
                              if (status != null)
                                CLBadge(label: status, tone: CLBadgeTone.grey),
                              if (item.access == 'private')
                                const CLBadge(
                                    label: 'Private', tone: CLBadgeTone.grey),
                            ],
                          ),
                        ),
                      if (start != null && end != null)
                        _information(context, Icons.schedule,
                            '${material.formatMediumDate(start)} · ${time(start)}–${time(end)}'),
                      if (item.hostingRealm case final realm?)
                        _hostingRealmInformation(context, realm),
                      if (item.isOver)
                        Text(
                            item.status == 'canceled'
                                ? 'The organizer canceled this event.'
                                : 'This event has ended.',
                            style: TextStyle(
                                fontSize: CLType.caption, color: p.text2))
                      else if (item.isRestricted)
                        _information(context, Icons.lock_outline,
                            'Venue and meeting link available after joining')
                      else if (item.venue case final venue?)
                        _information(context, Icons.place_outlined,
                            venue.label.isEmpty ? venue.address : venue.label),
                      if (showLocation && item.conference != null)
                        _information(context, Icons.videocam_outlined,
                            'Chatterloop Conference'),
                      if (showActions) const SizedBox(height: 4),
                      if (showActions)
                        Wrap(spacing: 8, runSpacing: 6, children: [
                          FilledButton(
                            style: FilledButton.styleFrom(
                                backgroundColor: p.brand,
                                shape: buttonShape,
                                padding: buttonPadding,
                                foregroundColor: Colors.white),
                            onPressed: () => context.push(item.location),
                            child: Text(!item.isOver && item.canRequest
                                ? 'Request to join'
                                : 'View event'),
                          ),
                          if (showLocation)
                            if (item.conference?.slug.trim()
                                case final String slug when slug.isNotEmpty)
                              TextButton(
                                  style: secondaryButton,
                                  onPressed: () => launchUrl(
                                      Uri(
                                          scheme: 'https',
                                          host: 'chatterloop.app',
                                          pathSegments: ['conference', slug]),
                                      mode: LaunchMode.externalApplication),
                                  child: const Text('Conference')),
                          if (showLocation &&
                              item.venue?.latitude != null &&
                              item.venue?.longitude != null &&
                              mapAvailable)
                            TextButton(
                                style: secondaryButton,
                                onPressed: () => openEventOnMap(context, item),
                                child: const Text('Map')),
                          if (onOpenPost != null)
                            TextButton(
                              style: secondaryButton,
                              onPressed: onOpenPost,
                              child: const Text('View post'),
                            ),
                        ]),
                    ]),
              ),
            ]),
      ),
    );
  }

  Widget _hostingRealmInformation(BuildContext context, EventHost realm) =>
      _information(context, Icons.handshake_outlined, 'Hosted with ',
          suffix: eventRealmNameSpans(context, realm));

  Widget _information(BuildContext context, IconData icon, String text,
          {List<InlineSpan>? suffix}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 17, color: cl(context).text2),
          const SizedBox(width: 8),
          Expanded(
            child: Text.rich(TextSpan(text: text, children: suffix),
                style: const TextStyle(fontSize: CLType.body)),
          ),
        ]),
      );
}

class EventAnnouncementStatus extends StatelessWidget {
  const EventAnnouncementStatus(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(
            color: cl(context).surface,
            borderRadius: BorderRadius.circular(CLRadii.md),
            border: Border.all(color: cl(context).border)),
        child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.event, color: eventRose, size: 18),
              const SizedBox(width: 8),
              Flexible(
                  child:
                      Text(label, style: TextStyle(color: cl(context).text2))),
            ])),
      );
}

class EventMessageQuote extends StatelessWidget {
  const EventMessageQuote(this.summary, {super.key, required this.alignEnd});

  final String summary;
  final bool alignEnd;

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5),
      child: Align(
        alignment: alignEnd ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 250),
          decoration: BoxDecoration(
            color: p.surface2,
            border: Border.all(color: p.border),
            borderRadius: BorderRadius.circular(CLRadii.sm),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              const Icon(Icons.event_note_outlined, color: eventRose, size: 18),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Event',
                        style:
                            TextStyle(fontSize: CLType.meta, color: p.text2)),
                    Text(summary,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: CLType.caption,
                            fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class EventMessageAnnouncement extends StatelessWidget {
  const EventMessageAnnouncement({
    super.key,
    required this.eventId,
    required this.hasSnapshot,
    required this.event,
    this.showActions = true,
  });

  final String eventId;
  final bool hasSnapshot;
  final CalendarEvent? event;
  final bool showActions;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 310),
        child: hasSnapshot
            ? EventAnnouncementCard(event: event, showActions: showActions)
            : _LegacyEventMessageAnnouncement(
                key: ValueKey(eventId),
                eventId: eventId,
                showActions: showActions,
              ),
      );
}

class _LegacyEventMessageAnnouncement extends StatefulWidget {
  const _LegacyEventMessageAnnouncement(
      {super.key, required this.eventId, required this.showActions});

  final String eventId;
  final bool showActions;

  @override
  State<_LegacyEventMessageAnnouncement> createState() =>
      _LegacyEventMessageAnnouncementState();
}

class _LegacyEventMessageAnnouncementState
    extends State<_LegacyEventMessageAnnouncement> {
  late final Future<CalendarEvent> _event =
      EventApi.open().then((api) => api.detail(widget.eventId));

  @override
  Widget build(BuildContext context) => FutureBuilder<CalendarEvent>(
        future: _event,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const EventAnnouncementStatus('Loading event…');
          }
          return EventAnnouncementCard(
              event: snapshot.data, showActions: widget.showActions);
        },
      );
}
