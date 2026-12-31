import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/event_api.dart';
import 'package:chatterloop_app/core/reusables/widgets/event_announcement_card.dart'
    show eventRealmNameSpans;
import 'package:chatterloop_app/core/reusables/widgets/post/post_send.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_share.dart';
import 'package:chatterloop_app/core/ui/cl_alerts.dart';
import 'package:chatterloop_app/core/utils/endpoints.dart';
import 'package:chatterloop_app/views/calendar/event_activity_view.dart';
import 'package:chatterloop_app/views/calendar/event_form_view.dart';
import 'package:chatterloop_app/views/calendar/event_invites_view.dart';
import 'package:chatterloop_app/views/calendar/event_widgets.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_place_details.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

enum _ChangeScope { occurrence, series }

class EventDetailsScreen extends StatefulWidget {
  const EventDetailsScreen({
    super.key,
    required this.api,
    required this.eventId,
    this.occurrenceKey,
    this.viewerTimeZone,
    this.onBack,
    this.onMap,
    this.openNotifications = false,
  });

  final EventApi api;
  final String eventId;
  final String? occurrenceKey;
  final String? viewerTimeZone;
  final VoidCallback? onBack;
  final ValueChanged<CalendarEvent>? onMap;
  final bool openNotifications;

  @override
  State<EventDetailsScreen> createState() => _EventDetailsScreenState();
}

class _EventDetailsScreenState extends State<EventDetailsScreen> {
  late Future<CalendarEvent> _event = _load();
  late bool _showNotifications = widget.openNotifications;
  bool _working = false;
  String? _problem;
  String? _notice;

  Future<CalendarEvent> _load() =>
      widget.api.detail(widget.eventId, occurrenceKey: widget.occurrenceKey);

  void _refresh() => setState(() => _event = _load());

  Future<void> _run(Future<void> Function() action) async {
    if (_working) return;
    setState(() {
      _working = true;
      _problem = null;
      _notice = null;
    });
    try {
      await action();
      if (mounted) _refresh();
    } catch (error) {
      if (mounted) {
        setState(() {
          _problem = eventError(error, "Couldn't update this event.");
        });
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<_ChangeScope?> _scope(CalendarEvent event, {required bool cancel}) {
    final date = event.startsAt;
    if (!event.isRecurring || event.occurrenceKey == null) {
      return Future.value(_ChangeScope.series);
    }
    return showEventSheet<_ChangeScope>(
      context,
      cancel ? 'Cancel recurring event' : 'Edit recurring event',
      Builder(
          builder: (sheet) => EventSheetList(children: [
                EventRow(
                  title: 'This occurrence',
                  subtitle:
                      date == null ? null : '${eventDate(date.toLocal())} only',
                  onTap: () => Navigator.pop(sheet, _ChangeScope.occurrence),
                ),
                EventRow(
                  title: 'Entire series',
                  subtitle: cancel
                      ? 'Cancel all upcoming occurrences'
                      : 'Apply changes to the recurring series',
                  leading: const EventGlyph(icon: Icons.repeat),
                  onTap: () => Navigator.pop(sheet, _ChangeScope.series),
                ),
              ])),
    );
  }

  Future<void> _edit(CalendarEvent event) async {
    final scope = await _scope(event, cancel: false);
    if (scope == null || !mounted) return;
    await _run(() async {
      final occurrence = scope == _ChangeScope.occurrence;
      final series = await widget.api.seriesForEdit(event.id);
      if (!mounted) return;
      await Navigator.of(context).push<CalendarEvent>(MaterialPageRoute(
        builder: (_) => EventFormScreen(
          api: widget.api,
          identity: event.host,
          event: occurrence ? event : series,
          occurrenceKey: occurrence ? event.occurrenceKey : null,
          seriesTimeZone: series.timeZone,
          deviceTimeZone: widget.viewerTimeZone,
        ),
      ));
    });
  }

  Future<void> _cancel(CalendarEvent event) async {
    final scope = await _scope(event, cancel: true);
    if (scope == null || !mounted) return;
    final occurrence = scope == _ChangeScope.occurrence;
    final confirmed = await showEventSheet<bool>(
      context,
      occurrence ? 'Cancel this occurrence?' : 'Cancel event?',
      Builder(
          builder: (sheet) => EventSheetList(children: [
                Text(
                    occurrence
                        ? 'The other dates in the series will still go ahead.'
                        : event.isRecurring
                            ? 'All upcoming occurrences will be canceled.'
                            : '${event.title} will be marked canceled.',
                    style:
                        eventText(sheet, CLType.body, weight: FontWeight.w400)),
                Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      CLBtn(
                          label: 'Keep event',
                          variant: CLBtnVariant.ghost,
                          onPressed: () => Navigator.pop(sheet, false)),
                      CLBtn(
                          label: 'Cancel event',
                          variant: CLBtnVariant.danger,
                          onPressed: () => Navigator.pop(sheet, true)),
                    ],
                  ),
                ),
              ])),
    );
    if (confirmed != true || !mounted) return;
    await _run(() => widget.api.cancel(event.id,
        occurrenceKey: occurrence ? event.occurrenceKey : null));
  }

