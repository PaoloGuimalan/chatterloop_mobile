import 'dart:async';

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/event_api.dart';
import 'package:chatterloop_app/core/ui/cl_alerts.dart';
import 'package:chatterloop_app/models/user_models/user_auth_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:timezone/data/latest.dart' as time_zones;
import 'package:timezone/timezone.dart' as tz;
import 'package:url_launcher/url_launcher.dart';

const eventGutter = EdgeInsets.fromLTRB(14, 12, 14, 20);
const _calendarPlatform = MethodChannel('chatterloop/calendar');

Color eventRose(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFFF9BB7)
        : const Color(0xFFAD2353);

Color eventRoseSurface(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF402635)
        : const Color(0xFFFDEAF1);

class EventDetailAction extends StatelessWidget {
  const EventDetailAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.primary = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final accent = eventRose(context);
    final foreground = primary ? cl(context).surface : accent;
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        backgroundColor: primary ? accent : eventRoseSurface(context),
        foregroundColor: foreground,
        minimumSize: const Size(0, 38),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(CLRadii.sm)),
        textStyle: const TextStyle(
            fontSize: CLType.bodySm, fontWeight: FontWeight.w600),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          if (icon case final glyph?) Icon(glyph, size: 17),
          Flexible(
            child: Text(label,
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontFamily:
                        Theme.of(context).textTheme.bodyMedium?.fontFamily)),
          ),
        ],
      ),
    );
  }
}

EventHost activeEventHost(UserAccount user) {
  final active = user.activeEntity;
  final name = '${user.firstname} ${user.lastname}'.trim();
  return EventHost(
    name: user.isActingAsEntity
        ? active?.name ?? user.username
        : name.isEmpty
            ? user.username
            : name,
    type: user.isActingAsEntity ? active?.realmType ?? 'page' : 'user',
    profile: user.isActingAsEntity ? active?.profile : user.profile,
    entityId: user.entityId,
    realmId: user.isActingAsEntity ? active?.realmId : null,
    isVerified: !user.isActingAsEntity && user.isBadged,
  );
}

bool _zonesReady = false;

tz.Location? _location(String zone) {
  if (!_zonesReady) {
    time_zones.initializeTimeZones();
    _zonesReady = true;
  }
  try {
    return zone.isEmpty ? null : tz.getLocation(zone);
  } on tz.LocationNotFoundException {
    return null;
  }
}

DateTime eventWallTime(DateTime instant, String zone) {
  final location = _location(zone);
  return location == null
      ? instant.toLocal()
      : tz.TZDateTime.from(instant, location);
}

DateTime eventWallDate(DateTime date, String zone) {
  final location = _location(zone);
  return location == null
      ? date
      : tz.TZDateTime(location, date.year, date.month, date.day, date.hour,
          date.minute, date.second);
}

DateTime? eventWallInstant(DateTime wallTime, String zone) {
  final location = _location(zone);
  if (location == null) return wallTime;
  const day = Duration(days: 1);
  Duration offsetAt(DateTime instant) =>
      tz.TZDateTime.from(instant, location).timeZoneOffset;

  // Match Django by choosing the earlier instant when a time occurs twice.
  final offsets = {
    offsetAt(wallTime.subtract(day)),
    offsetAt(wallTime),
    offsetAt(wallTime.add(day))
  };
  final matches = offsets
      .map(wallTime.subtract)
      .where((instant) =>
          instant.add(offsetAt(instant)).isAtSameMomentAs(wallTime))
      .toList()
    ..sort();
  return matches.firstOrNull;
}

Future<String?> eventDeviceZone() async {
  try {
    final zone = await _calendarPlatform.invokeMethod<String>('deviceTimeZone');
    if (zone != null && _location(zone) != null) return zone;
  } on MissingPluginException {
    // Desktop and widget previews may supply an explicit zone.
  } on PlatformException {
    // Use a known zone name only when it is available on this platform.
  }
  final local = DateTime.now().timeZoneName;
  if (_location(local) != null && (local.contains('/') || local == 'UTC')) {
    return local;
  }
  return null;
}

