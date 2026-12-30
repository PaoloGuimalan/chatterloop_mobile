import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/event_api.dart';
import 'package:chatterloop_app/core/reusables/widgets/notification_row.dart';
import 'package:chatterloop_app/core/reusables/widgets/paginated_scroll.dart';
import 'package:chatterloop_app/core/utils/date_words.dart';
import 'package:chatterloop_app/core/utils/sse_events.dart';
import 'package:chatterloop_app/models/user_models/realm_model.dart';
import 'package:chatterloop_app/views/calendar/event_widgets.dart';
import 'package:flutter/material.dart';

class EventMembersScreen extends StatefulWidget {
  const EventMembersScreen({super.key, required this.api, required this.event});

  final EventApi api;
  final CalendarEvent event;

  @override
  State<EventMembersScreen> createState() => _EventMembersScreenState();
}

class _EventMembersScreenState extends State<EventMembersScreen> {
  int _revision = 0;
  bool _removing = false;
  String? _error;

  Future<void> _remove(RealmPerson member, String name) async {
    final confirmed = await showEventSheet<bool>(
        context,
        'Remove member',
        EventSheetList(children: [
          Text('Remove $name from this event?'),
          Builder(
              builder: (sheet) => EventDetailAction(
                    label: 'Remove',
                    primary: true,
                    onPressed: () => Navigator.pop(sheet, true),
                  )),
        ]));
    if (confirmed != true || !mounted || _removing) return;
    setState(() {
      _removing = true;
      _error = null;
    });
    try {
      await widget.api.removeMember(widget.event.id, member.memberId);
      if (mounted) setState(() => _revision++);
    } catch (error) {
      if (mounted) {
        setState(
            () => _error = eventError(error, "Couldn't remove this member."));
      }
    } finally {
      if (mounted) setState(() => _removing = false);
    }
  }

  @override
  Widget build(BuildContext context) => CLScreen(
        backgroundColor: cl(context).bg,
        appBar: eventAppBar(context, 'Joined members'),
        body: EventSearchPicker<RealmPerson>(
          key: ValueKey(_revision),
          groupRows: true,
          hint: 'Search joined members',
          load: (search, page) =>
              widget.api.members(widget.event.id, search, page),
          initialChildren: [if (_error != null) EventNotice(_error!)],
          empty: 'No joined members found.',
          item: (context, member) {
            final name =
                member.displayName.isEmpty ? member.handle : member.displayName;
            return EventRow(
              title: name,
              subtitle: member.handle.isEmpty ? null : '@${member.handle}',
              leading: CLAvatar(
                id: member.entityId,
                name: member.displayName,
                src: member.profile,
                kind: member.entityType,
                size: 36,
              ),
              trailing: member.role == 'owner'
                  ? const CLBadge(label: 'Host', tone: CLBadgeTone.pink)
                  : member.canRemove
                      ? CLBtn(
                          label: 'Remove',
                          variant: CLBtnVariant.ghost,
                          size: CLBtnSize.sm,
                          onPressed:
                              _removing ? null : () => _remove(member, name),
                        )
                      : null,
            );
          },
        ),
      );
}

class EventNotificationsScreen extends StatefulWidget {
  const EventNotificationsScreen({
    super.key,
    required this.api,
    required this.event,
    this.onBack,
  });

  final EventApi api;
  final CalendarEvent event;
  final VoidCallback? onBack;

  @override
  State<EventNotificationsScreen> createState() =>
      _EventNotificationsScreenState();
}

class _EventNotificationsScreenState extends State<EventNotificationsScreen> {
  final _items = <EventNotification>[];
  final _working = <String>{};
  int _generation = 0;
  int _page = 1;
  int _retryPage = 1;
  int? _count;
  bool _loading = false;
  bool _more = false;
  String? _loadError;
  String? _actionError;

  @override
  void initState() {
    super.initState();
    eventNotificationChanges.addListener(_onNotificationsChanged);
    _load();
  }

  @override
  void dispose() {
    eventNotificationChanges.removeListener(_onNotificationsChanged);
    super.dispose();
  }

  void _onNotificationsChanged() {
    if (eventNotificationChanges.value?.eventId == widget.event.id) _load();
  }

