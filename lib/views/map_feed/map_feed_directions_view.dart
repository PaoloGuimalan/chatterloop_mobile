import 'dart:math' as math;

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/map_directions_api.dart';
import 'package:chatterloop_app/views/shell/map_feed_tab_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'map_feed_directions_controller.dart';
import 'map_feed_menu.dart';
import 'map_feed_mode_picker.dart';
import 'map_place_icon.dart';

const _casualModes = [
  MapTransport.walk,
  MapTransport.hike,
  MapTransport.transit
];
const _vehicles = [
  MapTransport.car,
  MapTransport.motorcycle,
  MapTransport.scooter
];

IconData _transportIcon(MapTransport mode) => switch (mode) {
      MapTransport.car => Icons.directions_car_filled,
      MapTransport.motorcycle => Icons.two_wheeler,
      MapTransport.scooter => Icons.electric_scooter,
      MapTransport.walk => Icons.directions_walk,
      MapTransport.hike => Icons.hiking,
      MapTransport.transit => Icons.directions_transit,
    };

class MapFeedDirectionsView extends StatefulWidget {
  const MapFeedDirectionsView({
    super.key,
    required this.directions,
    required this.mode,
    required this.tabProgress,
    required this.onModeChanged,
    required this.onStart,
    required this.onEnableLocation,
    required this.onLayout,
    this.itemsPanel,
    this.itemDetails,
    this.placeMetadata,
    this.placeDetails,
    this.onSavePlace,
    this.savePlaceLabel,
    this.bookmarkHeading,
    this.itemIcon,
    this.savingPlace = false,
    this.editingItem = false,
    this.onBack,
    this.onCloseItems,
  });

  final MapFeedDirectionsController directions;
  final MapFeedMode mode;
  final double tabProgress;
  final ValueChanged<MapFeedMode> onModeChanged;
  final VoidCallback onStart;
  final VoidCallback onEnableLocation;
  final ValueChanged<MapFeedPanelLayout> onLayout;
  final Widget? itemsPanel;
  final Widget? itemDetails;
  final Widget? placeMetadata;
  final Widget? placeDetails;
  final Widget? itemIcon;
  final bool savingPlace;
  final VoidCallback? onSavePlace;
  final String? savePlaceLabel;
  final ({String name, String placeName})? bookmarkHeading;
  final VoidCallback? onBack;
  final VoidCallback? onCloseItems;
  final bool editingItem;

  static double landscapeWidth(double availableWidth) => availableWidth <= 0
      ? 0
      : math
          .max(150.0, availableWidth * .43)
          .clamp(0, math.min(326, availableWidth))
          .toDouble();

  @override
  State<MapFeedDirectionsView> createState() => _MapFeedDirectionsViewState();
}

class _MapFeedDirectionsViewState extends State<MapFeedDirectionsView> {
  late final _query = TextEditingController(text: widget.directions.query);
  final _focus = FocusNode(debugLabel: 'Map destination search');
  final _panelKey = GlobalKey();
  MapFeedPanelLayout _lastLayout =
      (height: 0, landscape: false, searching: false);
  bool _measuring = false;

  MapFeedDirectionsController get _directions => widget.directions;

