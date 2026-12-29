import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/event_api.dart';
import 'package:chatterloop_app/views/calendar/event_details_view.dart';
import 'package:chatterloop_app/views/calendar/event_form_view.dart';
import 'package:chatterloop_app/views/calendar/event_widgets.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

enum CalendarViewMode {
  month('Month'),
  week('Week'),
  agenda('Agenda');

  const CalendarViewMode(this.label);
  final String label;
}

class CalendarScreen extends StatefulWidget {
  const CalendarScreen({
    super.key,
    required this.api,
    required this.identity,
    this.now = DateTime.now,
    this.viewerTimeZone,
    this.initialView = CalendarViewMode.month,
    this.initialScope = CalendarScope.all,
    this.onBack,
    this.onOpen,
  });

  final EventApi api;
  final EventHost identity;
  final DateTime Function() now;
  final String? viewerTimeZone;
  final CalendarViewMode initialView;
  final CalendarScope initialScope;
  final VoidCallback? onBack;
  final Future<void> Function(CalendarEvent event)? onOpen;

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  late DateTime _selected = _today;
  late CalendarViewMode _mode = widget.initialView;
  late CalendarScope _scope = widget.initialScope;
  late Future<List<CalendarEvent>> _events = _load();
  DateTime get _today => eventDay(_local(widget.now()));

  DateTime _local(DateTime time) => widget.viewerTimeZone == null
      ? time.toLocal()
      : eventWallTime(time, widget.viewerTimeZone!);

  DateTime _weekStart(DateTime date) =>
      eventDayOffset(date, -(date.weekday % 7));

  (DateTime start, DateTime end) get _bounds {
    if (_mode == CalendarViewMode.week) {
      final start = _weekStart(_selected);
      return (start, eventDayOffset(start, 7));
    }
    final first = DateTime(_selected.year, _selected.month);
    final after = DateTime(_selected.year, _selected.month + 1);
    if (_mode == CalendarViewMode.agenda) return (first, after);
    final start = _weekStart(first);
    final last = _weekStart(eventDayOffset(after, -1));
    return (start, eventDayOffset(last, 7));
  }

  Future<List<CalendarEvent>> _load() {
    final (start, end) = _bounds;
    final zone = widget.viewerTimeZone;
    return widget.api.calendar(
      zone == null ? start : eventWallDate(start, zone),
      zone == null ? end : eventWallDate(end, zone),
      scope: _scope,
    );
  }

  void _reload() => setState(() => _events = _load());

  void _pick(DateTime day) {
    final previous = _bounds;
    setState(() {
      _selected = day;
      if (_bounds != previous) _events = _load();
    });
  }

  void _move(int delta) {
    if (_mode == CalendarViewMode.week) {
      _pick(eventDayOffset(_selected, delta * 7));
      return;
    }
    final target = DateTime(_selected.year, _selected.month + delta);
    final days = DateTime(target.year, target.month + 1, 0).day;
    _pick(DateTime(target.year, target.month, _selected.day.clamp(1, days)));
  }

  Future<void> _newEvent() async {
    final result = await Navigator.of(context).push<CalendarEvent>(
      MaterialPageRoute(
        builder: (_) => EventFormScreen(
          api: widget.api,
          identity: widget.identity,
          initialDay: _selected,
          now: widget.now,
          deviceTimeZone: widget.viewerTimeZone,
        ),
      ),
    );
    if (!mounted || result == null) return;
    if (result.startsAt case final starts?) _pick(eventDay(_local(starts)));
    await _open(result);
  }