String eventZoneLabel(String zone) => zone.split('/').last.replaceAll('_', ' ');

DateTime eventDay(DateTime value) =>
    DateTime(value.year, value.month, value.day);

DateTime eventDayOffset(DateTime value, int days) =>
    DateTime(value.year, value.month, value.day + days);

String eventDate(DateTime time, {bool long = false}) =>
    (long ? DateFormat('EEEE, MMMM d') : DateFormat('EEEE, MMM d'))
        .format(time);

String eventRange(CalendarEvent event,
    {String? zone, bool includeDate = false}) {
  final start = event.startsAt;
  final end = event.endsAt;
  if (start == null) return '';
  final local = zone == null ? start.toLocal() : eventWallTime(start, zone);
  final finish = end == null
      ? null
      : zone == null
          ? end.toLocal()
          : eventWallTime(end, zone);
  final time = DateFormat.jm();
  final label = includeDate ? '${eventDate(local, long: true)} · ' : '';
  return '$label${time.format(local)}'
      '${finish == null ? '' : ' – ${eventDay(local) == eventDay(finish) ? '' : '${DateFormat.MMMd().format(finish)} '}${time.format(finish)}'}';
}

String eventRepeat(String frequency, List<int> days) {
  if (frequency == 'none') return 'Does not repeat';
  if (frequency == 'daily') return 'Daily';
  const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  return days.isEmpty
      ? 'Weekly'
      : 'Weekly on ${days.map((day) => weekdays[day]).join(', ')}';
}

String eventAccessLabel(String access) => switch (access) {
      'only_me' => 'Only me',
      'private' => 'Private',
      _ => 'Public',
    };

Future<void> openEventUrl(Uri uri) async {
  if (uri.hasAuthority && (uri.scheme == 'https' || uri.scheme == 'http')) {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
  }
  CLAlerts.show("Couldn't open the link.", type: CLAlertType.error);
}

class EventGlyph extends StatelessWidget {
  const EventGlyph(
      {super.key,
      this.icon = Icons.calendar_month_outlined,
      this.bare = false,
      this.size = 36});

  final IconData icon;
  final bool bare;
  final double size;

  @override
  Widget build(BuildContext context) {
    final glyph = Icon(icon, size: bare ? 28 : 20, color: eventRose(context));
    if (bare) return glyph;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: eventRoseSurface(context),
        borderRadius: BorderRadius.circular(CLRadii.sm),
      ),
      alignment: Alignment.center,
      child: glyph,
    );
  }
}

class EventAvatar extends StatelessWidget {
  const EventAvatar(this.host, {super.key, this.size = 32});
  final EventHost host;
  final double size;

  @override
  Widget build(BuildContext context) => CLAvatar(
        name: host.name,
        src: host.profile,
        size: size,
      );
}

AppBar eventAppBar(BuildContext context, String title,
    {String? subtitle, Widget? action, VoidCallback? onBack}) {
  final p = cl(context);
  final heading = Text(title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
          fontSize: CLType.screenTitle, fontWeight: FontWeight.w700));
  return AppBar(
    backgroundColor: p.surface,
    foregroundColor: p.text,
    titleSpacing: 0,
    leading: BackButton(onPressed: onBack),
    toolbarHeight: subtitle == null ? null : 58,
    title: subtitle == null
        ? heading
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              heading,
              Text(subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: eventText(context, CLType.caption,
                      muted: true, weight: FontWeight.w400))
            ],
          ),
    actions: [
      if (action != null)
        Padding(
          padding: const EdgeInsetsDirectional.only(end: 14),
          child: Center(child: action),
        )
    ],
    bottom: PreferredSize(
      preferredSize: const Size.fromHeight(1),
      child: Divider(height: 1, color: p.border),
    ),
  );
}

class EventSection extends StatelessWidget {
  const EventSection({super.key, this.title, required this.children});
  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => CLCard(
        child: Material(
          type: MaterialType.transparency,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 10,
            children: [
              if (title != null)
                Text(title!, style: eventText(context, CLType.sectionTitle)),
              ...children,
            ],
          ),
        ),
      );
}

