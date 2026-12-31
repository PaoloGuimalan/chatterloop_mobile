import 'dart:async';

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/event_api.dart';
import 'package:chatterloop_app/views/calendar/event_venue_picker.dart';
import 'package:chatterloop_app/views/calendar/event_widgets.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

const _visibilityHelp = {
  'public': 'Eligible people can join immediately.',
  'private': 'People need an invitation or approval to join.',
  'only_me': 'Visible only on your calendar.',
};

const _formats = {
  'in_person': 'In person',
  'online': 'Online',
  'hybrid': 'Hybrid'
};
const _frequencyLabels = {
  'none': 'Does not repeat',
  'daily': 'Daily',
  'weekly': 'Weekly'
};
const _repeatDays = {
  6: 'Sun',
  0: 'Mon',
  1: 'Tue',
  2: 'Wed',
  3: 'Thu',
  4: 'Fri',
  5: 'Sat'
};
const _meetingLabels = {
  'none': 'No meeting link',
  'create': 'Create a Chatterloop conference',
  'attach': 'Attach an existing conference',
  'external': 'External meeting link',
};

class EventFormScreen extends StatefulWidget {
  const EventFormScreen({
    super.key,
    required this.api,
    required this.identity,
    this.initialDay,
    this.event,
    this.occurrenceKey,
    this.seriesTimeZone,
    this.deviceTimeZone,
    this.now = DateTime.now,
    this.pinMapBuilder,
  });

  final EventApi api;
  final EventHost identity;
  final DateTime? initialDay;
  final CalendarEvent? event;
  final String? occurrenceKey;
  final String? seriesTimeZone;
  final String? deviceTimeZone;
  final DateTime Function() now;
  final EventPinMapBuilder? pinMapBuilder;

  @override
  State<EventFormScreen> createState() => _EventFormScreenState();
}

class _EventFormScreenState extends State<EventFormScreen> {
  final _form = GlobalKey<FormState>();
  final _creationKey = const Uuid().v4();
  late final _title = TextEditingController(text: widget.event?.title ?? '');
  late final _description =
      TextEditingController(text: widget.event?.description ?? '');
  late final _instructions =
      TextEditingController(text: widget.event?.venue?.instructions ?? '');
  late final _external =
      TextEditingController(text: widget.event?.externalMeetingUrl ?? '');
  late EventHost _host = widget.event?.hostingCommunity ??
      widget.event?.group ??
      widget.event?.host ??
      widget.identity;
  String? _hostAs;
  EventHost get _actingHost => _hostAs == 'self' ? widget.identity : _host;
  late String _access = widget.event?.access ?? 'public';
  late String _format = widget.event?.meetingFormat ?? 'in_person';
  late String _frequency = widget.event?.repeatFrequency ?? 'none';
  late Set<int> _weekdays = widget.event?.repeatWeekdays.toSet() ?? {};
  late EventVenue? _venue = widget.event?.venue;
  late EventConference? _conference = widget.event?.conference;
  late String _meeting = _conference != null
      ? 'attach'
      : widget.event?.externalMeetingUrl != null
          ? 'external'
          : 'none';
  late String _audience = widget.event?.announcementAudience ?? 'connections';
  late bool _share = widget.event?.announcementAudience != null;
  late final DateTime _initialStart = _initialTime(true);
  late final DateTime _initialEnd = _initialTime(false);
  late DateTime _start = _initialStart;
  late DateTime _end = _initialEnd;
  late String? _deviceZone = widget.deviceTimeZone;
  String? _venueZone;
  int _zoneRequest = 0;
  bool _checkingZone = false;
  bool _saving = false;
  String? _error;

  bool get _occurrence => widget.occurrenceKey != null;
  bool get _editing => widget.event != null;
  bool get _onlyMe => _access == 'only_me';
  bool get _usesVenueZone => _venue != null && (_format != 'online' || _onlyMe);
  bool get _venueChanged => !identical(_venue, widget.event?.venue);

  String? get _fallbackZone {
    if (_occurrence && _venueChanged) {
      return widget.seriesTimeZone ?? widget.event?.timeZone;
    }
    if (_editing &&
        (!_venueChanged &&
            _format == (widget.event?.meetingFormat ?? 'in_person'))) {
      return widget.event!.timeZone.isEmpty
          ? _deviceZone
          : widget.event!.timeZone;
    }
    return _deviceZone ?? widget.event?.timeZone;
  }

