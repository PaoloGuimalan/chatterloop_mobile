import 'dart:async';

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/map_directions_api.dart';
import 'package:chatterloop_app/core/requests/map_items_api.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

class MapItemHeading extends StatelessWidget {
  const MapItemHeading({
    super.key,
    required this.icon,
    required this.iconBackground,
    required this.title,
    this.details = const [],
    this.trailing,
    this.titleStyle,
    this.titleLines = 1,
  });

  final Widget icon;
  final Color iconBackground;
  final String title;
  final List<Widget> details;
  final Widget? trailing;
  final TextStyle? titleStyle;
  final int titleLines;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: iconBackground,
              borderRadius: BorderRadius.circular(9),
            ),
            child: SizedBox.square(dimension: 38, child: icon),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                Text(title,
                    style: titleStyle ??
                        const TextStyle(
                            fontSize: CLType.screenTitle,
                            fontWeight: FontWeight.w700),
                    maxLines: titleLines,
                    overflow: TextOverflow.ellipsis),
                ...details,
              ],
            ),
          ),
          if (trailing case final widget?) widget,
        ],
      );
}

class MapItemActions extends StatelessWidget {
  const MapItemActions({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, limits) {
          const spacing = 8.0;
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final minWidth = 139 * scale;
          final columns =
              children.length > 1 && limits.maxWidth >= minWidth * 2 + spacing
                  ? 2
                  : 1;
          final width = (limits.maxWidth - (columns - 1) * spacing) / columns;
          return Wrap(
            spacing: spacing,
            runSpacing: spacing,
            children: [
              for (final child in children)
                SizedBox(width: width, child: child),
            ],
          );
        },
      );
}

class PlaceMetadata extends StatelessWidget {
  const PlaceMetadata(this.place, {super.key, this.includeAddress = false});

  final MapPlace place;
  final bool includeAddress;

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    final type = switch (place.type) {
      MapPlaceType.amenity => 'Point of interest',
      MapPlaceType.building => 'Building',
      MapPlaceType.street => 'Street',
      MapPlaceType.suburb => 'Suburb',
      MapPlaceType.district => 'District',
      MapPlaceType.postcode => 'Postcode',
      MapPlaceType.city => 'City',
      MapPlaceType.county => 'County',
      MapPlaceType.state => 'State / province',
      MapPlaceType.country => 'Country',
      MapPlaceType.unknown => 'Unknown',
    };
    final verified = place.isVerified;
    final accent = verified ? palette.brand : palette.text2;
    final address = includeAddress ? place.address.trim() : '';
    return MapDetailsMetadata(
      summary: address.isEmpty ? null : (label: 'Address', value: address),
      first: (label: 'Place type', value: Text(type)),
      second: (
        label: 'Verification',
        value: Row(spacing: 5, children: [
          Icon(Icons.verified,
              size: 16, color: verified ? palette.brand : palette.text3),
          Flexible(
              child: Text(verified ? 'Verified' : 'Unverified',
                  style: TextStyle(color: accent))),
        ]),
      ),
    );
  }
}

class MapDetailsMetadata extends StatelessWidget {
  const MapDetailsMetadata({
    super.key,
    this.summary,
    this.summaryVerticalPadding = 6,
    this.footer,
    required this.first,
    required this.second,
  });

  final ({String label, String value})? summary;
  final double summaryVerticalPadding;
  final ({String label, String value})? footer;
  final ({String label, Widget value}) first;
  final ({String label, Widget value}) second;

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    final summary = this.summary;
    final footer = this.footer;
    final padding = summary == null ? 8.0 : 6.0;
    final metadata = IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _MetadataField(
            label: first.label,
            verticalPadding: padding,
            child: first.value,
          ),
          _MetadataField(
            label: second.label,
            divider: true,
            verticalPadding: padding,
            child: second.value,
          ),
        ],
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surface2,
        border: Border.all(color: palette.border),
        borderRadius: BorderRadius.circular(CLRadii.sm),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (summary != null)
            _line(palette, summary,
                padding: summaryVerticalPadding,
                border: Border(bottom: BorderSide(color: palette.border))),
          metadata,
          if (footer != null)
            _line(palette, footer,
                padding: 8,
                border: Border(top: BorderSide(color: palette.border))),
        ],
      ),
    );
  }

  Widget _line(CLPalette palette, ({String label, String value}) field,
          {required double padding, required Border border}) =>
      Container(
        padding: EdgeInsets.symmetric(horizontal: 10, vertical: padding),
        decoration: BoxDecoration(border: border),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            Text(field.label,
                style:
                    TextStyle(color: palette.text2, fontSize: CLType.caption)),
            Expanded(
              child: Text(field.value,
                  style: TextStyle(
                      color: palette.text,
                      fontSize: CLType.caption,
                      fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      );
}

class _MetadataField extends StatelessWidget {
  const _MetadataField(
      {required this.label,
      required this.child,
      required this.verticalPadding,
      this.divider = false});

  final String label;
  final Widget child;
  final double verticalPadding;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    return Expanded(
        child: Container(
      padding: EdgeInsets.symmetric(horizontal: 10, vertical: verticalPadding),
      decoration: divider
          ? BoxDecoration(
              border: Border(left: BorderSide(color: palette.border)))
          : null,
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 3,
          children: [
            Text(label,
                style:
                    TextStyle(color: palette.text2, fontSize: CLType.caption)),
            DefaultTextStyle.merge(
              style: TextStyle(
                  color: palette.text,
                  fontSize: CLType.caption,
                  fontWeight: FontWeight.w700),
              child: child,
            ),
          ]),
    ));
  }
}