  Future<void> _load({int page = 1}) async {
    if (page > 1 && (_loading || !_more)) return;
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final result = await widget.api.notifications(widget.event.id, page);
      if (!mounted || generation != _generation) return;
      setState(() {
        if (page == 1) _items.clear();
        final ids = _items.map((item) => item.id).toSet();
        _items.addAll(result.items.where((item) => ids.add(item.id)));
        _count = result.count;
        _more = result.more;
        _page = page;
        _loading = false;
      });
      if (result.activityRevision case final revision?) {
        try {
          await widget.api.acknowledgeNotifications(widget.event.id, revision,
              result.items.map((item) => item.id).toList());
        } catch (error) {
          if (mounted && generation == _generation) {
            setState(() => _actionError = eventError(
                error, "Couldn't mark event notifications as read."));
          }
        }
      }
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _retryPage = page;
        _loadError = eventError(error, "Couldn't load event notifications.");
      });
    }
  }

  Future<void> _decide(EventNotification item, String action) async {
    final request = item.requestId;
    if (request == null || !_working.add(request)) return;
    setState(() => _actionError = null);
    try {
      await widget.api.decide(widget.event.id, request, action);
      if (mounted) await _load();
    } catch (error) {
      if (mounted) {
        setState(() => _actionError =
            eventError(error, "Couldn't update this join request."));
      }
    } finally {
      if (mounted) setState(() => _working.remove(request));
    }
  }

  @override
  Widget build(BuildContext context) => CLScreen(
        backgroundColor: cl(context).bg,
        appBar: AppBar(
          leading: widget.onBack == null
              ? null
              : BackButton(onPressed: widget.onBack),
          title: const Text('Notifications'),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: CLSpacing.contentGutter),
              child: Center(child: CLCountPill(count: _count)),
            ),
          ],
        ),
        body: RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            key: const PageStorageKey('event-notifications'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: eventGutter,
            children: [
              if (_actionError case final error?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: EventNotice(error, icon: Icons.error_outline),
                ),
              if (_items.isEmpty && _loading)
                for (var index = 0; index < 4; index++)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 10),
                    child: CLNotificationRowSkeleton(detail: true),
                  ),
              if (_items.isEmpty && !_loading && _loadError == null)
                const CLSectionEmpty(
                  icon: Icons.notifications_none,
                  title: 'You’re all caught up',
                  subtitle: 'Join requests and event activity appear here.',
                ),
              for (final item in _items)
                Padding(
                  key: ValueKey(item.id),
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _notification(context, item),
                ),
              if (_loadError case final error?)
                EventStateMessage(error, retry: () => _load(page: _retryPage))
              else if (_more)
                CLBtn(
                  label: 'Load more',
                  variant: CLBtnVariant.outline,
                  onPressed: _loading ? null : () => _load(page: _page + 1),
                ),
            ],
          ),
        ),
      );

  Widget _notification(BuildContext context, EventNotification item) {
    final actor = item.actor;
    final palette = cl(context);
    final name = actor?.displayName ?? '';
    final styledName = name.isNotEmpty && item.description.startsWith(name);
    final isRequest = item.type == 'event_join_request';
    final icon = switch (item.type) {
      'event_join_request' => Icons.person_add_outlined,
      'event_member_joined' => Icons.group_add_outlined,
      _ => Icons.event_outlined,
    };
    final meta = [
      if (item.createdAt case final date?) timeSince(date),
      if (isRequest)
        switch (item.requestStatus) {
          'accepted' => 'Approved',
          'declined' => 'Declined',
          'revoked' => 'Withdrawn',
          'pending' => 'Pending',
          _ => 'Join request',
        },
    ];
    final enabled = !_working.contains(item.requestId);
    return Material(
      color: palette.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: palette.border),
        borderRadius: BorderRadius.circular(CLRadii.md),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            SizedBox.square(
              dimension: 44,
              child: Stack(children: [
                CLAvatar(
                  size: 40,
                  id: actor?.entityId,
                  name: actor?.displayName,
                  src: actor?.profile,
                  kind: actor?.entityType ?? 'anonymous',
                ),
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                        color: palette.surface, shape: BoxShape.circle),
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Icon(icon, size: 13, color: eventRose(context)),
                    ),
                  ),
                ),
              ]),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 5,
                children: [
                  Text.rich(
                    TextSpan(children: [
                      if (styledName)
                        TextSpan(
                            text: name,
                            style:
                                const TextStyle(fontWeight: FontWeight.w700)),
                      TextSpan(
                          text: styledName
                              ? item.description.substring(name.length)
                              : item.description),
                    ]),
                    style: TextStyle(
                        fontSize: CLType.bodySm,
                        color: palette.text,
                        height: 1.4),
                  ),
                  if (meta.isNotEmpty)
                    Text(meta.join(' · '),
                        style: TextStyle(
                            fontSize: CLType.meta, color: palette.text3)),
                  if (item.canReview && !widget.event.isOver)
                    Wrap(
                      spacing: 7,
                      runSpacing: 6,
                      children: [
                        EventDetailAction(
                          label: 'Approve',
                          icon: Icons.check,
                          primary: true,
                          onPressed:
                              enabled ? () => _decide(item, 'approve') : null,
                        ),
                        EventDetailAction(
                          label: 'Decline',
                          onPressed:
                              enabled ? () => _decide(item, 'reject') : null,
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
