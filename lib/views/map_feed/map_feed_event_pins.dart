import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/map_items_api.dart';
import 'package:chatterloop_app/core/requests/event_api.dart';
import 'package:chatterloop_app/views/calendar/event_widgets.dart';
import 'package:flutter/material.dart';

import 'map_feed_edge_markers.dart';
import 'map_feed_items_controller.dart';
import 'map_feed_place_details.dart';

class MapEventPins extends StatelessWidget {
  const MapEventPins(
      {super.key,
      required this.controller,
      required this.insets,
      required this.rightControls,
      required this.onTap});

  final MapFeedItemsController controller;
  final EdgeInsets insets;
  final List<Rect> rightControls;
  final ValueChanged<MapEventPin> onTap;

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, limits) {
        final viewport = insets.deflateRect(Offset.zero & limits.biggest);
        final palette = cl(context);
        return ValueListenableBuilder(
            valueListenable: controller.projectedEvents,
            builder: (context, pins, _) =>
                Stack(clipBehavior: Clip.none, children: [
                  for (final marker in pins)
                    if (marker.pin.events.isNotEmpty)
                      _pin(context, marker, viewport, palette),
                ]));
      });

  Widget _pin(BuildContext context, ProjectedMapEvent marker, Rect viewport,
      CLPalette palette) {
    final pin = marker.pin;
    final active = controller.selectedEvent?.id == pin.id ||
        controller.routeEvent?.id == pin.id;
    final accent = eventRose(context);
    final edge = (pin.main || active)
        ? mapFeedEdgeMarkerBounds(viewport, marker.point, rightControls)
        : null;
    final bounds = edge ??
        Rect.fromLTWH(marker.point.dx - 18, marker.point.dy - 38, 36, 36);
    final label = pin.events.length == 1
        ? pin.events.first.title
        : '${pin.events.length} events at this place';
    return Positioned.fromRect(
        key: ValueKey('event:${pin.id}'),
        rect: bounds,
        child: Tooltip(
            message: label,
            child: Semantics(
                button: true,
                child: GestureDetector(
                    onTap: () => onTap(pin),
                    child: Opacity(
                        opacity:
                            active ? 1 : pin.opacity * (edge == null ? 1 : .82),
                        child: Stack(clipBehavior: Clip.none, children: [
                          Positioned.fill(
                              child: Material(
                                  elevation: 3,
                                  color: active ? accent : palette.surface,
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      side: BorderSide(
                                          color: active
                                              ? accent
                                              : palette.border)),
                                  child: Icon(Icons.event,
                                      color: active ? palette.surface : accent,
                                      size: 20))),
                          Positioned(
                              bottom: -4,
                              left: -4,
                              child: DecoratedBox(
                                  decoration: BoxDecoration(
                                      color: palette.surface,
                                      shape: BoxShape.circle,
                                      border:
                                          Border.all(color: palette.border)),
                                  child: Padding(
                                      padding: const EdgeInsets.all(2),
                                      child: Icon(
                                          pin.live
                                              ? Icons.play_arrow
                                              : Icons.schedule,
                                          size: 12,
                                          color: accent)))),
                          Positioned(
                              bottom: -4,
                              right: -4,
                              child: CLAvatar(
                                  id: pin.host.entityId ?? pin.id,
                                  name: pin.host.name,
                                  src: pin.host.profile,
                                  kind: pin.host.type == 'user'
                                      ? 'user'
                                      : 'realm',
                                  size: 18)),
                        ]))))));
  }
}

class MapEventPanel extends StatelessWidget {
  const MapEventPanel({
    super.key,
    required this.pin,
    required this.onClose,
    required this.onOpen,
    this.onDirections,
    this.onPlace,
  });

  final MapEventPin pin;
  final VoidCallback onClose;
  final ValueChanged<CalendarEvent> onOpen;
  final VoidCallback? onDirections;
  final VoidCallback? onPlace;

  @override
  Widget build(BuildContext context) {
    if (pin.events.isEmpty) return const SizedBox.shrink();
    final p = cl(context);
    final first = pin.events.first;
    final many = pin.events.length > 1;
    final start = first.startsAt;
    final host = first.host.name;
    final attendance = first.joined
        ? 'Joined'
        : switch (first.attendance) {
            'request_pending' => 'Request pending',
            'invited' => 'Invited',
            _ => 'Not joined',
          };
    final venue = first.venue;
    final venueLabel = venue == null
        ? ''
        : venue.label.isEmpty
            ? venue.address
            : venue.label;

    String eventInfo(CalendarEvent event) => [
          event.status == 'live'
              ? 'In progress'
              : eventRange(event, includeDate: true),
          event.host.name,
        ].where((text) => text.isNotEmpty).join(' · ');

    Widget detail(String text) => Text(text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: p.text2, fontSize: CLType.caption));

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        MapItemHeading(
          icon: Icon(Icons.event, color: eventRose(context), size: 20),
          iconBackground: eventRoseSurface(context),
          title: many ? 'Events at this Place' : first.title,
          titleLines: 2,
          details: [
            if (venueLabel.isNotEmpty) detail(venueLabel),
            if (!many && first.status == 'live') detail('In progress'),
          ],
          trailing: IconButton(
            onPressed: onClose,
            tooltip: 'Close events',
            icon: const Icon(Icons.close, size: 18),
          ),
        ),
        if (!many)
          MapDetailsMetadata(
            summary: host.isEmpty ? null : (label: 'Hosted by', value: host),
            summaryVerticalPadding: 9,
            footer: (label: 'Attendance', value: attendance),
            first: (
              label: 'When',
              value: Text(start == null
                  ? 'Time unavailable'
                  : '${eventDate(start.toLocal(), long: true)}\n${eventRange(first)}'),
            ),
            second: (
              label: 'Event access',
              value: Text(eventAccessLabel(first.access)),
            ),
          )
        else
          for (final event in pin.events)
            EventRow(
              leading: EventGlyph(
                  icon:
                      event.status == 'live' ? Icons.play_arrow : Icons.event),
              title: event.title,
              subtitle: eventInfo(event),
              onTap: () => onOpen(event),
            ),
        if (!many || onDirections != null || onPlace != null)
          Row(
            spacing: 8,
            children: [
              if (!many)
                Expanded(
                  child: EventDetailAction(
                    label: 'View event',
                    onPressed: () => onOpen(first),
                    primary: true,
                  ),
                ),
              if (onDirections != null)
                Expanded(
                  child: EventDetailAction(
                    label: 'Directions',
                    onPressed: onDirections,
                    primary: many,
                  ),
                ),
              if (onPlace != null)
                Expanded(
                  child: EventDetailAction(
                    label: 'View Place',
                    onPressed: onPlace,
                  ),
                ),
            ],
          ),
      ],
    );
  }
}