String _bookmarkCount(int count, bool realms) => realms
    ? '$count ${count == 1 ? 'community' : 'communities'}'
    : '$count ${count == 1 ? 'connection' : 'connections'}';

class PlaceBookmarkDetails extends StatelessWidget {
  const PlaceBookmarkDetails(this.place,
      {super.key, required this.api, this.handle});

  final MapPlace place;
  final MapItemsApi api;
  final String? handle;

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    final realms = place.realmBookmarks;
    final connections = place.connectionBookmarks;
    final groups = [
      if (realms != null && realms.people.isNotEmpty)
        (bookmarks: realms, realms: true),
      if (connections != null && connections.people.isNotEmpty)
        (bookmarks: connections, realms: false),
    ];
    final subjects = [
      if (place.isSavedByViewer)
        (name: 'You', people: const <MapPlaceBookmarker>[]),
      for (final group in groups)
        (
          name: group.bookmarks.count == 1
              ? group.bookmarks.people.first.name
              : _bookmarkCount(group.bookmarks.count, group.realms),
          people: group.bookmarks.people.take(3).toList(),
        ),
    ];
    if (subjects.isEmpty) return const SizedBox.shrink();
    final bold = TextStyle(color: palette.text, fontWeight: FontWeight.w700);
    final menus = [
      if (place.placeId != null)
        for (final group in groups)
          if (group.bookmarks.count > 1) group,
    ];
    final menuButtons = [
      for (final menu in menus)
        _PlaceBookmarkListButton(
          place: place,
          count: menu.bookmarks.count,
          api: api,
          realms: menu.realms,
          handle: menu.realms ? handle : null,
          label: menus.length == 1
              ? 'See all'
              : menu.realms
                  ? 'See communities'
                  : 'See connections',
        ),
    ];
    return DecoratedBox(
      decoration:
          BoxDecoration(border: Border(top: BorderSide(color: palette.border))),
      child: Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              const Text('Bookmarked by',
                  style: TextStyle(
                      fontSize: CLType.caption, fontWeight: FontWeight.w700)),
              Row(spacing: 6, children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(children: [
                      for (final (index, subject) in subjects.indexed) ...[
                        if (index > 0)
                          TextSpan(
                              text: index == subjects.length - 1
                                  ? subjects.length == 3
                                      ? ', and '
                                      : ' and '
                                  : ', '),
                        if (subject.people.isNotEmpty)
                          WidgetSpan(
                              alignment: PlaceholderAlignment.middle,
                              child: ExcludeSemantics(
                                child: Padding(
                                  padding:
                                      const EdgeInsetsDirectional.only(end: 6),
                                  child: SizedBox(
                                    width: subject.people.length * 16 + 4,
                                    height: 20,
                                    child: Stack(children: [
                                      for (final (index, person)
                                          in subject.people.indexed)
                                        Positioned(
                                            left: index * 16,
                                            child:
                                                PlaceConnectionAvatar(person)),
                                    ]),
                                  ),
                                ),
                              )),
                        TextSpan(text: subject.name, style: bold),
                      ],
                      if (subjects.length > 1) const TextSpan(text: '.'),
                    ]),
                    style: TextStyle(
                        color: palette.text2, fontSize: CLType.caption),
                  ),
                ),
                if (menuButtons.length == 1) menuButtons.single,
              ]),
              if (menuButtons.length > 1)
                Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 6,
                        children: menuButtons)),
            ]),
      ),
    );
  }
}

class _PlaceBookmarkListButton extends StatelessWidget {
  const _PlaceBookmarkListButton(
      {required this.place,
      required this.count,
      required this.api,
      required this.realms,
      required this.label,
      this.handle});