  String? get _zone =>
      _usesVenueZone ? _venueZone ?? _fallbackZone : _fallbackZone;

  @override
  void initState() {
    super.initState();
    if (widget.event case final event?) _venueZone = event.timeZone;
    unawaited(_getDeviceZone());
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _instructions.dispose();
    _external.dispose();
    super.dispose();
  }

  DateTime _initialTime(bool start) {
    final event = widget.event;
    final raw = start ? event?.startsLocal : event?.endsLocal;
    final instant = start ? event?.startsAt : event?.endsAt;
    if ((raw == null ? null : DateTime.tryParse('${raw}Z')) case final local?) {
      return local;
    }
    if (event != null && instant != null) {
      final local = eventWallTime(instant, event.timeZone);
      return DateTime.utc(
          local.year, local.month, local.day, local.hour, local.minute);
    }
    if (!start) return _initialStart.add(const Duration(hours: 1));
    final now = widget.deviceTimeZone == null
        ? widget.now().toLocal()
        : eventWallTime(widget.now(), widget.deviceTimeZone!);
    final day = widget.initialDay ?? now;
    if (eventDay(day) == eventDay(now)) {
      return DateTime.utc(
          now.year, now.month, now.day, now.hour, now.minute < 30 ? 30 : 60);
    }
    return DateTime.utc(day.year, day.month, day.day, 8);
  }

  Future<void> _getDeviceZone() async {
    if (_deviceZone == null) {
      final zone = await eventDeviceZone();
      if (!mounted) return;
      setState(() => _deviceZone = zone);
    }
    if (!_editing) await _updateVenueZone();
  }

  Future<void> _updateVenueZone() async {
    final request = ++_zoneRequest;
    final venue = _venue;
    final use = _usesVenueZone && venue != null;
    setState(() {
      _venueZone = null;
      _checkingZone = use;
    });
    if (!use) return;
    try {
      final zone = await widget.api.venueTimeZone(venue, _fallbackZone ?? '');
      if (mounted && request == _zoneRequest) {
        setState(() => _venueZone = zone);
      }
    } catch (_) {
      // Saving still resolves the venue's zone on the server.
    } finally {
      if (mounted && request == _zoneRequest) {
        setState(() => _checkingZone = false);
      }
    }
  }

  Future<void> _chooseHost() async {
    final host = await showEventSheet<EventHost>(
      context,
      'Create for',
      EventSearchPicker<EventHost>(
        hint: 'Search communities and group chats',
        load: (search, page) async {
          final result = await widget.api.hosts(search, page);
          return (
            items: result.items
                .where((choice) =>
                    choice.type == 'community' || choice.type == 'group')
                .toList(),
            more: result.more
          );
        },
        sections: (choices) => {
          (widget.identity.type == 'page' ? 'Your page' : 'Your profile'): [
            widget.identity,
          ],
          'Communities': choices.where((choice) => choice.type == 'community'),
          'Other realms': choices.where((choice) => choice.type == 'group'),
        },
        item: (sheet, choice) => EventRow(
          title: choice.name,
          subtitle: choice.typeLabel,
          leading: EventAvatar(choice),
          onTap: () => Navigator.pop(sheet, choice),
        ),
        empty: 'No other hosts found.',
      ),
      tall: true,
    );
    if (!mounted || host == null) return;
    setState(() {
      _host = host;
      _hostAs = host.hostAsOptions.firstOrNull;
      if (!_host.isProfile && _onlyMe) _access = 'public';
    });
  }

  Future<void> _chooseHostAs() async {
    final choice = await showEventSheet<String>(
      context,
      'Host as',
      Builder(
        builder: (sheet) => EventSheetList(children: [
          ..._host.hostAsOptions.map((mode) {
            final host = mode == 'self' ? widget.identity : _host;
            return EventRow(
              title: host.name,
              titleContent: _HostName(
                host,
                verified: mode == 'self' ? _host.activeHostVerified : null,
                fontSize: CLType.title,
              ),
              subtitle: host.typeLabel,
              leading: EventAvatar(host),
              trailing: Icon(
                mode == _hostAs
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                size: 19,
                color: mode == _hostAs ? cl(sheet).brand : cl(sheet).text2,
              ),
              onTap: () => Navigator.pop(sheet, mode),
            );
          }),
        ]),
      ),
    );
    if (mounted && choice != null) setState(() => _hostAs = choice);
  }

