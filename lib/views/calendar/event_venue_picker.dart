import 'dart:async';

import 'package:chatterloop_app/core/configs/mobile_map_feed.dart';
import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/event_api.dart';
import 'package:chatterloop_app/views/calendar/event_widgets.dart';
import 'package:chatterloop_app/views/map_feed/map_feed_style.dart';
import 'package:chatterloop_app/views/map_feed/map_place_icon.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

typedef EventPinMapBuilder = Widget Function(
    LatLng? selected, ValueChanged<LatLng> onTap);

enum _VenueMode { search, saved, pin, remove }

Future<({EventVenue? venue})?> showEventVenuePicker(
  BuildContext context, {
  required EventApi api,
  EventVenue? current,
  EventHost? host,
  EventPinMapBuilder? pinMapBuilder,
}) async {
  while (true) {
    if (!context.mounted) return null;
    final mode = await showEventSheet<_VenueMode>(
      context,
      'Choose a venue',
      Builder(
        builder: (sheet) => EventSheetList(children: [
          EventRow(
            title: 'Search Places',
            subtitle: 'Find an establishment, landmark, or address.',
            leading: const EventGlyph(icon: Icons.search),
            onTap: () => Navigator.pop(sheet, _VenueMode.search),
          ),
          EventRow(
            title: 'Use a saved Map Item',
            subtitle: 'Select a Place or pin you already saved.',
            leading: const EventGlyph(icon: Icons.bookmark_outline),
            onTap: () => Navigator.pop(sheet, _VenueMode.saved),
          ),
          EventRow(
            title: 'Pin on map',
            subtitle: 'Drop a pin at the meeting location.',
            leading: const EventGlyph(icon: Icons.location_on_outlined),
            onTap: () => Navigator.pop(sheet, _VenueMode.pin),
          ),
          if (current != null)
            CLBtn(
              label: 'Remove venue',
              variant: CLBtnVariant.ghost,
              onPressed: () => Navigator.pop(sheet, _VenueMode.remove),
            ),
        ]),
      ),
    );
    if (!context.mounted || mode == null) return null;
    if (mode == _VenueMode.remove) return (venue: null);
    var back = false;
    void goBack(BuildContext sheet) {
      back = true;
      Navigator.pop(sheet);
    }

    final selection = switch (mode) {
      _VenueMode.search => showEventSheet<EventVenue>(
          context,
          'Search Places',
          EventSearchPicker<EventVenue>(
            hint: 'Search for a place',
            searchMinimum: 2,
            load: api.searchPlaces,
            sections: (items) {
              final suggested = items.where((item) => item.placeId != null);
              return {
                'Suggested places': suggested,
                suggested.isNotEmpty ? 'More places' : 'Places':
                    items.where((item) => item.placeId == null),
              };
            },
            item: (sheet, item) => EventRow(
              title: item.label,
              subtitle: item.address == item.label ? null : item.address,
              leading: MapPlaceSearchIcon(
                  type: item.type,
                  suggested: item.placeId != null,
                  verified: item.isVerified,
                  bookmarkIcon: item.personalBookmarkIcon),
              onTap: () => Navigator.pop(sheet, item),
            ),
            empty: 'No Places found.',
          ),
          tall: true,
          onBack: goBack,
        ),
      _VenueMode.saved => showEventSheet<EventVenue>(
          context,
          'Saved Map Items',
          _SavedVenuePicker(api: api, host: host),
          tall: true,
          onBack: goBack,
        ),
      _VenueMode.pin => showEventSheet<EventVenue>(
          context,
          'Pin on map',
          EventPinPicker(current: current, mapBuilder: pinMapBuilder),
          tall: true,
          onBack: goBack,
        ),
      _ => null,
    };
    final venue = await selection;
    if (back) continue;
    return venue == null ? null : (venue: venue);
  }
}

Widget _venueRow(BuildContext context, EventVenue venue) => EventRow(
      title: venue.label,
      subtitle: venue.address,
      leading: const EventGlyph(icon: Icons.location_on_outlined),
      onTap: () => Navigator.pop(context, venue),
    );

class _SavedVenuePicker extends StatefulWidget {
  const _SavedVenuePicker({required this.api, this.host});

  final EventApi api;
  final EventHost? host;

  @override
  State<_SavedVenuePicker> createState() => _SavedVenuePickerState();
}

class _SavedVenuePickerState extends State<_SavedVenuePicker> {
  EventHost? _source;

  Future<void> _selectSource() async {
    final result = await showEventSheet<({EventHost? source})>(
      context,
      'Saved Map Item sources',
      EventSearchPicker<EventHost>(
        load: (_, page) => widget.api.savedSources(page),
        initialChildren: [
          Builder(
              builder: (sheet) => EventRow(
                    title: 'Your Places',
                    leading: const EventGlyph(icon: Icons.bookmark_outline),
                    onTap: () => Navigator.pop(sheet, (source: null)),
                  )),
        ],
        item: (sheet, item) => EventRow(
          title: item.name,
          leading: EventAvatar(item),
          onTap: () => Navigator.pop(sheet, (source: item)),
        ),
      ),
    );
    if (!mounted || result == null) return;
    setState(() => _source = result.source);
  }

