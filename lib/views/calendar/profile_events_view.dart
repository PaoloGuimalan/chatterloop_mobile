import 'dart:math' as math;

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/redux/store.dart';
import 'package:chatterloop_app/core/requests/event_api.dart';
import 'package:chatterloop_app/views/calendar/event_widgets.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

String _dateLine(ProfileEvent event) {
  final start = event.startsAt?.toLocal();
  final end = event.endsAt?.toLocal();
  if (start == null) return '';
  final clock = DateFormat.jm();
  final nextDay = end != null && eventDay(start) != eventDay(end);
  return '${DateFormat('EEE, MMM d').format(start)} · ${clock.format(start)}'
      '${end == null ? '' : ' – ${nextDay ? '${DateFormat.MMMd().format(end)} · ' : ''}${clock.format(end)}'}';
}

class ProfileEventsWidget extends StatelessWidget {
  const ProfileEventsWidget({super.key, required this.entityId, this.api});

  final String entityId;
  final EventApi? api;

  @override
  Widget build(BuildContext context) {
    if (entityId.isEmpty) return const SizedBox.shrink();
    return StreamBuilder<String>(
      stream: appStore.onChange
          .map((state) => state.userAuth.user.entityId)
          .distinct(),
      initialData: appStore.state.userAuth.user.entityId,
      builder: (context, snapshot) {
        final viewer = snapshot.data ?? '';
        return viewer.isEmpty
            ? const SizedBox.shrink()
            : _ProfileEventsPreview(
                key: ValueKey((entityId, viewer)),
                entityId: entityId,
                api: api);
      },
    );
  }
}

class _ProfileEventsPreview extends StatefulWidget {
  const _ProfileEventsPreview({super.key, required this.entityId, this.api});
  final String entityId;
  final EventApi? api;

  @override
  State<_ProfileEventsPreview> createState() => _ProfileEventsPreviewState();
}

class _ProfileEventsPreviewState extends State<_ProfileEventsPreview> {
  late Future<ProfileEventsPage> _events = _load();

  Future<ProfileEventsPage> _load() async =>
      (widget.api ?? await EventApi.open())
          .profileEvents(widget.entityId, pageSize: 2);

  void _reload() {
    final events = _load();
    setState(() {
      _events = events;
    });
  }