  Future<void> _chooseRepeat() async {
    var frequency = _frequency;
    final days = {..._weekdays};
    if (days.isEmpty) days.add(_start.weekday - 1);
    final result = await showEventSheet<({String frequency, Set<int> days})>(
      context,
      'Repeat',
      StatefulBuilder(
        builder: (sheet, update) => EventSheetList(children: [
          Align(
            alignment: Alignment.centerLeft,
            child: EventChoices(
              values: _frequencyLabels,
              value: frequency,
              segmented: true,
              onChanged: (value) => update(() => frequency = value),
            ),
          ),
          if (frequency == 'weekly') ...[
            Text('Repeat on',
                style: eventText(sheet, CLType.caption, muted: true)),
            Wrap(
              spacing: 5,
              runSpacing: 5,
              children: [
                for (final day in _repeatDays.entries)
                  FilterChip(
                    label: Text(day.value),
                    selected: days.contains(day.key),
                    onSelected: (selected) => update(() {
                      if (selected) {
                        days.add(day.key);
                      } else {
                        days.remove(day.key);
                      }
                    }),
                  ),
              ],
            ),
          ],
          Align(
            alignment: Alignment.centerRight,
            child: CLBtn(
              label: 'Done',
              iconL: Icons.check,
              onPressed: frequency == 'weekly' && days.isEmpty
                  ? null
                  : () =>
                      Navigator.pop(sheet, (frequency: frequency, days: days)),
            ),
          ),
        ]),
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      _frequency = result.frequency;
      _weekdays = result.frequency == 'weekly' ? result.days : {};
    });
  }

  Future<String?> _chooseOption(
          String title,
          List<({String key, String label, String description, IconData icon})>
              choices) =>
      showEventSheet<String>(
        context,
        title,
        Builder(
            builder: (sheet) => EventSheetList(children: [
                  for (final option in choices)
                    EventRow(
                      title: option.label,
                      subtitle: option.description,
                      leading: EventGlyph(icon: option.icon),
                      onTap: () => Navigator.pop(sheet, option.key),
                    ),
                ])),
      );

  Future<void> _chooseAccess() async {
    final result = await _chooseOption('Event access', [
      (
        key: 'public',
        label: 'Public',
        description: _visibilityHelp['public']!,
        icon: Icons.public_outlined
      ),
      (
        key: 'private',
        label: 'Private',
        description:
            'Join by invitation or request. Venue and link appear after joining.',
        icon: Icons.lock_outline
      ),
      if (_host.isProfile)
        (
          key: 'only_me',
          label: 'Only me',
          description: _visibilityHelp['only_me']!,
          icon: Icons.person_outline
        ),
    ]);
    if (!mounted || result == null || result == _access) return;
    final usedVenue = _usesVenueZone;
    setState(() => _access = result);
    if (usedVenue != _usesVenueZone) unawaited(_updateVenueZone());
  }

  Future<void> _chooseVenue() async {
    final result = await showEventVenuePicker(context,
        api: widget.api,
        current: _venue,
        host: _host,
        pinMapBuilder: widget.pinMapBuilder);
    if (!mounted || result == null) return;
    setState(() {
      _venue = result.venue;
      if (_venue == null) _instructions.clear();
    });
    unawaited(_updateVenueZone());
  }

  Future<void> _chooseMeeting() async {
    final hasRoom = widget.event?.conference != null;
    final result = await _chooseOption('Meeting link', [
      (
        key: 'none',
        label: _meetingLabels['none']!,
        description: 'Skip adding a meeting link.',
        icon: Icons.close
      ),
      if (!hasRoom) ...[
        (
          key: 'create',
          label: _meetingLabels['create']!,
          description: 'Create a room linked to this event.',
          icon: Icons.videocam_outlined
        ),
        (
          key: 'attach',
          label: _meetingLabels['attach']!,
          description: 'Select a room you manage.',
          icon: Icons.link
        ),
        (
          key: 'external',
          label: _meetingLabels['external']!,
          description: 'Enter the meeting URL.',
          icon: Icons.public_outlined
        ),
      ] else
        (
          key: 'attach',
          label: 'Keep current conference',
          description: widget.event!.conference!.name,
          icon: Icons.videocam_outlined
        ),
    ]);
    if (!mounted || result == null) return;
    setState(() {
      _meeting = result;
      if (result != 'attach') _conference = null;
      if (result == 'attach' && hasRoom) _conference = widget.event!.conference;
    });
    if (result == 'attach' && _conference == null) await _chooseConference();
  }

