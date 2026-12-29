import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/map_items_api.dart';
import 'package:chatterloop_app/core/reusables/widgets/event_announcement_card.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'map_feed_edge_markers.dart';
import 'map_feed_items_controller.dart';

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
                      _pin(marker, viewport, palette),
                ]));
      });

  Widget _pin(ProjectedMapEvent marker, Rect viewport, CLPalette palette) {
    final pin = marker.pin;
    final edge = (pin.main || controller.selectedEvent?.id == pin.id)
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
                        opacity: pin.opacity * (edge == null ? 1 : .82),
                        child: Stack(clipBehavior: Clip.none, children: [
                          Positioned.fill(
                              child: Material(
                                  elevation: 3,
                                  color: palette.surface,
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                      side: BorderSide(color: palette.border)),
                                  child: const Icon(Icons.event,
                                      color: eventRose, size: 20))),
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
                                          color: eventRose)))),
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
  const MapEventPanel(
      {super.key, required this.pin, required this.onClose, this.onPlace});

  final MapEventPin pin;
  final VoidCallback onClose;
  final VoidCallback? onPlace;

  @override
  Widget build(BuildContext context) {
    if (pin.events.isEmpty) return const SizedBox.shrink();
    final p = cl(context);
    final first = pin.events.first;
    final many = pin.events.length > 1;
    final material = MaterialLocalizations.of(context);
    String dateLabel(DateTime? at) => at == null
        ? ''
        : '${material.formatMediumDate(at.toLocal())} · ${material.formatTimeOfDay(TimeOfDay.fromDateTime(at.toLocal()))}';
    return Material(
      color: p.surface,
      elevation: 4,
      borderRadius: BorderRadius.circular(CLRadii.md),
      child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
          child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text(many ? 'Events at this Place' : first.title,
                            style: const TextStyle(
                                fontSize: CLType.title,
                                fontWeight: FontWeight.w700)),
                        if (first.venue case final venue?)
                          Text(
                              venue.label.isEmpty ? venue.address : venue.label,
                              style: TextStyle(
                                  color: p.text2, fontSize: CLType.caption)),
                      ])),
                  IconButton(
                      onPressed: onClose,
                      tooltip: 'Close events',
                      icon: const Icon(Icons.close))
                ]),
                if (many) ...[
                  for (final event in pin.events)
                    ListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        leading: Icon(
                            event.status == 'live'
                                ? Icons.play_arrow
                                : Icons.event,
                            color: eventRose),
                        title: Text(event.title),
                        subtitle: Text(
                            '${event.status == 'live' ? 'In progress' : dateLabel(event.startsAt)} · ${event.host.name}'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.push(event.location)),
                ] else
                  Text(
                      first.status == 'live'
                          ? 'In progress'
                          : dateLabel(first.startsAt),
                      style: TextStyle(color: p.text2)),
                Wrap(spacing: 7, children: [
                  if (!many)
                    FilledButton(
                        onPressed: () => context.push(first.location),
                        child: const Text('View event')),
                  if (onPlace != null)
                    OutlinedButton(
                        onPressed: onPlace, child: const Text('View Place')),
                ]),
              ])),
    );
  }
}