  Future<void> _open(CalendarEvent event) async {
    final open = widget.onOpen;
    if (open != null) {
      await open(event);
    } else {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => EventDetailsScreen(
              api: widget.api,
              eventId: event.id,
              occurrenceKey: event.occurrenceKey,
              viewerTimeZone: widget.viewerTimeZone),
        ),
      );
    }
    if (mounted) _reload();
  }

  List<CalendarEvent> _onDate(DateTime day, List<CalendarEvent> events) {
    final zone = widget.viewerTimeZone;
    final next = eventDayOffset(day, 1);
    final start = zone == null ? day : eventWallDate(day, zone);
    final end = zone == null ? next : eventWallDate(next, zone);
    return events.where((event) {
      final starts = event.startsAt;
      final ends = event.endsAt;
      if (starts == null) return false;
      final local = _local(starts);
      if (ends == null) return eventDay(local) == day;
      return starts.isBefore(end) && ends.isAfter(start);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    return CLScreen(
      backgroundColor: p.bg,
      appBar: eventAppBar(context, 'Calendar',
          onBack: widget.onBack,
          action: FutureBuilder<List<CalendarEvent>>(
            future: _events,
            builder: (context, snapshot) => Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                if (snapshot.hasData)
                  CLBtn(
                    label: 'New event',
                    iconL: Icons.add,
                    size: CLBtnSize.sm,
                    onPressed: _newEvent,
                  ),
                Semantics(
                  image: true,
                  label: 'Active identity: ${widget.identity.name}',
                  excludeSemantics: true,
                  child: EventAvatar(widget.identity, size: 28),
                ),
              ],
            ),
          )),
      body: RefreshIndicator(
        onRefresh: () async {
          _reload();
          try {
            await _events;
          } catch (_) {
            // The calendar shows this request's error and retry control.
          }
        },
        child: ListView(
          padding: eventGutter,
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            _toolbar(),
            const SizedBox(height: 8),
            EventChoices(
              values: {
                for (final scope in CalendarScope.values) scope: scope.label
              },
              value: _scope,
              onChanged: (value) {
                if (value == _scope) return;
                setState(() {
                  _scope = value;
                  _events = _load();
                });
              },
            ),
            const SizedBox(height: 8),
            FutureBuilder<List<CalendarEvent>>(
              future: _events,
              builder: (context, snapshot) {
                final pending =
                    snapshot.connectionState != ConnectionState.done;
                final failed = !pending && snapshot.hasError;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 10,
                  children: _content(
                    pending ? const [] : snapshot.data ?? const [],
                    pending: pending,
                    failed: failed,
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolbar() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(
            children: [
              CLBtn(
                  label: 'Today',
                  variant: CLBtnVariant.ghost,
                  size: CLBtnSize.sm,
                  onPressed: () => _pick(_today)),
              IconButton(
                tooltip: 'Previous period',
                visualDensity: VisualDensity.compact,
                onPressed: () => _move(-1),
                icon: const Icon(Icons.chevron_left),
              ),
              IconButton(
                tooltip: 'Next period',
                visualDensity: VisualDensity.compact,
                onPressed: () => _move(1),
                icon: const Icon(Icons.chevron_right),
              ),
              Flexible(
                child: Text(DateFormat.yMMMM().format(_selected),
                    style: eventText(context, CLType.screenTitle),
                    overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: EventChoices(
              values: {
                for (final mode in CalendarViewMode.values) mode: mode.label
              },
              value: _mode,
              segmented: true,
              onChanged: (mode) {
                if (mode == _mode) return;
                setState(() {
                  _mode = mode;
                  _events = _load();
                });
              },
            ),
          ),
        ],
      );

  List<Widget> _content(List<CalendarEvent> events,
      {required bool pending, required bool failed}) {
    final error = EventStateMessage('Calendar unavailable',
        message: "Couldn't load events.", retry: _reload);
    if (_mode == CalendarViewMode.agenda) {
      return [
        if (pending)
          _withLoadingLine(const EventSection(children: [
            CLListRowSkeleton(avatarSize: 34),
            CLListRowSkeleton(avatarSize: 34),
          ]))
        else if (failed)
          error
        else
          _agenda(events),
      ];
    }
    final dayEvents = _onDate(_selected, events);
    final grid = _calendarGrid(events);
    return [
      _withLoadingLine(grid, pending: pending),
      if (failed)
        error
      else if (_mode == CalendarViewMode.week && !pending)
        _timeline(dayEvents)
      else
        EventSection(
          title: eventDate(_selected),
          children: [
            if (pending)
              const CLListRowSkeleton(avatarSize: 34)
            else ...[
              if (dayEvents.isEmpty) _emptyDay(),
              for (final event in dayEvents) _eventRow(event),
            ],
          ],
        ),
    ];
  }

  Widget _withLoadingLine(Widget child, {bool pending = true}) => ClipRRect(
        borderRadius: BorderRadius.circular(CLRadii.md),
        child: Stack(children: [
          child,
          if (pending)
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: IgnorePointer(
                child: LinearProgressIndicator(
                  minHeight: 2,
                  color: eventRose(context),
                  backgroundColor: eventRoseSurface(context),
                ),
              ),
            ),
        ]),
      );

  Widget _emptyDay() => Text('No events on this day.',
      style: eventText(context, CLType.caption,
          muted: true, weight: FontWeight.w400));

  Widget _eventRow(CalendarEvent event) => EventRow(
        title: event.title,
        subtitle: [
          eventRange(event, zone: widget.viewerTimeZone),
          event.host.name
        ].where((value) => value.isNotEmpty).join(' · '),
        onTap: () => _open(event),
        trailing: event.status == 'canceled'
            ? const CLBadge(label: 'Canceled', tone: CLBadgeTone.grey)
            : null,
      );

  Widget _calendarGrid(List<CalendarEvent> events) {
    final p = cl(context);
    final (start, end) = _bounds;
    const weekdays = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
    final weeks = <DateTime>[];
    for (var day = start; day.isBefore(end); day = eventDayOffset(day, 7)) {
      weeks.add(day);
    }
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: p.border),
        borderRadius: BorderRadius.circular(CLRadii.md),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Row(
            children: [
              for (final label in weekdays)
                Expanded(
                  child: ColoredBox(
                    color: p.surface2,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(label,
                          textAlign: TextAlign.center,
                          style: eventText(context, CLType.meta, muted: true)),
                    ),
                  ),
                ),
            ],
          ),
          for (final firstDay in weeks)
            Row(
              children: [
                for (var column = 0; column < 7; column++)
                  Expanded(
                    child: _gridDay(eventDayOffset(firstDay, column), events,
                        lastColumn: column == 6),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _gridDay(DateTime date, List<CalendarEvent> events,
      {required bool lastColumn}) {
    final p = cl(context);
    final selected = date == _selected;
    final today = date == _today;
    final inMonth =
        _mode == CalendarViewMode.week || date.month == _selected.month;
    final matches = _onDate(date, events);
    final label = [
      eventDate(date, long: true),
      ...matches.map((event) => event.title)
    ];
    return Semantics(
      button: true,
      selected: selected,
      label: label.join(', '),
      excludeSemantics: true,
      child: Material(
        color: selected ? p.brandSoft : p.surface,
        child: InkWell(
          onTap: () => _pick(date),
          child: Container(
            constraints: const BoxConstraints(minHeight: 51),
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              border: selected
                  ? Border.all(color: p.brand)
                  : Border(
                      top: BorderSide(color: p.border),
                      right: lastColumn
                          ? BorderSide.none
                          : BorderSide(color: p.border),
                    ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              spacing: 3,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: today ? p.brand : Colors.transparent,
                    shape: BoxShape.circle,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Text('${date.day}',
                        style: eventText(context, CLType.meta).copyWith(
                            color: today
                                ? Colors.white
                                : inMonth
                                    ? p.text
                                    : p.text3)),
                  ),
                ),
                SizedBox(
                  height: 5,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    spacing: 3,
                    children: [
                      for (final event in matches.take(3))
                        Container(
                          width: 5,
                          height: 5,
                          decoration: BoxDecoration(
                              color: event.status == 'canceled'
                                  ? p.text3
                                  : eventRose(context),
                              shape: BoxShape.circle),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _timeline(List<CalendarEvent> events) {
    final hours = {
      8,
      10,
      12,
      14,
      16,
      19,
      20,
      ...events.where((event) => event.startsAt != null).map((event) {
        final time = _local(event.startsAt!);
        return eventDay(time) == _selected ? time.hour : 0;
      }),
    }.toList()
      ..sort();
    return EventSection(
      title: eventDate(_selected),
      children: [
        for (final hour in hours) ...[
          Divider(height: 1, color: cl(context).border),
          Text(DateFormat.j().format(DateTime(2026, 1, 1, hour)),
              style: eventText(context, CLType.caption, muted: true)),
          for (final event in events)
            if (event.startsAt != null &&
                (eventDay(_local(event.startsAt!)) == _selected
                    ? _local(event.startsAt!).hour == hour
                    : hour == 0))
              _eventRow(event),
        ],
      ],
    );
  }

  Widget _agenda(List<CalendarEvent> events) {
    if (events.isEmpty) {
      return const EventStateMessage('No events to show',
          message:
              'Events will appear here when you create one or join an event.');
    }
    final (first, _) = _bounds;
    final groups = <DateTime, List<CalendarEvent>>{};
    for (final event in events) {
      if (event.startsAt == null) continue;
      final day = eventDay(_local(event.startsAt!));
      (groups[day.isBefore(first) ? first : day] ??= []).add(event);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        for (final group in groups.entries)
          EventSection(
              title: eventDate(group.key),
              children: [for (final event in group.value) _eventRow(event)]),
      ],
    );
  }
}