  Future<void> _chooseConference() async {
    final room = await showEventSheet<EventConference>(
      context,
      'Choose a conference',
      EventSearchPicker<EventConference>(
        hint: 'Search conferences',
        load: widget.api.conferences,
        item: (sheet, room) => EventRow(
          title: room.name,
          subtitle: 'Conference you manage',
          leading: const EventGlyph(icon: Icons.videocam_outlined),
          onTap: () => Navigator.pop(sheet, room),
        ),
        empty: 'No available conferences.',
      ),
    );
    if (!mounted || room == null) return;
    setState(() => _conference = room);
  }

  Future<void> _chooseAudience() async {
    final result = await _chooseOption('Feed audience', const [
      (
        key: 'connections',
        label: 'Connections',
        description: 'Share with your connections.',
        icon: Icons.people_outline
      ),
      (
        key: 'public',
        label: 'Public',
        description: 'Share with anyone who can view your profile.',
        icon: Icons.public_outlined
      ),
    ]);
    if (mounted && result != null) setState(() => _audience = result);
  }

  Future<void> _pickDate(bool start) async {
    final current = start ? _start : _end;
    final day = await showDatePicker(
      context: context,
      initialDate: DateTime(current.year, current.month, current.day),
      firstDate: DateTime(1900),
      lastDate: DateTime(2200, 12, 31),
    );
    if (!mounted || day == null) return;
    _setTime(
        start,
        DateTime.utc(
            day.year, day.month, day.day, current.hour, current.minute));
  }