TextStyle eventText(BuildContext context, double size,
        {bool muted = false, FontWeight weight = FontWeight.w600}) =>
    TextStyle(
        fontSize: size,
        color: muted ? cl(context).text2 : cl(context).text,
        height: 1.3,
        fontWeight: weight);

class EventInfo extends StatelessWidget {
  const EventInfo(this.icon, this.label,
      {super.key, this.subtitle, this.subtitleContent});
  final IconData icon;
  final String label;
  final String? subtitle;
  final Widget? subtitleContent;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Icon(icon, size: 19, color: cl(context).text2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                Text(label, style: eventText(context, CLType.title)),
                if (subtitleContent != null)
                  subtitleContent!
                else if (subtitle?.isNotEmpty == true)
                  Text(subtitle!,
                      style: eventText(context, CLType.caption,
                          muted: true, weight: FontWeight.w400)),
              ],
            ),
          ),
        ],
      );
}

class EventRow extends StatelessWidget {
  const EventRow({
    super.key,
    required this.title,
    this.titleContent,
    this.subtitle,
    this.leading = const EventGlyph(),
    this.trailing,
    this.onTap,
  });
  final String title;
  final Widget? titleContent;
  final String? subtitle;
  final Widget leading;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(CLRadii.sm),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(
            children: [
              leading,
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 3,
                  children: [
                    titleContent ??
                        Text(title, style: eventText(context, CLType.title)),
                    if (subtitle?.isNotEmpty == true)
                      Text(subtitle!,
                          style: eventText(context, CLType.caption,
                              muted: true, weight: FontWeight.w400)),
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 8),
                trailing!,
              ] else if (onTap != null)
                Icon(Icons.chevron_right, size: 19, color: cl(context).text2),
            ],
          ),
        ),
      );
}

class EventNotice extends StatelessWidget {
  const EventNotice(this.label, {super.key, this.icon = Icons.info_outline});
  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: cl(context).surface2,
          borderRadius: BorderRadius.circular(CLRadii.sm),
        ),
        child: EventInfo(icon, label),
      );
}

class EventStateMessage extends StatelessWidget {
  const EventStateMessage(this.title, {super.key, this.message, this.retry});
  final String title;
  final String? message;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) => EventSection(children: [
        const Align(alignment: Alignment.centerLeft, child: EventGlyph()),
        Text(title, style: eventText(context, CLType.screenTitle)),
        if (message != null)
          Text(message!,
              style: eventText(context, CLType.caption,
                  muted: true, weight: FontWeight.w400)),
        if (retry != null)
          Align(
            alignment: Alignment.centerLeft,
            child: CLBtn(
                label: 'Try again',
                onPressed: retry,
                variant: CLBtnVariant.soft),
          ),
      ]);
}

class EventChoices<T> extends StatelessWidget {
  const EventChoices(
      {super.key,
      required this.values,
      required this.value,
      required this.onChanged,
      this.segmented = false});
  final Map<T, String> values;
  final T value;
  final ValueChanged<T> onChanged;
  final bool segmented;

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final chips = Wrap(
      spacing: 3,
      runSpacing: 3,
      children: [
        for (final item in values.entries)
          Semantics(
            selected: value == item.key,
            button: true,
            child: InkWell(
              onTap: () => onChanged(item.key),
              borderRadius: BorderRadius.circular(CLRadii.xs),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(CLRadii.xs),
                  color: item.key != value
                      ? Colors.transparent
                      : segmented
                          ? p.surface
                          : p.brandSoft,
                ),
                child: Text(item.value,
                    style: eventText(context, CLType.caption,
                            muted: value != item.key)
                        .copyWith(
                      color: value == item.key && !segmented
                          ? dark
                              ? CLColors.brand300
                              : CLColors.brand700
                          : null,
                    )),
              ),
            ),
          ),
      ],
    );
    if (!segmented) return chips;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: p.input,
        borderRadius: BorderRadius.circular(CLRadii.sm),
      ),
      child: chips,
    );
  }
}

