import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/requests/map_directions_api.dart';
import 'package:flutter/material.dart';

import 'map_feed_edge_markers.dart';
import 'map_feed_items_controller.dart';
import 'map_feed_place_details.dart';
import 'map_item_art.dart';
import 'map_place_icon.dart';

class MapPlacePins extends StatelessWidget {
  const MapPlacePins(
      {super.key,
      required this.controller,
      required this.onTap,
      required this.viewportInsets,
      required this.rightControls,
      this.focused});

  final MapFeedItemsController controller;
  final void Function(MapPlace, bool edge) onTap;
  final EdgeInsets viewportInsets;
  final List<Rect> rightControls;
  final MapPlace? focused;

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, limits) {
        final viewport =
            viewportInsets.deflateRect(Offset.zero & limits.biggest);
        return ValueListenableBuilder(
          valueListenable: controller.projectedPlaces,
          builder: (context, places, _) =>
              Stack(clipBehavior: Clip.none, children: [
            for (final marker in places) _marker(context, viewport, marker),
          ]),
        );
      });

  Widget _marker(
      BuildContext context, Rect viewport, ProjectedMapPlace marker) {
    final place = marker.place;
    final palette = cl(context);
    final selected = focused?.placeId == place.placeId;
    final person = place.realmBookmarks?.people.firstOrNull ??
        place.connectionBookmarks?.people.firstOrNull;
    final count = (place.realmBookmarks?.count ?? 0) +
        (place.connectionBookmarks?.count ?? 0);
    final labels = [
      if (place.isSavedByViewer) 'Saved in Your Places',
      if (person != null)
        'Bookmarked by ${person.name}${count > 1 ? ' and ${count - 1} more' : ''}',
    ];
    final badgeWidth = count > 1 ? 15.0 + '${count - 1}'.length * 6 : 0.0;
    final edge = marker.atEdge
        ? mapFeedEdgeMarkerBounds(viewport, marker.point, rightControls,
            extraRight: badgeWidth)
        : null;
    final anchor = marker.point;
    final bounds =
        edge ?? Rect.fromLTWH(anchor.dx - 18, anchor.dy - 39, 36, 36);
    return Positioned.fromRect(
        key: ValueKey(place.placeId),
        rect: bounds,
        child: Tooltip(
            message: place.name,
            child: Semantics(
              button: true,
              selected: selected,
              label: labels.isEmpty ? null : labels.join(', '),
              child: GestureDetector(
                  onTap: () => onTap(place, edge != null),
                  child: Center(
                      child: Opacity(
                    opacity: edge == null ? 1 : mapFeedEdgeMarkerOpacity,
                    child: SizedBox.square(
                        dimension: 36,
                        child: Stack(clipBehavior: Clip.none, children: [
                          Positioned.fill(
                              child: Material(
                            color: mapPlaceBackground(context),
                            elevation: 3,
                            shape: CircleBorder(
                                side: BorderSide(
                                    color: selected
                                        ? mapPlaceForeground(context)
                                        : palette.surface,
                                    width: 2)),
                            child: MapPlaceIcon(
                                type: place.type,
                                bookmarkIcon: place.bookmarkIcon),
                          )),
                          Positioned(
                              top: -4,
                              right: -4,
                              child: MapPlaceBadge(verified: place.isVerified)),
                          if (place.isSavedByViewer)
                            const Positioned(
                              top: -4,
                              left: -4,
                              child:
                                  ExcludeSemantics(child: PlaceBookmarkBadge()),
                            ),
                          if (person?.realmType == 'community')
                            const Positioned(
                              bottom: -5,
                              left: -5,
                              child: MapItemRealmBadge('community'),
                            ),
                          if (person != null)
                            Positioned(
                              left: 21,
                              bottom: -5,
                              child: ExcludeSemantics(
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    PlaceConnectionAvatar(person),
                                    if (count > 1)
                                      DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: palette.surface,
                                          borderRadius:
                                              BorderRadius.circular(9),
                                          border:
                                              Border.all(color: palette.border),
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 4),
                                          child: Text('+${count - 1}',
                                              style: TextStyle(
                                                  color: palette.text,
                                                  fontSize: 9,
                                                  fontWeight: FontWeight.w700)),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                        ])),
                  ))),
            )));
  }
}