  Future<void> _pickTime(bool start) async {
    final current = start ? _start : _end;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
    );
    if (!mounted || time == null) return;
    _setTime(
        start,
        DateTime.utc(
            current.year, current.month, current.day, time.hour, time.minute));
  }

  void _setTime(bool starts, DateTime time) {
    setState(() {
      if (starts) {
        _start = time;
      } else {
        _end = time;
      }
    });
  }

  String? get _scheduleError {
    if (!_end.isAfter(_start)) {
      return 'Choose an end date and time after the start.';
    }
    final zone = _usesVenueZone ? _venueZone : _fallbackZone;
    if (zone == null || zone.isEmpty) return null;
    final start = eventWallInstant(_start, zone);
    final end = eventWallInstant(_end, zone);
    if (start == null) {
      return 'Choose a start time outside the daylight-saving gap.';
    }
    if (end == null) {
      return 'Choose an end time outside the daylight-saving gap.';
    }
    final duration = end.difference(start);
    if (duration <= Duration.zero) {
      return 'Choose an end date and time after the start.';
    }
    if (duration > const Duration(days: 366)) {
      return 'An event can last up to 366 days.';
    }
    return null;
  }

  String? _validate() {
    if (!_usesVenueZone && _fallbackZone?.isNotEmpty != true) {
      return 'Couldn’t detect the device time zone.';
    }
    if (!_occurrence &&
        !_onlyMe &&
        _meeting == 'attach' &&
        _conference == null) {
      return 'Choose a conference.';
    }
    return null;
  }

  EventJson _payload() {
    final event = widget.event;
    final wall = DateFormat("yyyy-MM-dd'T'HH:mm:ss");
    final instructions = _instructions.text.trim();
    final updateVenue = event == null ||
        _venueChanged ||
        instructions != (event.venue?.instructions ?? '');
    final updateTime = event == null ||
        _start != _initialStart ||
        _end != _initialEnd ||
        _venueChanged ||
        (!_occurrence && event.meetingFormat != _format && !_onlyMe);
    final payload = <String, dynamic>{
      if (event == null || _title.text.trim() != event.title)
        'title': _title.text.trim(),
      if (event == null ||
          _description.text.trim() != (event.description ?? ''))
        'description': _description.text.trim(),
      if (updateTime) ...{
        'starts_local': wall.format(_start),
        'ends_local': wall.format(_end),
      },
      if (event == null || _venueChanged)
        'venue': _venue?.toPayload(instructions)
      else if (updateVenue)
        'venue': {'instructions': instructions},
    };
    if (_occurrence) return payload;
    final conference = event?.conference;
    final meetingChanged = event == null ||
        (conference != null
            ? _meeting != 'attach'
            : _meeting !=
                (event.externalMeetingUrl == null ? 'none' : 'external')) ||
        (_meeting == 'external' &&
            _external.text.trim() != event.externalMeetingUrl);
    final audience = _share && !_onlyMe && _host.isProfile ? _audience : null;
    return {
      ...payload,
      if (event == null) ...{
        'creation_key': _creationKey,
        if (_host.realmId != null) 'parent_id': _host.realmId,
        if (_hostAs != null) 'host_as': _hostAs,
      },
      if (event == null || _access != event.access) 'access': _access,
      if (_fallbackZone?.isNotEmpty == true && (updateTime || updateVenue))
        'device_time_zone': _fallbackZone,
      if (event == null ||
          _frequency != event.repeatFrequency ||
          _weekdays.length != event.repeatWeekdays.length ||
          !_weekdays.containsAll(event.repeatWeekdays)) ...{
        'repeat_frequency': _frequency,
        'repeat_weekdays': _weekdays.toList()..sort(),
      },
      if (!_onlyMe && (event == null || _format != event.meetingFormat))
        'meeting_format': _format,
      if (!_onlyMe && meetingChanged) ...{
        'conference': _meeting,
        if (_meeting == 'attach') 'conference_id': _conference!.id,
        if (_meeting == 'external')
          'external_meeting_url': _external.text.trim(),
      },
      if (event == null && audience != null) 'announcement_audience': audience,
    };
  }

  Future<void> _save() async {
    if (_saving || _checkingZone || _scheduleError != null) return;
    if (!_form.currentState!.validate()) {
      setState(() => _error = 'Check the highlighted fields.');
      return;
    }
    final error = _validate();
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    final payload = _payload();
    if (payload.isEmpty && widget.event != null) {
      Navigator.pop(context, widget.event);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final event = await widget.api.save(payload,
          id: widget.event?.id, occurrenceKey: widget.occurrenceKey);
      if (mounted) Navigator.pop(context, event);
    } catch (error) {
      if (mounted) {
        setState(() => _error = eventError(error, "Couldn't save this event."));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final newText = _editing ? 'Save changes' : 'Create event';
    final venue = _venue;
    final material = MaterialLocalizations.of(context);
    final zone = _zone;
    final scheduleError = _scheduleError;
    return CLScreen(
      backgroundColor: cl(context).bg,
      appBar: eventAppBar(context, _editing ? 'Edit event' : 'New event'),
      body: Form(
        key: _form,
        child: ListView(
          padding: eventGutter,
          children: [
            EventSection(children: [
              _FormPick(
                _occurrence ? 'Edit scope' : 'Create for',
                _occurrence ? 'This occurrence' : _host.name,
                subtitle:
                    _occurrence ? eventDate(_initialStart) : _host.typeLabel,
                icon: _occurrence ? Icons.event_outlined : _hostIcon(_host),
                onTap: _editing ? null : _chooseHost,
              ),
              if (!_editing && _host.hostAsOptions.length > 1)
                _FormPick(
                  'Host as',
                  _actingHost.name,
                  subtitle: _actingHost.typeLabel,
                  icon: _hostIcon(_actingHost),
                  valueContent: _HostName(
                    _actingHost,
                    verified:
                        _hostAs == 'self' ? _host.activeHostVerified : null,
                    fontSize: CLType.bodySm,
                  ),
                  onTap: _chooseHostAs,
                ),
            ]),
            const SizedBox(height: 10),
            EventSection(title: 'What', children: [
              _EventField('Event name', _title,
                  maxLength: 160,
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Enter an event name.'
                      : null),
              _EventField('Description', _description,
                  lines: 3, maxLength: 12000),
            ]),
            const SizedBox(height: 10),
            EventSection(title: 'When', children: [
              _scheduleRow(
                _FormPick('Start date', DateFormat.yMMMd().format(_start),
                    icon: Icons.calendar_today_outlined,
                    onTap: () => _pickDate(true)),
                _FormPick('Start time',
                    material.formatTimeOfDay(TimeOfDay.fromDateTime(_start)),
                    icon: Icons.schedule, onTap: () => _pickTime(true)),
              ),
              _scheduleRow(
                _FormPick('End date', DateFormat.yMMMd().format(_end),
                    icon: Icons.calendar_today_outlined,
                    onTap: () => _pickDate(false)),
                _FormPick('End time',
                    material.formatTimeOfDay(TimeOfDay.fromDateTime(_end)),
                    icon: Icons.schedule, onTap: () => _pickTime(false)),
              ),
              if (scheduleError != null)
                Semantics(
                  liveRegion: true,
                  child: Text(scheduleError,
                      style: TextStyle(
                          fontSize: CLType.caption,
                          color: Theme.of(context).colorScheme.error)),
                ),
              if (_checkingZone)
                Text('Checking the venue time zone…',
                    style: eventText(context, CLType.caption, muted: true))
              else if (zone?.isNotEmpty == true && zone != _deviceZone)
                EventInfo(Icons.public_outlined,
                    'Times are in ${eventZoneLabel(zone!)} time.')
              else if (_usesVenueZone && _venueZone == null)
                Text('The venue determines the event time zone.',
                    style: eventText(context, CLType.caption, muted: true)),
              if (!_occurrence)
                _FormPick('Repeat', eventRepeat(_frequency, _weekdays.toList()),
                    icon: Icons.repeat, onTap: _chooseRepeat),
            ]),
            const SizedBox(height: 10),
            EventSection(title: 'Where', children: [
              _FormPick('Venue (optional)', venue?.label ?? 'Choose a venue',
                  subtitle: venue?.address,
                  icon: Icons.location_on_outlined,
                  onTap: _chooseVenue),
              if (venue != null)
                _EventField('Location instructions (optional)', _instructions,
                    maxLength: 5000),
            ]),
            if (!_onlyMe && !_occurrence) ...[
              const SizedBox(height: 10),
              EventSection(title: 'How', children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: EventChoices(
                    values: _formats,
                    value: _format,
                    segmented: true,
                    onChanged: (format) {
                      if (_format == format) return;
                      setState(() => _format = format);
                      unawaited(_updateVenueZone());
                    },
                  ),
                ),
                _FormPick(
                    'Meeting link (optional)',
                    _conference?.id == widget.event?.conference?.id &&
                            _conference != null
                        ? _conference!.name
                        : _meetingLabels[_meeting]!,
                    icon: Icons.videocam_outlined,
                    onTap: _chooseMeeting),
                if (_meeting == 'external')
                  _EventField('Meeting URL', _external,
                      maxLength: 1000,
                      keyboardType: TextInputType.url, validator: (value) {
                    final url = Uri.tryParse(value?.trim() ?? '');
                    return url != null &&
                            url.host.isNotEmpty &&
                            (url.scheme == 'https' || url.scheme == 'http')
                        ? null
                        : 'Enter an HTTPS or HTTP meeting URL.';
                  }),
                if (_meeting == 'create')
                  const EventNotice('A room will be created for this event.',
                      icon: Icons.videocam_outlined),
                if (_meeting == 'attach' && widget.event?.conference == null)
                  _FormPick(
                      'Conference', _conference?.name ?? 'Choose a conference',
                      icon: Icons.videocam_outlined, onTap: _chooseConference),
                if (_meeting == 'none' && widget.event?.conference != null)
                  const EventNotice(
                      'Save to unlink the current conference before choosing a new link.',
                      icon: Icons.link_off_outlined),
              ]),
            ],
            if (!_occurrence) ...[
              const SizedBox(height: 10),
              EventSection(children: [
                _FormPick('Event access', eventAccessLabel(_access),
                    subtitle: _visibilityHelp[_access],
                    icon: _access == 'public'
                        ? Icons.public_outlined
                        : Icons.lock_outline,
                    onTap: _chooseAccess),
                if (!_editing && !_onlyMe && _host.isProfile) ...[
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    value: _share,
                    onChanged: (value) =>
                        setState(() => _share = value == true),
                    title: Text('Share to feed',
                        style: eventText(context, CLType.title)),
                    subtitle: Text(
                        'People who can see the post can discover this event.',
                        style: eventText(context, CLType.caption, muted: true)),
                  ),
                  if (_share)
                    _FormPick('Feed audience',
                        _audience == 'public' ? 'Public' : 'Connections',
                        icon: Icons.people_outline, onTap: _chooseAudience),
                ],
                if (!_onlyMe && !_host.isProfile && !_editing)
                  EventNotice(
                      _host.type == 'group'
                          ? 'An event message will be posted to ${_host.name}.'
                          : 'An event card will be posted to the ${_host.name} feed.',
                      icon: _hostIcon(_host)),
              ]),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              EventNotice(_error!, icon: Icons.error_outline),
            ],
            const SizedBox(height: 12),
            CLBtn(
              label: _saving ? 'Saving…' : newText,
              block: true,
              onPressed: _saving || _checkingZone || scheduleError != null
                  ? null
                  : _save,
            ),
          ],
        ),
      ),
    );
  }

  Widget _scheduleRow(Widget left, Widget right) => LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 265 ||
              MediaQuery.textScalerOf(context).scale(CLType.title) > 20) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [left, right],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [Expanded(child: left), Expanded(child: right)],
          );
        },
      );
}