  final MapPlace place;
  final int count;
  final MapItemsApi api;
  final bool realms;
  final String label;
  final String? handle;

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    return TextButton(
      style: TextButton.styleFrom(
        foregroundColor: palette.brand,
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 6),
      ),
      onPressed: () => showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: palette.surface,
        constraints: const BoxConstraints(maxWidth: 520),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(CLRadii.lg)),
        ),
        builder: (_) => _PlaceConnectionsSheet(
            place: place,
            count: count,
            api: api,
            realms: realms,
            handle: handle),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(label,
            style: const TextStyle(
                fontSize: CLType.caption, fontWeight: FontWeight.w700)),
        const Icon(Icons.chevron_right, size: 16),
      ]),
    );
  }
}

class PlaceConnectionAvatar extends StatelessWidget {
  const PlaceConnectionAvatar(this.person, {super.key});

  final MapPlaceBookmarker person;

  @override
  Widget build(BuildContext context) => Material(
        color: cl(context).surface,
        elevation: 1,
        shape: const CircleBorder(),
        child: Padding(
          padding: const EdgeInsets.all(2),
          child: CLAvatar(
              id: person.id, name: person.name, src: person.avatar, size: 16),
        ),
      );
}

class _PlaceConnectionsSheet extends StatefulWidget {
  const _PlaceConnectionsSheet(
      {required this.place,
      required this.count,
      required this.api,
      required this.realms,
      this.handle});

  final MapPlace place;
  final int count;
  final MapItemsApi api;
  final bool realms;
  final String? handle;

  @override
  State<_PlaceConnectionsSheet> createState() => _PlaceConnectionsSheetState();
}

class _PlaceConnectionsSheetState extends State<_PlaceConnectionsSheet> {
  final _cancel = CancelToken();
  final _people = <String, MapItemSource>{};
  late int _count = widget.count;
  int _page = 1;
  bool _loading = false;
  bool _error = false;
  bool _more = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      final result = await widget.api.placeBookmarks(
          widget.place.placeId!, _page, _cancel,
          realms: widget.realms, handle: widget.handle);
      if (!mounted || _cancel.isCancelled) return;
      setState(() {
        _count = result.count;
        _more = result.more;
        _people.addEntries(
            result.people.map((person) => MapEntry(person.id, person)));
        _page++;
      });
    } catch (_) {
      if (mounted && !_cancel.isCancelled) setState(() => _error = true);
    } finally {
      if (mounted && !_cancel.isCancelled) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    return ConstrainedBox(
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .68),
      child: Padding(
        padding: EdgeInsets.fromLTRB(12, 8, 12, clSheetBottomGap(context)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
              width: 32,
              height: 4,
              decoration: BoxDecoration(
                  color: palette.border2,
                  borderRadius: BorderRadius.circular(3))),
          Row(children: [
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  const Text('Bookmarked by',
                      style: TextStyle(
                          fontSize: CLType.screenTitle,
                          fontWeight: FontWeight.w700)),
                  Text(
                      '${widget.place.name} · ${_bookmarkCount(_count, widget.realms)}',
                      style: TextStyle(
                          color: palette.text2, fontSize: CLType.caption)),
                ])),
            IconButton(
                tooltip:
                    widget.realms ? 'Close bookmarks' : 'Close connections',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close, size: 18)),
          ]),
          Divider(height: 1, color: palette.border),
          Flexible(
              child: ListView(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  children: [
                for (final person in _people.values) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(spacing: 8, children: [
                      CLAvatar(
                          id: person.id,
                          name: person.name,
                          src: person.avatar,
                          size: 28),
                      Expanded(
                          child: Text(person.name,
                              style: const TextStyle(
                                  fontSize: CLType.bodySm,
                                  fontWeight: FontWeight.w600))),
                    ]),
                  ),
                  Divider(height: 1, color: palette.border),
                ],
                if (_loading)
                  const Padding(
                      padding: EdgeInsets.all(16),
                      child: Center(child: CircularProgressIndicator())),
                if (_error) ...[
                  const Padding(
                      padding: EdgeInsets.only(top: 8),
                      child: Text('Couldn’t load bookmarks.')),
                  CLBtn(
                      label: 'Try again',
                      variant: CLBtnVariant.outline,
                      onPressed: () => unawaited(_load())),
                ],
                if (!_loading && !_error && _people.isEmpty)
                  const Padding(
                      padding: EdgeInsets.all(8),
                      child: Text('No shared bookmarks here.')),
                if (!_loading && !_error && _more)
                  Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: CLBtn(
                          label: 'Load more',
                          variant: CLBtnVariant.outline,
                          onPressed: () => unawaited(_load()))),
              ])),
        ]),
      ),
    );
  }
}