  @override
  Widget build(BuildContext context) {
    final host = widget.host;
    final source = _source;
    return EventSearchPicker<EventVenue>(
      key: ValueKey(source?.entityId),
      hint: 'Search saved Map Items',
      load: (search, page) =>
          widget.api.savedVenues(search, page, entityId: source?.entityId),
      initialChildren: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            CLBtn(
              label: source?.name ?? 'Your Places',
              iconR: Icons.keyboard_arrow_down,
              variant: CLBtnVariant.outline,
              size: CLBtnSize.sm,
              onPressed: _selectSource,
            ),
            if (host != null &&
                !host.isProfile &&
                host.entityId != null &&
                host.entityId != source?.entityId)
              CLBtn(
                label: host.name,
                variant: CLBtnVariant.soft,
                size: CLBtnSize.sm,
                onPressed: () => setState(() => _source = host),
              ),
          ],
        ),
      ],
      item: _venueRow,
      empty: 'No saved Map Items found.',
    );
  }
}

class EventPinPicker extends StatefulWidget {
  const EventPinPicker({super.key, this.current, this.mapBuilder});
  final EventVenue? current;
  final EventPinMapBuilder? mapBuilder;

  @override
  State<EventPinPicker> createState() => _EventPinPickerState();
}

class _EventPinPickerState extends State<EventPinPicker> {
  LatLng? _selected;
  late Future<({String style, CameraPosition camera})> _map = _loadMap();
  MapLibreMapController? _controller;
  bool _ready = false;
  Future<void> _markerUpdate = Future.value();
  Circle? _marker;

  @override
  void initState() {
    super.initState();
    final venue = widget.current;
    if (venue?.latitude != null && venue?.longitude != null) {
      _selected = LatLng(venue!.latitude!, venue.longitude!);
    }
  }

  Future<({String style, CameraPosition camera})> _loadMap() async {
    final brightness = Theme.of(context).brightness;
    final position = _selected;
    final style = loadMapFeedStyle(brightness);
    final start = position ?? await _lastKnown();
    return (
      style: await style,
      camera: CameraPosition(
          target: start ?? const LatLng(0, 0), zoom: start == null ? 2 : 15),
    );
  }

  Future<LatLng?> _lastKnown() async {
    try {
      final permission = await Geolocator.checkPermission();
      if (permission != LocationPermission.always &&
          permission != LocationPermission.whileInUse) {
        return null;
      }
      final fix = await Geolocator.getLastKnownPosition();
      return fix == null ? null : LatLng(fix.latitude, fix.longitude);
    } catch (_) {
      return null;
    }
  }

  void _pick(LatLng point) {
    setState(() => _selected = point);
    _paintMarker();
  }

  void _onMapCreated(MapLibreMapController controller) {
    _controller = controller;
    _ready = false;
    _marker = null;
    controller.onFeatureDrag
        .add((point, origin, current, delta, id, annotation, phase) {
      final selected = _selected;
      if (mounted &&
          _controller == controller &&
          selected != null &&
          id == _marker?.id) {
        _pick(selected + delta);
      }
    });
  }

  void _paintMarker() {
    _markerUpdate = _markerUpdate.then((_) async {
      final controller = _controller;
      final selected = _selected;
      if (!_ready || !mounted || controller == null || selected == null) return;
      final options = CircleOptions(
        geometry: selected,
        circleColor: '#AD2353',
        circleRadius: 9,
        circleStrokeColor: '#FFFFFF',
        circleStrokeWidth: 2,
        draggable: true,
      );
      try {
        if (_marker case final marker?) {
          await controller.updateCircle(marker, options);
        } else {
          final marker = await controller.addCircle(options);
          if (mounted && controller == _controller) _marker = marker;
        }
      } catch (_) {
        // The selection remains available if the map is rebuilding.
      }
    });
    unawaited(_markerUpdate);
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    final mapBuilder = widget.mapBuilder;
    final coordinates = selected != null
        ? '${selected.latitude.toStringAsFixed(5)}, ${selected.longitude.toStringAsFixed(5)}'
        : null;
    return EventSheetList(children: [
      if (mapBuilder != null || supportsMobileMapFeed)
        ClipRRect(
          borderRadius: BorderRadius.circular(CLRadii.md),
          child: SizedBox(
            height: 245,
            child: mapBuilder != null
                ? mapBuilder(selected, _pick)
                : FutureBuilder(
                    future: _map,
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return EventStateMessage("Couldn't load the map.",
                            retry: () => setState(() => _map = _loadMap()));
                      }
                      final map = snapshot.data;
                      if (map == null) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      return MapLibreMap(
                        initialCameraPosition: map.camera,
                        styleString: map.style,
                        onMapCreated: _onMapCreated,
                        onStyleLoadedCallback: () {
                          _ready = true;
                          _marker = null;
                          _paintMarker();
                        },
                        onMapClick: (_, location) => _pick(location),
                        gestureRecognizers: {
                          Factory<OneSequenceGestureRecognizer>(
                              EagerGestureRecognizer.new),
                        },
                        rotateGesturesEnabled: false,
                        tiltGesturesEnabled: false,
                        compassEnabled: false,
                      );
                    },
                  ),
          ),
        )
      else
        const EventNotice('The map picker is available on Android and iOS.',
            icon: Icons.map_outlined),
      if (coordinates != null)
        EventInfo(Icons.location_on_outlined, 'Dropped pin',
            subtitle: coordinates),
      if (mapBuilder != null || supportsMobileMapFeed)
        Text(
            selected == null
                ? 'Tap the map to place a pin.'
                : 'Drag the pin or tap the map to move it.',
            style: eventText(context, CLType.caption, muted: true)),
      Align(
        alignment: Alignment.centerRight,
        child: CLBtn(
          label: 'Use this location',
          iconL: Icons.check,
          onPressed: selected == null
              ? null
              : () => Navigator.pop(
                  context,
                  EventVenue(
                    label: 'Dropped pin',
                    address: coordinates!,
                    latitude: selected.latitude,
                    longitude: selected.longitude,
                  )),
        ),
      ),
    ]);
  }
}