IconData _hostIcon(EventHost host) => switch (host.type) {
      'group' => Icons.chat_bubble_outline,
      'community' => Icons.groups_outlined,
      'page' => Icons.flag_outlined,
      _ => Icons.person_outline,
    };

class _HostName extends StatelessWidget {
  const _HostName(this.host, {this.verified, required this.fontSize});

  final EventHost host;
  final bool? verified;
  final double fontSize;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Flexible(
            child: Text(host.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: eventText(context, fontSize)),
          ),
          ...clEntityMarkers(context,
              isVerified: verified ?? host.isVerified,
              isPage: host.type == 'page'),
          if (host.type == 'community') ...[
            const SizedBox(width: 4),
            Icon(Icons.groups_outlined,
                semanticLabel: 'Community', size: 17, color: cl(context).text3),
          ],
        ],
      );
}

class _FormPick extends StatelessWidget {
  const _FormPick(this.label, this.value,
      {required this.icon, this.subtitle, this.onTap, this.valueContent});
  final String label;
  final String value;
  final IconData icon;
  final String? subtitle;
  final Widget? valueContent;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 5,
      children: [
        Text(label, style: eventText(context, CLType.caption, muted: true)),
        Material(
          color: p.input,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: p.border),
            borderRadius: BorderRadius.circular(CLRadii.sm),
          ),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(CLRadii.sm),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 10),
              child: Row(
                spacing: 6,
                children: [
                  Icon(icon, size: 17, color: p.text2),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 3,
                      children: [
                        valueContent ??
                            Text(value,
                                style: eventText(context, CLType.bodySm)),
                        if (subtitle?.isNotEmpty == true)
                          Text(subtitle!,
                              style: eventText(context, CLType.caption,
                                  muted: true, weight: FontWeight.w400)),
                      ],
                    ),
                  ),
                  if (onTap != null)
                    Icon(Icons.expand_more, size: 16, color: p.text2),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _EventField extends StatelessWidget {
  const _EventField(
    this.label,
    this.controller, {
    this.lines = 1,
    this.maxLength,
    this.keyboardType,
    this.validator,
  });

  final String label;
  final TextEditingController controller;
  final int lines;
  final int? maxLength;
  final TextInputType? keyboardType;
  final FormFieldValidator<String>? validator;

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    OutlineInputBorder border(Color color) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(CLRadii.sm),
        borderSide: BorderSide(color: color));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 5,
      children: [
        Text(label, style: eventText(context, CLType.caption, muted: true)),
        TextFormField(
          controller: controller,
          maxLength: maxLength,
          minLines: lines,
          maxLines: lines == 1 ? 1 : null,
          keyboardType: keyboardType,
          validator: validator,
          style: eventText(context, CLType.title, weight: FontWeight.w400),
          decoration: InputDecoration(
            counterText: '',
            filled: true,
            fillColor: p.input,
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
            border: border(p.border),
            enabledBorder: border(p.border),
            focusedBorder: border(p.brand),
          ),
        ),
      ],
    );
  }
}
