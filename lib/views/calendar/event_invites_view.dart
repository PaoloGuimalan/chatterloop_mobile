import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/event_api.dart';
import 'package:chatterloop_app/views/calendar/event_widgets.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

typedef _InviteSend = Future<void> Function();

Future<bool?> showInvitePeople(
        BuildContext context, EventApi api, CalendarEvent event) =>
    showEventSheet<bool>(
      context,
      'Invite people',
      EventInvitePicker(api: api, event: event),
      tall: true,
    );

class EventInvitePicker extends StatefulWidget {
  const EventInvitePicker({super.key, required this.api, required this.event});
  final EventApi api;
  final CalendarEvent event;

  @override
  State<EventInvitePicker> createState() => _EventInvitePickerState();
}

class _EventInvitePickerState extends State<EventInvitePicker> {
  final _selected = <String, EventContact>{};
  final _target = TextEditingController();
  String? _error;
  bool _sending = false;

  @override
  void dispose() {
    _target.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final typedTarget = _target.text.trim();
    final targets = <({String? id, String label, _InviteSend send})>[
      for (final person in _selected.values)
        (
          id: person.id,
          label: person.name,
          send: () => widget.api.invite(widget.event.id, entityId: person.id)
        ),
      if (typedTarget.isNotEmpty)
        (
          id: null,
          label: typedTarget,
          send: () => widget.api.invite(widget.event.id, target: typedTarget)
        ),
    ];
    if (targets.isEmpty || _sending) return;
    setState(() {
      _sending = true;
      _error = null;
    });
    final errors = <String>[];
    for (final target in targets) {
      try {
        await target.send();
        if (!mounted) return;
        if (target.id case final id?) {
          _selected.remove(id);
        } else if (_target.text.trim() == typedTarget) {
          _target.clear();
        }
      } catch (error) {
        errors.add(
            '${target.label}: ${eventError(error, "Couldn't send the invitation.")}');
      }
    }
    if (!mounted) return;
    if (errors.isEmpty) {
      Navigator.pop(context, true);
    } else {
      setState(() {
        _sending = false;
        _error = errors.join('\n');
      });
    }
  }

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: EventSearchPicker<EventContact>(
              hint: widget.event.host.type == 'community'
                  ? 'Search members'
                  : 'Search people',
              searchMinimum: 1,
              load: (query, page) => widget.api.inviteContacts(query, page,
                  communityEntityId: widget.event.host.type == 'community'
                      ? widget.event.host.entityId
                      : null),
              item: (context, person) => EventRow(
                title: person.name,
                subtitle: person.handle.isEmpty ? null : '@${person.handle}',
                leading: EventAvatar(EventHost(
                    name: person.name, profile: person.profile, type: 'user')),
                trailing: Checkbox(
                  value: _selected.containsKey(person.id),
                  onChanged: _sending ? null : (_) => _toggle(person),
                ),
                onTap: _sending ? null : () => _toggle(person),
              ),
              empty: 'No people found.',
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                CLField(
                  label: 'Or invite by username or email',
                  placeholder: '@username or email',
                  controller: _target,
                  onChanged: (_) => setState(() {}),
                ),
                if (_error != null)
                  EventNotice(_error!, icon: Icons.error_outline),
                Align(
                  alignment: Alignment.centerRight,
                  child: CLBtn(
                    label: _sending ? 'Sending…' : 'Send invitation',
                    iconL: Icons.mail_outline,
                    onPressed: _sending ||
                            (_selected.isEmpty && _target.text.trim().isEmpty)
                        ? null
                        : _send,
                  ),
                ),
              ],
            ),
          ),
        ],
      );

  void _toggle(EventContact person) => setState(() {
        if (_selected.remove(person.id) == null) {
          _selected[person.id] = person;
        }
      });
}

class EventInviteAdminScreen extends StatefulWidget {
  const EventInviteAdminScreen({
    super.key,
    required this.api,
    required this.event,
    this.requests = false,
    this.initialStatus,
  });

  final EventApi api;
  final CalendarEvent event;
  final bool requests;
  final String? initialStatus;

  @override
  State<EventInviteAdminScreen> createState() => _EventInviteAdminScreenState();
}