Future<T?> showEventSheet<T>(BuildContext context, String title, Widget child,
    {bool tall = false, ValueChanged<BuildContext>? onBack}) {
  final p = cl(context);
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: p.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(CLRadii.lg)),
    ),
    builder: (sheet) => SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheet).height * (tall ? .82 : .68),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(onBack == null ? 16 : 8, 8, 8, 2),
                child: Row(
                  children: [
                    if (onBack != null)
                      BackButton(
                        color: p.text,
                        onPressed: () => onBack(sheet),
                      ),
                    Expanded(
                        child: Text(title,
                            style: eventText(sheet, CLType.screenTitle))),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.pop(sheet),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: p.border),
              Flexible(child: child),
            ],
          ),
        ),
      ),
    ),
  );
}

class EventSheetList extends StatelessWidget {
  const EventSheetList({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: children),
      );
}

/// All searchable choices reset page and discard stale results on a new query.
class EventSearchPicker<T> extends StatefulWidget {
  const EventSearchPicker(
      {super.key,
      required this.load,
      required this.item,
      this.hint,
      this.initialChildren = const [],
      this.empty = 'No results.',
      this.groupRows = false,
      this.sections,
      this.searchMinimum = 0});

  final Future<EventPage<T>> Function(String query, int page) load;
  final Widget Function(BuildContext context, T item) item;
  final String? hint;
  final List<Widget> initialChildren;
  final String empty;
  final int searchMinimum;
  final bool groupRows;
  final Map<String, Iterable<T>> Function(List<T>)? sections;

  @override
  State<EventSearchPicker<T>> createState() => _EventSearchPickerState<T>();
}

class _EventSearchPickerState<T> extends State<EventSearchPicker<T>> {
  String _query = '';
  List<T> _items = [];
  int _page = 1;
  int _version = 0;
  bool _loading = false;
  bool _more = false;
  String? _error;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _search(String query) {
    _version++;
    _debounce?.cancel();
    setState(() {
      _query = query.trim();
      _items = [];
      _page = 1;
      _more = false;
      _error = null;
      _loading = _query.length >= widget.searchMinimum;
    });
    _debounce = Timer(const Duration(milliseconds: 300), _load);
  }

  Future<void> _load() async {
    if (_query.length < widget.searchMinimum) return;
    final version = ++_version;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.load(_query, _page);
      if (!mounted || version != _version) return;
      setState(() {
        _items = [..._items, ...result.items];
        _more = result.more;
        _page++;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || version != _version) return;
      setState(() {
        _error = eventError(error, "Couldn't load results.");
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            if (widget.hint != null)
              CLField(
                placeholder: widget.hint,
                icon: Icons.search,
                onChanged: _search,
              ),
            ...widget.initialChildren,
            if (widget.sections case final sections?) ...[
              for (final group in sections(_items).entries)
                if (group.value.isNotEmpty) ...[
                  Semantics(
                      header: true,
                      child: Text(group.key,
                          style: eventText(context, CLType.caption,
                              muted: true, weight: FontWeight.w700))),
                  for (final item in group.value) widget.item(context, item),
                ],
            ] else if (widget.groupRows && _items.isNotEmpty)
              EventSection(children: [
                for (final (index, item) in _items.indexed) ...[
                  if (index > 0) Divider(height: 1, color: cl(context).border),
                  widget.item(context, item),
                ],
              ])
            else
              for (final item in _items) widget.item(context, item),
            if (_loading)
              const Padding(
                padding: EdgeInsets.all(12),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              EventStateMessage(_error!, retry: _load)
            else if (_more)
              CLBtn(
                  label: 'Load more',
                  onPressed: _load,
                  variant: CLBtnVariant.soft)
            else if (_items.isEmpty && _query.length >= widget.searchMinimum)
              Text(widget.empty,
                  style: eventText(context, CLType.caption, muted: true)),
          ],
        ),
      );
}