  Future<void> _invite(CalendarEvent event) async {
    final sent = await showInvitePeople(context, widget.api, event);
    if (mounted && sent == true) setState(() => _notice = 'Invitation sent.');
  }

  void _admin(CalendarEvent event, {bool requests = false}) {
    Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => EventInviteAdminScreen(
          api: widget.api, event: event, requests: requests),
    ));
  }

  void _openActivity(CalendarEvent event, {required bool notifications}) {
    Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => notifications
          ? EventNotificationsScreen(api: widget.api, event: event)
          : EventMembersScreen(api: widget.api, event: event),
    ));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<CalendarEvent>(
        future: _event,
        builder: (context, snapshot) {
          final event = snapshot.data;
          if (_showNotifications &&
              event != null &&
              event.canManage &&
              event.access != 'only_me') {
            void closeNotifications() =>
                setState(() => _showNotifications = false);
            return PopScope(
              canPop: false,
              onPopInvokedWithResult: (didPop, _) {
                if (!didPop) closeNotifications();
              },
              child: EventNotificationsScreen(
                  api: widget.api, event: event, onBack: closeNotifications),
            );
          }
          return _details(snapshot);
        },
      );

  Widget _details(AsyncSnapshot<CalendarEvent> snapshot) => CLScreen(
        backgroundColor: cl(context).bg,
        appBar: eventAppBar(context, 'Event details', onBack: widget.onBack),
        body: Builder(
          builder: (context) {
            if (snapshot.hasError) {
              return ListView(
                padding: eventGutter,
                children: [
                  EventStateMessage(
                      eventError(snapshot.error!, "Couldn't load this event."),
                      retry: _refresh),
                ],
              );
            }
            final event = snapshot.data;
            if (event == null) {
              return const Center(child: CircularProgressIndicator());
            }
            final refreshing = snapshot.connectionState != ConnectionState.done;
            return RefreshIndicator(
              onRefresh: () async {
                _refresh();
                try {
                  await _event;
                } catch (_) {
                  // The page renders the server failure.
                }
              },
              child: ListView(
                padding: eventGutter,
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  if (refreshing || _working)
                    const LinearProgressIndicator(minHeight: 2),
                  _overview(event, blocked: refreshing || _working),
                  if (_problem != null || _notice != null) ...[
                    const SizedBox(height: 10),
                    EventNotice(_problem ?? _notice!,
                        icon: _problem == null
                            ? Icons.check
                            : Icons.error_outline),
                  ],
                  if (event.canManage && event.access != 'only_me') ...[
                    const SizedBox(height: 10),
                    _management(event),
                  ] else if (!event.isOver && event.access != 'only_me') ...[
                    const SizedBox(height: 10),
                    _access(event),
                  ],
                  if ((event.joined || event.canManage) &&
                      event.access != 'only_me') ...[
                    const SizedBox(height: 10),
                    EventSection(children: [
                      EventRow(
                        title: 'Joined members',
                        leading: const EventGlyph(icon: Icons.people_outline),
                        onTap: () => _openActivity(event, notifications: false),
                      ),
                      if (!event.canManage) _shareRow(event),
                    ]),
                  ],
                  if (widget.onMap != null &&
                      !event.isRestricted &&
                      event.venue?.latitude != null &&
                      event.venue?.longitude != null) ...[
                    const SizedBox(height: 10),
                    EventSection(children: [
                      EventRow(
                        title: 'View on map',
                        subtitle: event.venue!.label.isEmpty
                            ? 'Dropped pin'
                            : event.venue!.label,
                        leading:
                            const EventGlyph(icon: Icons.location_on_outlined),
                        onTap: () => widget.onMap!(event),
                      )
                    ]),
                  ],
                  if ((event.joined || event.canManage) && !event.isOver) ...[
                    const SizedBox(height: 10),
                    const EventSection(children: [
                      EventInfo(Icons.notifications_outlined, 'Push reminder',
                          subtitle: '1 hour before the event'),
                    ]),
                  ],
                ],
              ),
            );
          },
        ),
      );

  Widget _overview(CalendarEvent event, {required bool blocked}) {
    final venue = event.venue;
    final date = event.startsAt;
    final zone = widget.viewerTimeZone;
    final local = date == null
        ? null
        : zone == null
            ? date.toLocal()
            : eventWallTime(date, zone);
    final original = date == null || event.timeZone.isEmpty
        ? null
        : eventWallTime(date, event.timeZone);
    final description = event.description;
    final hostingRealm = event.hostingRealm;
    final actions = _actions(event, blocked);
    final times = eventRange(event, zone: zone, includeDate: true);
    final sourceTime = original != null &&
        local != null &&
        (original.timeZoneOffset != local.timeZoneOffset ||
            eventDay(original) != eventDay(local));
    return EventSection(children: [
      MapItemHeading(
        icon: Icon(Icons.event, size: 20, color: eventRose(context)),
        iconBackground: eventRoseSurface(context),
        title: event.title,
        titleLines: 3,
        titleStyle: eventText(context, 20, weight: FontWeight.w700),
        details: [
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: [
              IntrinsicWidth(child: _status(event)),
              if (event.isRecurring)
                IntrinsicWidth(
                    child: CLBadge(
                        label: eventRepeat(
                            event.repeatFrequency, event.repeatWeekdays),
                        tone: CLBadgeTone.grey)),
            ],
          ),
        ],
      ),
      EventRow(
        title: event.host.name,
        subtitle: 'Hosted by · ${event.host.typeLabel}',
        leading: EventAvatar(event.host),
      ),
      if (hostingRealm != null)
        EventInfo(
          Icons.handshake_outlined,
          'Hosted with',
          subtitleContent: Text.rich(
            TextSpan(
                children:
                    eventRealmNameSpans(context, hostingRealm, compact: true)),
            style: eventText(context, CLType.caption,
                muted: true, weight: FontWeight.w400),
          ),
        ),
      EventInfo(
        Icons.lock_outline,
        'Event access',
        subtitle: switch (event.access) {
          'only_me' => 'Only me',
          'private' => 'Private',
          _ => 'Public',
        },
      ),
      Divider(height: 1, color: cl(context).border),
      if (times.isNotEmpty)
        EventInfo(Icons.schedule, times,
            subtitle: sourceTime
                ? '${eventRange(event, zone: event.timeZone)} ${eventZoneLabel(event.timeZone)} time'
                : null),
      if (event.isRestricted)
        const EventNotice(
            'The venue and meeting link are available after you join.',
            icon: Icons.lock_outline)
      else ...[
        if (venue != null)
          EventInfo(Icons.location_on_outlined,
              venue.label.isEmpty ? 'Venue' : venue.label,
              subtitle: [venue.address, venue.instructions]
                  .where((text) => text.isNotEmpty)
                  .join('\n')),
        if (event.meetingFormat == 'online' || event.meetingFormat == 'hybrid')
          EventInfo(Icons.videocam_outlined,
              event.meetingFormat == 'online' ? 'Online' : 'Hybrid',
              subtitle: event.conference?.name ??
                  (event.externalMeetingUrl == null
                      ? null
                      : 'External meeting link')),
      ],
      if (description?.trim().isNotEmpty == true) ...[
        Divider(height: 1, color: cl(context).border),
        Text('Description', style: eventText(context, CLType.sectionTitle)),
        Text(description!,
            style: eventText(context, CLType.body, weight: FontWeight.w400)),
      ],
      if (event.isOver)
        EventNotice(
            event.status == 'canceled'
                ? 'The organizer canceled this event.'
                : 'This event has ended.',
            icon: Icons.event_busy_outlined),
      if (actions.isNotEmpty) ...[
        Divider(height: 1, color: cl(context).border),
        MapItemActions(children: actions),
      ],
    ]);
  }

  CLBadge _status(CalendarEvent event) {
    final (label, tone) = switch (event.status) {
      'canceled' => ('Canceled', CLBadgeTone.gold),
      'ended' => ('Ended', CLBadgeTone.grey),
      'live' => ('In progress', CLBadgeTone.green),
      _ when event.isRescheduled => ('Rescheduled', CLBadgeTone.gold),
      _ when event.canManage && event.access != 'only_me' => (
          'Hosting',
          CLBadgeTone.pink
        ),
      _ when event.access == 'only_me' => ('Only me', CLBadgeTone.grey),
      _ => switch (event.attendance) {
          'joined' => ('Joined', CLBadgeTone.green),
          'invited' => ('Invitation', CLBadgeTone.gold),
          'request_pending' => ('Request pending', CLBadgeTone.gold),
          'invitation_declined' => ('Invitation declined', CLBadgeTone.grey),
          _ => (eventAccessLabel(event.access), CLBadgeTone.grey),
        },
    };
    return CLBadge(label: label, tone: tone);
  }

  List<Widget> _actions(CalendarEvent event, bool blocked) {
    Widget action(
      String label,
      VoidCallback tap, {
      IconData? icon,
      bool primary = true,
    }) =>
        EventDetailAction(
            label: label,
            icon: icon,
            primary: primary,
            onPressed: blocked ? null : tap);
    void participate(String value) =>
        _run(() => widget.api.participate(event.id, value));
    final invite = event.inviteId;
    if (event.isOver) {
      return [
        if (event.canLeave)
          action('Leave event', () => participate('leave'), primary: false),
      ];
    }
    return [
      if (event.canManage) ...[
        action('Edit event', () => _edit(event), icon: Icons.edit_outlined),
        action('Cancel event', () => _cancel(event), primary: false),
      ] else if (event.attendance == 'invited' && invite != null) ...[
        action('Accept invitation',
            () => _run(() => widget.api.decide(event.id, invite, 'accepted')),
            icon: Icons.check),
        action('Decline',
            () => _run(() => widget.api.decide(event.id, invite, 'declined')),
            primary: false),
      ] else if (event.attendance == 'request_pending')
        action('Withdraw request', () => participate('leave'), primary: false)
      else if (event.canJoin)
        action('Join event', () => participate('join'), icon: Icons.add)
      else if (event.canRequest)
        action('Request to join', () => participate('request'),
            icon: Icons.add),
      if (event.canLeave)
        action('Leave event', () => participate('leave'), primary: false),
    ];
  }

  Future<void> _shareEvent(CalendarEvent event) async {
    final choice = await showShareOptionsSheet(context);
    if (!mounted || choice == null) return;
    switch (choice) {
      case ShareChoice.toFeed:
        final shared = await showSharePostSheet(context, event: event);
        if (shared && mounted) {
          CLAlerts.show('Shared to your feed', type: CLAlertType.success);
        }
      case ShareChoice.inMessage:
        await showSendPostSheet(context, event: event);
      case ShareChoice.toMoment:
        await context.push('/moments/new', extra: event);
    }
  }

  Widget _shareRow(CalendarEvent event) => EventRow(
        title: 'Share event',
        leading: const EventGlyph(icon: Icons.share_outlined),
        onTap: () => _shareEvent(event),
      );

  Widget _management(CalendarEvent event) => EventSection(
        title: 'Manage event',
        children: [
          EventRow(
            title: 'Notifications',
            leading: const EventGlyph(icon: Icons.notifications_outlined),
            onTap: () => _openActivity(event, notifications: true),
          ),
          EventRow(
            title: 'Join requests',
            subtitle: 'Review and approve requests',
            leading: const EventGlyph(icon: Icons.people_outline),
            onTap: () => _admin(event, requests: true),
          ),
          EventRow(
            title: 'Invited people',
            leading: const EventGlyph(icon: Icons.mail_outline),
            onTap: () => _admin(event),
          ),
          if (!event.isOver) ...[
            EventRow(
              title: 'Invite people',
              subtitle: 'Send an event invitation',
              leading: const EventGlyph(icon: Icons.person_add_alt),
              onTap: () => _invite(event),
            ),
            ..._links(event),
          ],
          _shareRow(event),
        ],
      );

  Widget _access(CalendarEvent event) {
    final links = _links(event);
    return EventSection(
      title: 'Event access',
      children: [
        if (event.isRestricted)
          const EventNotice('Invitation or approval is required to join.',
              icon: Icons.lock_outline)
        else ...[
          ...links,
          if (links.isEmpty)
            EventNotice(
                event.joined
                    ? 'You’ve joined this event.'
                    : event.meetingFormat == 'online'
                        ? 'The meeting link is available to attendees.'
                        : 'Eligible people can join this event.',
                icon: Icons.people_outline),
        ],
      ],
    );
  }

  List<Widget> _links(CalendarEvent event) {
    if (event.isRestricted || event.isOver) return const [];
    final room = event.conference;
    final external = Uri.tryParse(event.externalMeetingUrl ?? '');
    return [
      if (room != null && room.slug.isNotEmpty)
        EventRow(
          title: 'Open conference',
          subtitle: 'Chatterloop lobby',
          leading: const EventGlyph(icon: Icons.videocam_outlined),
          onTap: () => openEventUrl(Uri.parse(Endpoints.origin)
              .replace(pathSegments: ['conference', room.slug])),
        ),
      if (external != null && external.hasAuthority)
        EventRow(
          title: 'Open meeting link',
          subtitle: external.host,
          leading: const EventGlyph(icon: Icons.link),
          onTap: () => openEventUrl(external),
        ),
    ];
  }
}