class _EventInviteAdminScreenState extends State<EventInviteAdminScreen> {
  late String _status =
      widget.initialStatus ?? (widget.requests ? 'pending' : 'all');
  final _working = <String>{};
  String? _message;
  bool _success = false;
  int _revision = 0;

  bool get _isOpen => !widget.event.isOver;
  String get _title => widget.requests ? 'Join requests' : 'Invited people';

  Future<void> _invite() async {
    final sent = await showInvitePeople(context, widget.api, widget.event);
    if (sent != true || !mounted) return;
    setState(() {
      _message = 'Invitation sent.';
      _success = true;
      _revision++;
    });
  }

  Future<void> _decide(EventInvite invite, String action) async {
    if (!_working.add(invite.id)) return;
    setState(() => _message = null);
    try {
      await widget.api.decide(widget.event.id, invite.id, action);
      if (mounted) setState(() => _revision++);
    } catch (error) {
      if (mounted) {
        setState(() {
          _success = false;
          _message = eventError(error, "Couldn't update this invitation.");
        });
      }
    } finally {
      if (mounted) setState(() => _working.remove(invite.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    return CLScreen(
      backgroundColor: cl(context).bg,
      appBar: eventAppBar(context, _title),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: eventGutter.copyWith(bottom: 0),
            child: EventSection(
              children: [
                Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: Text(widget.event.title,
                          style: eventText(context, CLType.sectionTitle)),
                    ),
                    if (!widget.requests && _isOpen)
                      CLBtn(
                          label: 'Invite',
                          iconL: Icons.add,
                          onPressed: _invite,
                          variant: CLBtnVariant.soft,
                          size: CLBtnSize.sm),
                  ],
                ),
                EventChoices(
                  values: const {
                    'all': 'All',
                    'pending': 'Pending',
                    'accepted': 'Accepted',
                    'declined': 'Declined',
                  },
                  value: _status,
                  onChanged: (status) => setState(() => _status = status),
                ),
                if (_message != null)
                  EventNotice(_message!,
                      icon: _success ? Icons.check : Icons.error_outline),
              ],
            ),
          ),
          Expanded(
            child: EventSearchPicker<EventInvite>(
              groupRows: true,
              key: ValueKey('$_status-$_revision'),
              load: (_, page) => widget.api.invitations(
                widget.event.id,
                widget.requests ? 'request' : 'invite',
                _status == 'all' ? null : _status,
                page,
              ),
              item: (context, invite) => _row(invite),
              empty: widget.requests ? 'No join requests.' : 'No invitations.',
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(EventInvite invite) {
    final (label, tone) = switch (invite.status) {
      'accepted' => ('Accepted', CLBadgeTone.green),
      'declined' => ('Declined', CLBadgeTone.pink),
      'revoked' => ('Withdrawn', CLBadgeTone.grey),
      _ => ('Pending', CLBadgeTone.gold),
    };
    final disabled = _working.contains(invite.id);
    final date = invite.createdAt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EventRow(
          title: invite.name,
          leading: EventAvatar(EventHost(
              name: invite.name, profile: invite.profile, type: 'user')),
          subtitle:
              date == null ? null : DateFormat.yMMMd().format(date.toLocal()),
          trailing: CLBadge(label: label, tone: tone),
        ),
        if (_isOpen && invite.status == 'pending')
          Align(
            alignment: Alignment.centerRight,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: 4,
              children: [
                if (widget.requests) ...[
                  CLBtn(
                      label: 'Approve',
                      iconL: Icons.check,
                      variant: CLBtnVariant.soft,
                      size: CLBtnSize.sm,
                      onPressed:
                          disabled ? null : () => _decide(invite, 'approve')),
                  CLBtn(
                      label: 'Decline',
                      variant: CLBtnVariant.ghost,
                      size: CLBtnSize.sm,
                      onPressed:
                          disabled ? null : () => _decide(invite, 'reject')),
                ] else
                  CLBtn(
                      label: 'Withdraw',
                      variant: CLBtnVariant.ghost,
                      size: CLBtnSize.sm,
                      onPressed:
                          disabled ? null : () => _decide(invite, 'revoked')),
              ],
            ),
          ),
      ],
    );
  }
}