  void _startSearch() {
    if (_query.text.trim().toLowerCase() != _directions.query.toLowerCase()) {
      _query.text = _directions.query;
    }
    _directions.openSearch();
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted && _directions.searching) _focus.requestFocus();
    });
  }

  void _closeSearch() {
    _focus.unfocus();
    _directions.closeSearch();
  }

  void _selectPlace(MapPlace place) {
    _focus.unfocus();
    _directions.selectPlace(place);
  }

  void _measure(bool landscape) {
    if (_measuring) return;
    _measuring = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _measuring = false;
      if (!mounted) return;
      final panel = _panelKey.currentContext?.size;
      final layout = (
        height: panel?.height ?? 0,
        landscape: landscape && panel != null,
        searching: _directions.searching,
      );
      if (_lastLayout != layout) {
        _lastLayout = layout;
        widget.onLayout(layout);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _directions,
      builder: (context, _) => LayoutBuilder(
        builder: (context, limits) {
          final direction = _directions;
          final safe = MediaQuery.viewPaddingOf(context);
          final landscape =
              MediaQuery.orientationOf(context) == Orientation.landscape;
          final keyboard = View.of(context).viewInsets.bottom;
          final left = safe.left + 12.0;
          final right = safe.right + 12.0;
          final top = safe.top + 12.0;
          final width = landscape
              ? MapFeedDirectionsView.landscapeWidth(
                  limits.maxWidth - left - right)
              : math.max(0.0, limits.maxWidth - left - right);
          final tabInset = widget.tabProgress * MapFeedTabBar.barHeight;
          final tabBottomInset = tabInset + safe.bottom * widget.tabProgress;
          final formKeyboard = widget.itemsPanel == null
              ? 0.0
              : MediaQuery.viewInsetsOf(context).bottom;
          final bottomInset = math.max(tabBottomInset, formKeyboard);
          final docked = widget.tabProgress < .01;
          final available = limits.maxHeight - top - 52 - bottomInset;
          final panelHeight = math.max(
              0.0,
              math.min(
                  available,
                  landscape
                      ? available
                      : limits.maxHeight * (widget.savingPlace ? .81 : .56)));
          final searchHeight = math.max(0.0,
              limits.maxHeight - top - 60 - (keyboard > 0 ? 0 : safe.bottom));
          _measure(landscape);
          return PopScope(
            canPop: !direction.searching && widget.itemsPanel == null,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop && direction.searching) {
                _closeSearch();
              } else if (!didPop && widget.itemsPanel != null) {
                widget.onCloseItems?.call();
              }
            },
            child: Stack(
              children: [
                if (!direction.guiding)
                  Positioned(
                    top: top,
                    left: left,
                    width: width,
                    child: direction.searching
                        ? _searchField(context)
                        : _header(context, landscape),
                  ),
                if (direction.searching &&
                    (direction.query.isNotEmpty || direction.searchLoading))
                  Positioned(
                    top: top + 52,
                    left: left,
                    width: width,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: searchHeight),
                      child: _searchResults(context),
                    ),
                  ),
                if (direction.guiding)
                  Positioned(
                    top: top,
                    left: left,
                    width: width,
                    child: _instruction(context),
                  ),
                if (!direction.searching &&
                    (widget.itemsPanel != null || direction.showPanel))
                  Positioned(
                    bottom: bottomInset + (landscape && !docked ? 8 : 0),
                    left: landscape ? left : 0,
                    width: landscape ? width : null,
                    right: landscape ? null : 0,
                    child: NotificationListener<SizeChangedLayoutNotification>(
                      onNotification: (_) {
                        _measure(landscape);
                        return false;
                      },
                      child: SizeChangedLayoutNotifier(
                        child: ConstrainedBox(
                          key: _panelKey,
                          constraints: BoxConstraints(maxHeight: panelHeight),
                          child: _surface(
                            context,
                            radius: landscape
                                ? const BorderRadius.all(Radius.circular(14))
                                : const BorderRadius.vertical(
                                    top: Radius.circular(18)),
                            child: SingleChildScrollView(
                              key: ValueKey(widget.savingPlace
                                  ? 'save-place'
                                  : widget.itemsPanel == null
                                      ? 'directions'
                                      : 'items-list'),
                              primary: false,
                              padding: EdgeInsets.fromLTRB(
                                landscape ? 12 : left,
                                landscape ? 14 : 12,
                                landscape ? 12 : right,
                                10 + safe.bottom * (1 - widget.tabProgress),
                              ),
                              child: widget.itemsPanel ??
                                  _panel(context, landscape),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _surface(BuildContext context,
      {required Widget child,
      BorderRadius radius = const BorderRadius.all(Radius.circular(10))}) {
    return Material(
      color: cl(context).surface,
      borderRadius: radius,
      elevation: 3,
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }

  Widget _header(BuildContext context, bool landscape) {
    final place = _directions.destination;
    final searchLabel =
        place?.isDroppedPin == true || widget.editingItem
            ? null
            : place?.name;
    final palette = cl(context);
    return Row(
      spacing: 8,
      children: [
        if (widget.onBack != null)
          _surface(context,
              child: IconButton(
                tooltip: 'Back',
                onPressed: widget.onBack,
                constraints:
                    const BoxConstraints.tightFor(width: 44, height: 44),
                icon: const Icon(Icons.arrow_back, size: 19),
              )),
        MapFeedModePicker(mode: widget.mode, onChanged: widget.onModeChanged),
        Expanded(
          child: _surface(
            context,
            child: InkWell(
              onTap: _startSearch,
              child: SizedBox(
                height: 44,
                child: LayoutBuilder(builder: (context, constraints) {
                  if (constraints.maxWidth < 59) {
                    return Tooltip(
                      message: 'Search for a place',
                      child: Icon(Icons.search, size: 19, color: palette.text2),
                    );
                  }
                  return Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    child: Row(
                      spacing: 6,
                      children: [
                        Icon(Icons.search, size: 19, color: palette.text2),
                        Expanded(
                          child: Text(
                            searchLabel ?? 'Search for a place',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: CLType.label,
                              fontWeight: FontWeight.w600,
                              color: searchLabel == null
                                  ? palette.text2
                                  : palette.text,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ),
            ),
          ),
        ),
        _transportMenu(context, compact: landscape),
        if (!landscape) const SizedBox(width: 44),
      ],
    );
  }

  Widget _searchField(BuildContext context) {
    final palette = cl(context);
    return Row(
      spacing: 8,
      children: [
        _surface(context,
            child: IconButton(
              onPressed: _closeSearch,
              tooltip: 'Close search',
              icon: const Icon(Icons.arrow_back, size: 21),
              constraints: const BoxConstraints.tightFor(width: 44, height: 44),
            )),
        Expanded(
          child: _surface(
            context,
            child: SizedBox(
              height: 44,
              child: TextField(
                controller: _query,
                focusNode: _focus,
                textInputAction: TextInputAction.search,
                maxLength: 250,
                onChanged: _directions.typeQuery,
                onSubmitted: (value) =>
                    _directions.typeQuery(value, submit: true),
                style: TextStyle(fontSize: CLType.title, color: palette.text),
                decoration: InputDecoration(
                  counterText: '',
                  isDense: true,
                  hintText: 'Search for a place',
                  filled: false,
                  prefixIcon:
                      Icon(Icons.search, size: 19, color: palette.text2),
                  suffixIcon: IconButton(
                    onPressed: () {
                      _query.clear();
                      _directions.typeQuery('');
                      _focus.requestFocus();
                    },
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.close, size: 18),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: palette.border),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderSide: BorderSide(color: palette.brand, width: 2),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _searchResults(BuildContext context) {
    final palette = cl(context);
    final direction = _directions;
    final loading = direction.searchLoading;
    final suggested = direction.places.where((place) => place.placeId != null);
    final other = direction.places.where((place) => place.placeId == null);
    final groups = {
      'Suggested places': suggested,
      suggested.isNotEmpty ? 'More places' : 'Places': other,
    };
    return _surface(
      context,
      radius: const BorderRadius.all(Radius.circular(14)),
      child: ListView(
        primary: false,
        shrinkWrap: true,
        padding: const EdgeInsets.all(8),
        children: [
          if (loading) ...[
            _searchHeading(context, 'Searching places…', loading: true),
            for (var row = 0; row < 3; row++) _searchSkeleton(context),
          ],
          if (!loading && direction.places.isEmpty)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(direction.searchError ?? 'No matching places.',
                  style:
                      TextStyle(color: palette.text2, fontSize: CLType.bodySm)),
            ),
          if (direction.searchError != null)
            TextButton(
              onPressed: () => direction.typeQuery(_query.text, submit: true),
              child: const Text('Retry'),
            ),
          for (final group in groups.entries)
            if (group.value.isNotEmpty) ...[
              _searchHeading(context, group.key),
              for (final place in group.value) _searchResult(context, place),
            ],
        ],
      ),
    );
  }

  Widget _searchHeading(BuildContext context, String label,
      {bool loading = false}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
      child: Row(spacing: 8, children: [
        if (loading)
          const SizedBox.square(
            dimension: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(label,
                style: TextStyle(
                    color: cl(context).text2,
                    fontSize: CLType.caption,
                    fontWeight: FontWeight.w700)),
          ),
        ),
      ]),
    );
  }

  Widget _searchResult(BuildContext context, MapPlace place) {
    final palette = cl(context);
    return InkWell(
      onTap: () => _selectPlace(place),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
        child: Row(
          spacing: 9,
          children: [
            SizedBox.square(
              dimension: 32,
              child: place.placeId == null
                  ? DecoratedBox(
                      decoration: BoxDecoration(
                          color: palette.brandSoft,
                          borderRadius: BorderRadius.circular(8)),
                      child: place.type == MapPlaceType.unknown
                          ? Icon(Icons.location_on,
                              color: palette.brand, size: 17)
                          : MapPlaceIcon(
                              type: place.type, size: 18, color: palette.brand),
                    )
                  : Stack(clipBehavior: Clip.none, children: [
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                              color: mapPlaceBackground(context),
                              borderRadius: BorderRadius.circular(8)),
                          child: MapPlaceIcon(
                              type: place.type,
                              size: 18,
                              bookmarkIcon: place.personalBookmarkIcon),
                        ),
                      ),
                      Positioned(
                          top: -3,
                          right: -3,
                          child: MapPlaceBadge(verified: place.isVerified)),
                    ]),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(place.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: CLType.title, fontWeight: FontWeight.w600)),
                  if (place.address != place.name)
                    Text(place.address,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: CLType.caption, color: palette.text2)),
                ],
              ),
            ),
            Icon(Icons.chevron_right, size: 17, color: palette.text2),
          ],
        ),
      ),
    );
  }

  Widget _searchSkeleton(BuildContext context) {
    final palette = cl(context);
    Widget placeholder(double width, double height) => Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
              color: palette.input, borderRadius: BorderRadius.circular(6)),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
      child: Row(spacing: 9, children: [
        placeholder(32, 32),
        Expanded(child: LayoutBuilder(builder: (context, layout) {
          final width = math.min(120.0, layout.maxWidth);
          return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 5,
              children: [
                placeholder(width, 7),
                placeholder(width * 86 / 120, 7)
              ]);
        })),
      ]),
    );
  }

  Widget _transportMenu(BuildContext context, {required bool compact}) {
    final palette = cl(context);
    final driving = widget.mode == MapFeedMode.driving;
    final selected = _directions.transport;
    return MenuAnchor(
      crossAxisUnconstrained: false,
      reservedPadding: const EdgeInsets.all(12),
      style: mapFeedMenuStyle(palette, width: _menuWidth(context)),
      menuChildren: [
        mapFeedMenuLabel(context, driving ? 'Vehicle' : 'You are on a'),
        for (final mode in driving ? _vehicles : _casualModes)
          MenuItemButton(
            leadingIcon: Icon(_transportIcon(mode), size: 19),
            trailingIcon: mode == selected
                ? Icon(Icons.check_circle, size: 17, color: palette.brand)
                : null,
            style: mapFeedMenuItemStyle(palette, mode == selected),
            onPressed: () => _directions.setTransport(mode),
            child: Text(mode.label),
          ),
      ],
      builder: (context, controller, _) => _surface(
        context,
        child: Tooltip(
          message:
              '${driving ? 'Vehicle' : 'Casual transport'}: ${selected.label}',
          child: InkWell(
            onTap: () => _toggleMenu(context, controller),
            child: SizedBox(
              width: compact ? 49 : 54,
              height: 44,
              child:
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(_transportIcon(selected), color: palette.brand, size: 21),
                Icon(Icons.keyboard_arrow_down, color: palette.brand, size: 16),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  Widget _options(BuildContext context) {
    final palette = cl(context);
    return MenuAnchor(
      useRootOverlay: true,
      crossAxisUnconstrained: false,
      reservedPadding: const EdgeInsets.all(12),
      style: mapFeedMenuStyle(palette, width: _menuWidth(context)),
      menuChildren: [
        mapFeedMenuLabel(context, 'Route options'),
        for (final option in MapAvoid.values
            .where((option) => option.appliesTo(_directions.transport)))
          ListenableBuilder(
            listenable: _directions,
            builder: (context, _) {
              final active = _directions.avoid.contains(option);
              return MenuItemButton(
                closeOnActivate: false,
                trailingIcon: active
                    ? Icon(Icons.check_circle, size: 17, color: palette.brand)
                    : null,
                style: mapFeedMenuItemStyle(palette, active),
                onPressed: () => _directions.toggleAvoid(option),
                child: Text(option.label),
              );
            },
          ),
      ],
      builder: (context, controller, _) => IconButton(
        tooltip: 'Route options',
        onPressed: () => _toggleMenu(context, controller, preferAbove: true),
        style: IconButton.styleFrom(
            backgroundColor: palette.surface2,
            minimumSize: const Size(34, 34),
            padding: const EdgeInsets.all(7),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
        icon: Icon(Icons.tune, size: 18, color: palette.text2),
      ),
    );
  }

  double _menuWidth(BuildContext context) => math.min(
        176.0,
        math.max(
            1.0,
            MediaQuery.sizeOf(context).width -
                MediaQuery.viewPaddingOf(context).horizontal -
                24),
      );

  void _toggleMenu(BuildContext context, MenuController controller,
      {bool preferAbove = false}) {
    if (controller.isOpen) {
      controller.close();
      return;
    }
    final anchor = context.findRenderObject() as RenderBox;
    final origin = anchor.localToGlobal(Offset.zero);
    final safe = MediaQuery.viewPaddingOf(context);
    final screen = MediaQuery.sizeOf(context);
    final width = _menuWidth(context);
    final minLeft = safe.left + 12.0;
    final maxLeft = math.max(minLeft, screen.width - safe.right - 12 - width);
    final anchorStart = Directionality.of(context) == TextDirection.ltr
        ? origin.dx
        : origin.dx + anchor.size.width - width;
    final left = anchorStart.clamp(minLeft, maxLeft);
    // At the bottom of its overlay, MenuAnchor uses the measured menu height
    // to place the popover above the button or fit it within the screen.
    final top =
        preferAbove ? screen.height - origin.dy : anchor.size.height + 6;
    controller.open(position: Offset(left - origin.dx, top));
  }

  Widget _panel(BuildContext context, bool landscape) {
    final direction = _directions;
    final palette = cl(context);
    final route = direction.route;
    final destination = direction.destination!;
    final driving = widget.mode == MapFeedMode.driving;
    if (direction.guiding || direction.arrived) return _guidancePanel(context);
    if (!direction.directionsRequested || direction.resumeAvailable) {
      final title = widget.bookmarkHeading?.name ?? destination.name;
      final subtitle = widget.bookmarkHeading?.placeName ?? destination.address;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          Row(spacing: 8, children: [
            DecoratedBox(
              decoration: BoxDecoration(
                  color: destination.placeId == null
                      ? palette.brandSoft
                      : mapPlaceBackground(context),
                  borderRadius: BorderRadius.circular(9)),
              child: SizedBox.square(
                  dimension: 38,
                  child: widget.itemIcon ??
                      Icon(
                          destination.isDroppedPin
                              ? Icons.push_pin
                              : Icons.flag,
                          color: palette.brand,
                          size: 20)),
            ),
            Expanded(
                child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(
                        fontSize: CLType.screenTitle,
                        fontWeight: FontWeight.w700),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
                if (subtitle.isNotEmpty && subtitle != title)
                  Text(subtitle,
                      style: TextStyle(
                          fontSize: CLType.caption, color: palette.text2),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
              ],
            )),
            IconButton(
                tooltip: direction.resumeAvailable
                    ? 'Discard saved trip'
                    : 'Close place',
                onPressed: direction.clearDestination,
                icon: const Icon(Icons.close, size: 18)),
          ]),
          if (direction.resumeAvailable && !direction.hasPosition)
            const Text('Enable location to resume this trip.'),
          if (widget.itemDetails != null) widget.itemDetails!,
          if (widget.placeMetadata != null) widget.placeMetadata!,
          Row(spacing: 8, children: [
            Expanded(
                child: CLBtn(
              label: !direction.resumeAvailable
                  ? 'Directions'
                  : direction.hasPosition
                      ? 'Resume trip'
                      : 'Enable location',
              iconL: Icons.directions,
              onPressed: !direction.resumeAvailable
                  ? direction.requestDirections
                  : direction.hasPosition
                      ? widget.onStart
                      : widget.onEnableLocation,
            )),
            if (!direction.resumeAvailable && widget.onSavePlace != null)
              Expanded(
                  child: CLBtn(
                label: widget.savePlaceLabel ??
                    (widget.editingItem
                        ? 'Edit place'
                        : destination.isDroppedPin
                            ? 'Save place'
                            : 'Bookmark'),
                iconL:
                    widget.editingItem ? Icons.bookmark : Icons.bookmark_border,
                variant: CLBtnVariant.soft,
                onPressed: widget.onSavePlace,
              )),
          ]),
          if (widget.placeDetails case final details?) details,
        ],
      );
    }
    final compact =
        driving && !direction.expanded && !landscape && route != null;
    final avoid = direction.avoid;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: landscape ? 5 : 7,
      children: [
        if (!landscape)
          Center(
              child: Container(
                  width: 32,
                  height: 4,
                  decoration: BoxDecoration(
                      color: palette.border,
                      borderRadius: BorderRadius.circular(5)))),
        Row(
          spacing: 4,
          children: [
            Expanded(
                child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(destination.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: CLType.screenTitle,
                        fontWeight: FontWeight.w700)),
                Text(
                    driving
                        ? '${direction.transport.label} · From your location'
                        : 'From your location',
                    style: TextStyle(
                        fontSize: CLType.caption, color: palette.text2)),
              ],
            )),
            if (!compact) _options(context),
            IconButton(
              tooltip: 'Close directions',
              onPressed: direction.clearDestination,
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.close, size: 18, color: palette.text2),
            ),
          ],
        ),
        if (!driving)
          Row(
            spacing: 5,
            children: [
              for (final option in _casualModes)
                Expanded(
                    child: _pill(context, option.label,
                        icon: _transportIcon(option),
                        active: direction.transport == option,
                        onTap: () => direction.setTransport(option))),
            ],
          ),
        if (avoid.isNotEmpty)
          Wrap(spacing: 5, runSpacing: 4, children: [
            for (final option in avoid)
              _pill(context, option.label, active: true),
          ]),
        if (!direction.hasPosition)
          Row(
            spacing: 8,
            children: [
              const Expanded(child: Text('Enable location to get directions.')),
              TextButton(
                  onPressed: widget.onEnableLocation,
                  child: const Text('Enable')),
            ],
          )
        else if (direction.routeLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 7),
            child: Row(spacing: 9, children: [
              SizedBox.square(
                  dimension: 15,
                  child: CircularProgressIndicator(strokeWidth: 2)),
              Text('Finding routes…'),
            ]),
          )
        else if (direction.routeError != null)
          Row(spacing: 8, children: [
            Expanded(child: Text(direction.routeError!)),
            TextButton(
                onPressed: direction.retryRoute, child: const Text('Retry')),
          ])
        else if (route != null) ...[
          if (compact)
            Row(children: [
              Expanded(child: _overviewEstimate(context, route)),
              _startButton(),
            ])
          else if (driving || direction.routes.length > 1)
            for (var index = 0; index < direction.routes.length; index++)
              _routeRow(context, direction.routes[index], index, landscape)
          else
            _overviewEstimate(context, route),
          if (compact)
            Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => direction.setExpanded(true),
                  icon: const Icon(Icons.route, size: 18),
                  label: Text(direction.routes.length > 1
                      ? 'See ${direction.routes.length} routes'
                      : 'Route details'),
                ))
          else
            _startButton(),
        ],
      ],
    );
  }

  Widget _startButton() => CLBtn(
        label: 'Start',
        iconL: Icons.near_me,
        onPressed: _directions.canStart ? widget.onStart : null,
      );

  Widget _pill(BuildContext context, String label,
      {IconData? icon, required bool active, VoidCallback? onTap}) {
    final palette = cl(context);
    final color = active ? palette.brand : palette.text2;
    return Material(
      color: active ? palette.brandSoft : palette.surface2,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 3,
            children: [
              if (icon != null) Icon(icon, size: 15, color: color),
              Flexible(
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: CLType.meta,
                          color: color,
                          fontWeight: FontWeight.w600))),
            ],
          ),
        ),
      ),
    );
  }

  Widget _routeRow(
      BuildContext context, MapRoute route, int index, bool landscape) {
    final palette = cl(context);
    final selected = index == _directions.selected;
    return Semantics(
      selected: selected,
      child: Material(
        color: selected ? palette.brandSoft : palette.surface,
        shape: RoundedRectangleBorder(
            side: BorderSide(color: selected ? palette.brand : palette.border),
            borderRadius: BorderRadius.circular(9)),
        child: InkWell(
          borderRadius: BorderRadius.circular(9),
          onTap: () => _directions.selectRoute(index),
          child: Padding(
            padding: EdgeInsets.symmetric(
                horizontal: 8, vertical: landscape ? 5 : 7),
            child: Row(spacing: 7, children: [
              Icon(
                  selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                  size: 17,
                  color: selected ? palette.brand : palette.text2),
              Expanded(
                  child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(route.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: CLType.label, fontWeight: FontWeight.w700)),
                  Text(_routeFeatures(route),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: CLType.meta, color: palette.text2)),
                ],
              )),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(_eta(route.seconds),
                    style: const TextStyle(
                        fontSize: CLType.sectionTitle,
                        fontWeight: FontWeight.w700)),
                Text(_distance(route.meters),
                    style:
                        TextStyle(fontSize: CLType.meta, color: palette.text2)),
              ]),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _overviewEstimate(BuildContext context, MapRoute route) => Tooltip(
        message: 'Show route overview',
        child: InkWell(
          onTap: () => _directions.selectRoute(_directions.selected),
          child: _estimate(context, route),
        ),
      );

  Widget _estimate(BuildContext context, MapRoute route) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_eta(route.seconds),
              style: const TextStyle(
                  fontSize: CLType.screenTitle, fontWeight: FontWeight.w700)),
          Text('${_distance(route.meters)} · ${_routeFeatures(route)}',
              style: TextStyle(
                  fontSize: CLType.caption, color: cl(context).text2)),
        ],
      );

  Widget _instruction(BuildContext context) {
    final palette = cl(context);
    final direction = _directions;
    final step = direction.currentStep;
    final icon = switch (step?.maneuver) {
      'turn_left' || 'slight_left' || 'sharp_left' => Icons.turn_left,
      'turn_right' || 'slight_right' || 'sharp_right' => Icons.turn_right,
      'u_turn' => Icons.u_turn_left,
      'roundabout' => Icons.roundabout_right,
      'arrive' => Icons.location_on,
      _ => Icons.straight,
    };
    return _surface(
      context,
      radius: const BorderRadius.all(Radius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(spacing: 9, children: [
          Container(
            width: 37,
            height: 37,
            decoration: BoxDecoration(
                color: palette.brandSoft,
                borderRadius: BorderRadius.circular(9)),
            child: Icon(icon, color: palette.brand, size: 24),
          ),
          Expanded(
              child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                  direction.rerouting
                      ? 'Finding a new route…'
                      : direction.guidanceNotice ??
                          step?.instruction ??
                          'Continue on the route',
                  style: const TextStyle(
                      fontSize: CLType.sectionTitle,
                      fontWeight: FontWeight.w700)),
              if (direction.metersToNextStep case final distance?)
                Text(
                    'In ${_distance(distance)} · ${direction.nextStep!.instruction}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: CLType.caption, color: palette.text2)),
            ],
          )),
        ]),
      ),
    );
  }

  Widget _guidancePanel(BuildContext context) {
    final direction = _directions;
    final route = direction.route!;
    final palette = cl(context);
    final remaining = direction.remainingFraction;
    return Row(spacing: 9, children: [
      Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(direction.destination!.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: CLType.title, fontWeight: FontWeight.w700)),
        Text(
            direction.arrived
                ? 'You’ve arrived'
                : _eta(route.seconds * remaining),
            style: const TextStyle(
                fontSize: CLType.hero, fontWeight: FontWeight.w700)),
        if (!direction.arrived)
          Text('${_distance(route.meters * remaining)} remaining',
              style: TextStyle(fontSize: CLType.caption, color: palette.text2)),
      ])),
      TextButton.icon(
        onPressed: direction.endGuidance,
        icon: const Icon(Icons.close, size: 17),
        label: Text(direction.arrived ? 'Done' : 'End route'),
      ),
    ]);
  }

  static String _routeFeatures(MapRoute route) =>
      '${route.hasTolls ? 'Has tolls' : 'No tolls'}${route.usesFerry ? ' · Uses ferry' : ''}';

  static String _distance(double meters) => meters < 1000
      ? '${meters.round()} m'
      : '${(meters / 1000).toStringAsFixed(1)} km';

  static String _eta(double seconds) {
    final minutes = math.max(1, (seconds / 60).round());
    return minutes < 60
        ? '$minutes min'
        : '${minutes ~/ 60} hr ${minutes % 60} min';
  }

  @override
  void dispose() {
    _query.dispose();
    _focus.dispose();
    super.dispose();
  }
}
