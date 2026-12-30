import 'package:chatterloop_app/core/configs/mobile_map_feed.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/core/requests/event_api.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

const eventRose = Color(0xffd44774);

String eventMapLocation(CalendarEvent event) =>
    Uri(path: '/map', queryParameters: {
      'event': event.id,
      if (event.occurrenceKey case final slot?) 'occurrence': slot,
    }).toString();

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
      'canceled' => 'Canceled event',
      'ended' => 'Event ended',
      'live' => 'In progress',
      _ when item.isRescheduled => 'Rescheduled',
      _ when item.isRestricted => 'Private event',
      _ => 'Event',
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
                          Text(status,
                              style: TextStyle(
                                  fontSize: CLType.caption, color: p.text2)),
                          Text(item.title,
                              style: TextStyle(
                                  fontSize: CLType.title,
                                  color: p.text,
                                  fontWeight: FontWeight.w700)),
                        ])),
                  ]),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (start != null && end != null)
                        _information(context, Icons.schedule,
                            '${material.formatMediumDate(start)} · ${time(start)}–${time(end)}'),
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
                            if (item.conference?.slug case final String slug
                                when slug.isNotEmpty)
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
                              item.venue != null &&
                              mapAvailable)
                            TextButton(
                                style: secondaryButton,
                                onPressed: () =>
                                    context.go(eventMapLocation(item)),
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

  Widget _information(BuildContext context, IconData icon, String text) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 17, color: cl(context).text2),
          const SizedBox(width: 8),
          Expanded(
              child: Text(text, style: const TextStyle(fontSize: CLType.body))),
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

class EventMessageAnnouncement extends StatelessWidget {
  const EventMessageAnnouncement({
    super.key,
    required this.eventId,
    required this.hasSnapshot,
    required this.event,
  });

  final String eventId;
  final bool hasSnapshot;
  final CalendarEvent? event;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 310),
        child: hasSnapshot
            ? EventAnnouncementCard(event: event)
            : _LegacyEventMessageAnnouncement(
                key: ValueKey(eventId),
                eventId: eventId,
              ),
      );
}

class _LegacyEventMessageAnnouncement extends StatefulWidget {
  const _LegacyEventMessageAnnouncement({super.key, required this.eventId});

  final String eventId;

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
          return EventAnnouncementCard(event: snapshot.data);
        },
      );
}