  Future<void> _open(String location) async {
    await context.push<void>(location);
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<ProfileEventsPage>(
        future: _events,
        builder: (context, snapshot) {
          final loading = !snapshot.hasData &&
              snapshot.connectionState != ConnectionState.done;
          return Padding(
            padding: const EdgeInsets.fromLTRB(CLSpacing.contentGutter, 0,
                CLSpacing.contentGutter, CLSpacing.profileSectionGap),
            child: AnimatedSize(
              alignment: Alignment.topCenter,
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              child: ProfileEventsCard(
                events: snapshot.data?.items ?? const [],
                loading: loading,
                onRetry: !loading && snapshot.hasError ? _reload : null,
                onMore: () => _open(
                    '/events/profile/${Uri.encodeComponent(widget.entityId)}'),
                onEvent: (event) => _open(event.location),
              ),
            ),
          );
        },
      );
}

class ProfileEventsCard extends StatelessWidget {
  const ProfileEventsCard(
      {super.key,
      required this.events,
      required this.onMore,
      required this.onEvent,
      this.loading = false,
      this.onRetry});
  final List<ProfileEvent> events;
  final VoidCallback onMore;
  final ValueChanged<ProfileEvent> onEvent;
  final bool loading;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final empty = events.isEmpty && !loading && onRetry == null;
    return CLCard(
      padding: const EdgeInsets.all(1),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(CLRadii.md - 1),
        child: Material(
          color: p.surface,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(11, empty ? 2 : 4, 11, 0),
                child: Row(children: [
                  Icon(Icons.event_outlined,
                      size: 16, color: eventRose(context)),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Expanded(
                          child: Text('Events',
                              style: eventText(context,
                                  empty ? CLType.sectionTitle : CLType.title)),
                        ),
                        TextButton(
                          onPressed: onMore,
                          style: TextButton.styleFrom(
                            padding: EdgeInsets.zero,
                            minimumSize: Size(0, empty ? 36 : 34),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            foregroundColor: dark ? CLColors.brand300 : p.brand,
                          ),
                          child: Text('View more',
                              style: TextStyle(
                                fontSize: empty ? CLType.label : CLType.title,
                                height: empty ? null : 1.3,
                                fontWeight:
                                    empty ? FontWeight.w700 : FontWeight.w600,
                              )),
                        ),
                      ],
                    ),
                  ),
                ]),
              ),
              if (loading)
                const _ProfileEventSkeleton()
              else if (onRetry != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(11, 0, 11, 4),
                  child: Row(children: [
                    Expanded(
                      child: Text('Couldn’t load events',
                          style:
                              eventText(context, CLType.caption, muted: true)),
                    ),
                    TextButton(onPressed: onRetry, child: const Text('Retry')),
                  ]),
                )
              else if (empty)
                Container(
                  constraints: const BoxConstraints(minHeight: 39),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                  decoration: BoxDecoration(
                    color: dark
                        ? const Color(0xff252e3d)
                        : const Color(0xfff8f9fb),
                    border: Border(
                        top: BorderSide(
                            color: dark
                                ? const Color(0xff313b4d)
                                : const Color(0xffdbe2ec))),
                  ),
                  child: Row(children: [
                    Expanded(
                        child: Text('No upcoming events',
                            style: eventText(context, CLType.caption,
                                muted: true))),
                    CustomPaint(
                        size: const Size(30, 24),
                        painter: _CalendarIllustration(dark)),
                  ]),
                )
              else
                Padding(
                  padding: const EdgeInsets.fromLTRB(11, 0, 11, 4),
                  child: Column(children: [
                    for (final (index, event) in events.indexed) ...[
                      if (index > 0) Divider(height: 1, color: p.border),
                      InkWell(
                        onTap: () => onEvent(event),
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 44),
                          padding: index == 0
                              ? const EdgeInsets.only(top: 2, bottom: 8)
                              : const EdgeInsets.symmetric(vertical: 7),
                          child: Row(children: [
                            Expanded(child: _EventText(event)),
                            Icon(Icons.chevron_right, size: 17, color: p.text2),
                          ]),
                        ),
                      ),
                    ],
                  ]),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileEventSkeleton extends StatelessWidget {
  const _ProfileEventSkeleton();

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Loading upcoming events',
        liveRegion: true,
        child: TickerMode(
          enabled: !MediaQuery.disableAnimationsOf(context),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(11, 0, 11, 4),
            child: LayoutBuilder(
              builder: (context, constraints) => SizedBox(
                height: 44,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    CLSkeleton(
                        width: constraints.maxWidth * .43,
                        height: 12,
                        borderRadius: BorderRadius.circular(3.5)),
                    const SizedBox(height: 7),
                    CLSkeleton(
                        width: constraints.maxWidth * .32,
                        height: 9,
                        borderRadius: BorderRadius.circular(3.5)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}

class _CalendarIllustration extends CustomPainter {
  const _CalendarIllustration(this.dark);
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    final line = dark ? const Color(0xff8595ac) : const Color(0xffa5b0c0);
    final back = dark ? const Color(0xff354157) : const Color(0xffdce3ec);
    final paper = dark ? const Color(0xff253146) : const Color(0xfffcfdfe);
    final sheet = RRect.fromRectAndRadius(
        const Rect.fromLTWH(-9, -7, 18, 14), const Radius.circular(3));
    canvas.save();
    canvas.translate(17, 13);
    canvas.rotate(14 * math.pi / 180);
    canvas.drawRRect(sheet, paint..color = back);
    canvas.restore();
    canvas.save();
    canvas.translate(13, 12);
    canvas.rotate(-8 * math.pi / 180);
    canvas.drawRRect(sheet, paint..color = paper);
    canvas.drawRRect(
        sheet,
        paint
          ..color = line
          ..style = PaintingStyle.stroke
          ..strokeWidth = .75);
    canvas.drawLine(const Offset(-5, -8), const Offset(-5, -5), paint);
    canvas.drawLine(const Offset(5, -8), const Offset(5, -5), paint);
    canvas.drawLine(
        const Offset(-6, -2), const Offset(6, -2), paint..color = back);
    paint.style = PaintingStyle.fill;
    for (var row = 0; row < 2; row++) {
      for (var column = 0; column < 3; column++) {
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                Rect.fromLTWH(-6 + 4.5 * column, row * 3.3, 3, 2.1),
                const Radius.circular(.5)),
            paint..color = row == 1 && column == 1 ? line : back);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CalendarIllustration oldDelegate) =>
      oldDelegate.dark != dark;
}

class _EventText extends StatelessWidget {
  const _EventText(this.event, {this.details = false});
  final ProfileEvent event;
  final bool details;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(event.title, style: eventText(context, CLType.title)),
          Text(_dateLine(event),
              style: eventText(context, CLType.caption,
                  muted: true, weight: FontWeight.w400)),
          if (details)
            Text(
                [
                  if (event.venue case final venue? when venue.isNotEmpty)
                    venue,
                  eventAccessLabel(event.access)
                ].join(' · '),
                style: eventText(context, CLType.caption,
                    muted: true, weight: FontWeight.w400)),
        ],
      );
}

class ProfileEventsScreen extends StatefulWidget {
  const ProfileEventsScreen(
      {super.key,
      required this.api,
      required this.entityId,
      required this.onBack});
  final EventApi api;
  final String entityId;
  final VoidCallback onBack;

  @override
  State<ProfileEventsScreen> createState() => _ProfileEventsScreenState();
}

class _ProfileEventsScreenState extends State<ProfileEventsScreen> {
  ProfileEventScope _scope = ProfileEventScope.all;
  List<ProfileEvent> _events = [];
  ProfileEventOwner? _owner;
  String? _error;
  int _page = 1;
  int _retryPage = 1;
  int _generation = 0;
  bool _ongoing = true;
  bool _more = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({int page = 1}) async {
    final generation = ++_generation;
    setState(() {
      _ongoing = true;
      _error = null;
    });
    try {
      final result = await widget.api
          .profileEvents(widget.entityId, scope: _scope, page: page);
      if (!mounted || generation != _generation) return;
      setState(() {
        _owner = result.owner;
        _events = page == 1 ? result.items : [..._events, ...result.items];
        _more = result.more;
        _page = page;
        _ongoing = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = eventError(error, "Couldn't load events.");
        _retryPage = page;
        _ongoing = false;
      });
    }
  }

  void _back() {
    final owner = _owner;
    if (context.canPop() || owner == null || owner.handle.isEmpty) {
      widget.onBack();
      return;
    }
    final prefix = switch (owner.type) {
      'community' => 'communities',
      'page' => 'realm',
      _ => 'user'
    };
    context.go('/$prefix/${Uri.encodeComponent(owner.handle)}');
  }

  @override
  Widget build(BuildContext context) {
    final p = cl(context);
    return CLScreen(
      backgroundColor: p.bg,
      appBar: eventAppBar(context, 'Events',
          onBack: _back,
          action: _owner == null
              ? null
              : CLAvatar(
                  id: _owner!.id,
                  name: _owner!.name,
                  src: _owner!.profile,
                  size: 28)),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: eventGutter,
          children: [
            EventSection(children: [
              EventChoices(
                  values: const {
                    ProfileEventScope.all: 'All',
                    ProfileEventScope.hosted: 'Hosted',
                    ProfileEventScope.joined: 'Joined'
                  },
                  value: _scope,
                  onChanged: (scope) {
                    if (scope == _scope) return;
                    setState(() {
                      _scope = scope;
                      _events = [];
                      _page = 1;
                      _more = false;
                    });
                    _load();
                  }),
              Divider(height: 1, color: p.border),
              if (_ongoing && _events.isEmpty)
                const CLListRowSkeleton(avatarSize: 34)
              else if (_events.isEmpty && _error == null)
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                      color: p.surface2,
                      border: Border.all(color: p.border),
                      borderRadius: BorderRadius.circular(10)),
                  child: Row(children: [
                    Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                            color: p.surface3,
                            borderRadius: BorderRadius.circular(8)),
                        child: Icon(Icons.calendar_month_outlined,
                            size: 19, color: p.text2)),
                    const SizedBox(width: 9),
                    Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          Text('No events to show',
                              style: eventText(context, CLType.sectionTitle)),
                          Text('Hosted and joined events will appear here.',
                              style: eventText(context, CLType.caption,
                                  muted: true, weight: FontWeight.w400)),
                        ])),
                  ]),
                ),
              for (final (index, event) in _events.indexed) ...[
                if (index > 0) Divider(height: 1, color: p.border),
                Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () async {
                        await context.push<void>(event.location);
                        if (mounted) await _load();
                      },
                      child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 7),
                          child: Row(children: [
                            const EventGlyph(),
                            const SizedBox(width: 9),
                            Expanded(child: _EventText(event, details: true)),
                            const SizedBox(width: 5),
                            CLBadge(
                                tone: event.hosted
                                    ? CLBadgeTone.pink
                                    : CLBadgeTone.green,
                                label: event.hosted ? 'Hosted' : 'Joined'),
                            Icon(Icons.chevron_right, size: 16, color: p.text2),
                          ])),
                    )),
              ],
              if (_error case final error?)
                EventStateMessage(error, retry: () => _load(page: _retryPage))
              else if (_more)
                Align(
                    alignment: Alignment.centerLeft,
                    child: CLBtn(
                        label: 'Load more',
                        variant: CLBtnVariant.soft,
                        onPressed:
                            _ongoing ? null : () => _load(page: _page + 1))),
            ]),
          ],
        ),
      ),
    );
  }
}
