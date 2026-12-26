import 'dart:async';
import 'dart:math' as math;

import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/design/widgets.dart';
import 'package:chatterloop_app/core/requests/map_directions_api.dart';
import 'package:chatterloop_app/core/requests/map_items_api.dart';
import 'package:chatterloop_app/core/reusables/widgets/community_name.dart';
import 'package:chatterloop_app/core/reusables/widgets/post/post_tagging.dart'
    show postEntityMarkerSpans;
import 'package:chatterloop_app/models/post_models/post_preview_model.dart'
    show PostPreviewAuthor;
import 'package:chatterloop_app/models/user_models/community_model.dart'
    show Community;
import 'package:chatterloop_app/views/shell/map_feed_tab_bar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import 'map_feed_items_controller.dart';
import 'map_feed_edge_markers.dart';
import 'map_feed_menu.dart';
import 'map_palm_tree_icon.dart';
import 'map_place_icon.dart';

class MapItemArt extends StatelessWidget {
  const MapItemArt(this.item, {super.key, this.size = 21, this.color});
  final MapItemIcon item;
  final double size;
  final Color? color;

  static IconData _glyph(String value) => switch (value) {
        'star' => Icons.star,
        'home' => Icons.home,
        'local_cafe' => Icons.local_cafe,
        'local_parking' => Icons.local_parking,
        'park' => Icons.park,
        'work' => Icons.work,
        'restaurant' => Icons.restaurant,
        'shopping_bag' => Icons.shopping_bag,
        'storefront' => Icons.storefront,
        'content_cut' => Icons.content_cut,
        'terrain' => Icons.terrain,
        'route' => Icons.route,
        'hiking' => Icons.hiking,
        'flag' => Icons.flag,
        'push_pin' => Icons.push_pin,
        'favorite' => Icons.favorite,
        'place' || 'location_on' => Icons.location_on,
        _ => Icons.location_on,
      };

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final tint = color ?? iconTheme.color ?? cl(context).text2;
    final iconColor = tint.withValues(alpha: tint.a * (iconTheme.opacity ?? 1));
    final glyph = item.glyph == 'palm_tree'
        ? MapPalmTreeIcon(size: size, color: iconColor)
        : Icon(_glyph(item.glyph), color: color, size: size);
    final image = item.image;
    if (image == null || image.isEmpty) return glyph;

    // Center loosens the pin or picker tile's constraints. A font glyph has
    // space around its painted shape, so inset image artwork within that size.
    return Center(
      widthFactor: 1,
      heightFactor: 1,
      child: Image.network(
        image,
        width: size * .85,
        height: size * .85,
        fit: BoxFit.contain,
        color: iconColor,
        colorBlendMode: BlendMode.srcIn,
        errorBuilder: (_, __, ___) => glyph,
      ),
    );
  }
}

class MapItemPins extends StatelessWidget {
  const MapItemPins(
      {super.key,
      required this.controller,
      required this.onTap,
      required this.viewportInsets,
      required this.rightControls,
      this.destinationId,
      this.focusedPlaceId});
  final MapFeedItemsController controller;
  final void Function(MapItem, bool edge) onTap;
  final EdgeInsets viewportInsets;
  final List<Rect> rightControls;
  final String? destinationId;
  final String? focusedPlaceId;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final view = Offset.zero & constraints.biggest;
      final viewport = viewportInsets.deflateRect(view);
      return ValueListenableBuilder(
        valueListenable: controller.projected,
        builder: (context, projected, _) {
          bool selected(MapItem item) => item.id == controller.selected?.id ||
              (focusedPlaceId != null && item.place.placeId == focusedPlaceId);
          final markers = [
            ...projected.where((value) => !selected(value.item)),
            ...projected.where((value) => selected(value.item)),
          ];
          return Stack(fit: StackFit.expand, children: [
            for (final marker in markers)
              if (marker.item.id != destinationId)
                _pin(context, marker, selected(marker.item), view,
                    viewport),
          ]);
        },
      );
    });
  }

  Widget _pin(BuildContext context, ProjectedMapItem marker, bool selected,
      Rect view, Rect viewport) {
    final item = marker.item;
    final showOwnerAvatar = item.source.isRealm ||
        (item.source.type == 'user' &&
            item.audience == MapItemAudience.connections &&
            !item.canEdit);
    final realmType = item.source.isRealm ? item.source.realmType : null;
    final realmBadge = switch (realmType) {
      'community' => (
          icon: Icons.groups_outlined,
          label: 'Community',
          size: 15.0,
        ),
      'page' => (icon: Icons.flag_outlined, label: 'Page', size: 13.0),
      _ => null,
    };
    final edge = selected || item.alwaysShowsAtEdge
        ? mapFeedEdgeMarkerBounds(viewport, marker.point, rightControls)
        : null;
    if (edge == null && !view.contains(marker.point)) {
      return const SizedBox.shrink();
    }
    final bounds = edge ??
        Rect.fromLTWH(marker.point.dx - 18, marker.point.dy - 39, 36, 36);
    final palette = cl(context);
    final fill = selected
        ? palette.brand
        : Color.alphaBlend(palette.brandSoft, palette.surface);
    return Positioned.fromRect(
      key: ValueKey(item.id),
      rect: bounds,
      child: Tooltip(
        message: item.place.name,
        child: Semantics(
          button: true,
          selected: selected,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onTap(item, edge != null),
            child: Center(
              child: Opacity(
                opacity: edge == null ? 1 : mapFeedEdgeMarkerOpacity,
                child: SizedBox.square(
                  dimension: 36,
                  child: Stack(clipBehavior: Clip.none, children: [
                    if (edge == null)
                      Positioned(
                        bottom: -3,
                        left: 14,
                        child: Transform.rotate(
                          angle: math.pi / 4,
                          child: Container(
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              color: fill,
                              border: Border.all(
                                  color: palette.surface, width: 1.5),
                            ),
                          ),
                        ),
                      ),
                    Material(
                      elevation: 3,
                      color: fill,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                        side: BorderSide(color: palette.surface, width: 2),
                      ),
                      child: SizedBox.expand(
                        child: MapItemArt(item.icon,
                            color: selected ? Colors.white : palette.brand),
                      ),
                    ),
                    if (realmBadge != null)
                      Positioned(
                        bottom: -4,
                        left: -5,
                        child: Material(
                          elevation: 2,
                          color: palette.input,
                          shape: CircleBorder(
                            side: BorderSide(color: palette.surface, width: 2),
                          ),
                          child: SizedBox.square(
                            dimension: 20,
                            child: Icon(realmBadge.icon,
                                color: palette.text3,
                                semanticLabel: realmBadge.label,
                                size: realmBadge.size),
                          ),
                        ),
                      ),
                    if (item.place.placeId != null)
                      Positioned(top: -4, right: -4,
                        child: MapPlaceBadge(verified: item.place.isVerified)),
                    if (showOwnerAvatar)
                      Positioned(
                        bottom: -4,
                        right: -5,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                              shape: BoxShape.circle, color: palette.surface),
                          child: Padding(
                            padding: const EdgeInsets.all(2),
                            child: _SourceAvatar(item.source, size: 16),
                          ),
                        ),
                      ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SourceAvatar extends StatelessWidget {
  const _SourceAvatar(this.source, {this.size = 22});
  final MapItemSource source;
  final double size;

  @override
  Widget build(BuildContext context) => CLAvatar(
        id: source.handle,
        name: source.name,
        src: source.avatar,
        kind: source.type,
        size: size,
      );
}

class _SourceName extends StatelessWidget {
  const _SourceName(this.source, {this.label, this.style});
  final MapItemSource source;
  final String? label;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    final name = label ?? source.name;
    final textStyle = style ?? DefaultTextStyle.of(context).style;
    final spans = source.realmType == 'community'
        ? communityNameSpans(
            context,
            Community(
                realmId: source.handle,
                entityId: source.id,
                name: name,
                isVerified: source.isVerified),
            style: textStyle,
            scaleWithParagraph: true)
        : [
            TextSpan(text: name),
            ...postEntityMarkerSpans(
              PostPreviewAuthor(
                  entityId: source.id,
                  type: source.type,
                  displayName: name,
                  handle: source.handle,
                  isVerified: source.isVerified,
                  realmType: source.realmType),
              verifiedColor: palette.brand,
              kindColor: palette.text3,
              verifiedSize: 14,
            ),
          ];
    return Text.rich(TextSpan(children: spans),
        style: textStyle, maxLines: 1, overflow: TextOverflow.ellipsis);
  }
}

class MapItemDetails extends StatelessWidget {
  const MapItemDetails({super.key, required this.item, this.onSource});
  final MapItem item;
  final VoidCallback? onSource;

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        if (item.source.isRealm || !item.canEdit)
          Material(
            color: palette.input,
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              onTap: onSource,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                child: Row(spacing: 7, children: [
                  _SourceAvatar(item.source),
                  Expanded(
                      child: _SourceName(item.source,
                          style: const TextStyle(
                              fontSize: CLType.caption,
                              fontWeight: FontWeight.w600))),
                  if (onSource != null)
                    const Icon(Icons.chevron_right, size: 17),
                ]),
              ),
            ),
          ),
        if (item.description.isNotEmpty)
          Text(item.description, style: const TextStyle(fontSize: CLType.body)),
      ],
    );
  }
}

class _ItemPanelHeader extends StatelessWidget {
  const _ItemPanelHeader(
      {required this.title,
      required this.onClose,
      this.subtitle,
      this.icon,
      this.closeLabel,
      this.source});
  final String title;
  final VoidCallback? onClose;
  final Widget? subtitle;
  final IconData? icon;
  final String? closeLabel;
  final MapItemSource? source;

  @override
  Widget build(BuildContext context) => Column(
        spacing: 7,
        children: [
          if (MediaQuery.orientationOf(context) == Orientation.portrait)
            Container(
                width: 32,
                height: 4,
                decoration: BoxDecoration(
                  color: cl(context).border2,
                  borderRadius: BorderRadius.circular(10),
                )),
          Row(spacing: 8, children: [
            if (source case final identity?)
              _SourceAvatar(identity, size: 36)
            else if (icon != null)
              _itemIconTile(
                  context, Icon(icon, size: 20, color: cl(context).brand)),
            Expanded(
                child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                if (source case final identity?)
                  _SourceName(identity,
                      style: const TextStyle(
                        fontSize: CLType.screenTitle,
                        fontWeight: FontWeight.w700,
                      ))
                else
                  Text(title,
                      style: const TextStyle(
                          fontSize: CLType.screenTitle,
                          fontWeight: FontWeight.w700)),
                if (subtitle != null) subtitle!,
              ],
            )),
            IconButton(
                onPressed: onClose,
                tooltip: closeLabel ?? 'Close $title',
                icon: const Icon(Icons.close, size: 19)),
          ]),
        ],
      );
}

Widget _itemIconTile(BuildContext context, Widget icon) => DecoratedBox(
      decoration: BoxDecoration(
          color: cl(context).brandSoft, borderRadius: BorderRadius.circular(9)),
      child: SizedBox.square(dimension: 36, child: icon),
    );

class _ItemSkeleton extends StatelessWidget {
  const _ItemSkeleton();
  @override
  Widget build(BuildContext context) => const Column(
        spacing: 8,
        children: [
          CLSkeleton(width: double.infinity, height: 44),
          CLSkeleton(width: double.infinity, height: 44),
          CLSkeleton(width: double.infinity, height: 44)
        ],
      );
}

class MapItemsPanel extends StatefulWidget {
  const MapItemsPanel({
    super.key,
    required this.api,
    required this.handle,
    required this.source,
    required this.selectedId,
    required this.onSelect,
    required this.onClose,
    required this.onAddPin,
  });

  final MapItemsApi api;
  final String? handle;
  final ValueListenable<MapItemSource?> source;
  final String? selectedId;
  final ValueChanged<MapItem> onSelect;
  final VoidCallback onClose;
  final VoidCallback onAddPin;

  @override
  State<MapItemsPanel> createState() => _MapItemsPanelState();
}

class _MapItemsPanelState extends State<MapItemsPanel> {
  static const _menuMaxHeight = 280.0;
  static const _menuGap = 8.0;
  final List<MapItem> _items = [];
  CancelToken? _request;
  CancelToken? _sourcesRequest;
  List<MapItemSource> _sources = [];
  String _group = 'mine';
  String? _error;
  bool _loading = true;
  bool _loadingSources = false;
  bool _sourcesError = false;
  bool _more = false;
  int _page = 1;
  double _sourceMenuHeight = _menuMaxHeight;

  @override
  void initState() {
    super.initState();
    unawaited(_load(1));
    unawaited(_loadSources());
  }

  Future<void> _loadSources() async {
    _sourcesRequest?.cancel();
    final request = _sourcesRequest = CancelToken();
    setState(() {
      _loadingSources = true;
      _sourcesError = false;
    });
    try {
      final data = await widget.api.sources(request);
      if (mounted && !request.isCancelled) {
        setState(() => _sources = data.realms);
      }
    } catch (_) {
      if (mounted && !request.isCancelled) setState(() => _sourcesError = true);
    } finally {
      if (mounted && !request.isCancelled) {
        setState(() => _loadingSources = false);
      }
    }
  }

  Future<void> _load(int page) async {
    _request?.cancel();
    final request = _request = CancelToken();
    setState(() {
      _error = null;
      _loading = true;
      if (page == 1) {
        _items.clear();
        _more = false;
      }
    });
    try {
      final filter = widget.handle != null
          ? {'handle': widget.handle!}
          : _group == 'mine' || _group == 'shared'
              ? {'scope': _group}
              : {'entity_id': _group};
      final result = await widget.api.list(filter, page, request);
      if (mounted && !request.isCancelled) {
        setState(() {
          _items.addAll(result.items);
          _more = result.more;
          _page = page;
          _loading = false;
        });
      }
    } catch (error) {
      if (mounted && !request.isCancelled) {
        setState(() {
          _error = MapItemsApi.error(error, 'Couldn’t load places.');
          _loading = false;
        });
      }
    }
  }

  void _selectSource(String group) {
    if (group == _group) return;
    setState(() {
      _group = group;
      _page = 1;
    });
    unawaited(_load(1));
  }

  void _toggleSourceMenu(
      BuildContext context, MenuController controller, double width) {
    if (controller.isOpen) {
      controller.close();
      return;
    }
    final box = context.findRenderObject()! as RenderBox;
    final origin = box.localToGlobal(Offset.zero);
    final media = MediaQuery.of(context);
    final safe = media.viewPadding;
    final tabs = MapFeedTabBar.panelLayoutOf(context) == null
        ? 0.0
        : MapFeedTabBar.progressOf(context).value * MapFeedTabBar.barHeight;
    final bottom = media.size.height -
        math.max(safe.bottom + tabs, media.viewInsets.bottom);
    final below = bottom - origin.dy - box.size.height - _menuGap;
    final above = origin.dy - safe.top - 12 - _menuGap;
    final rowHeight =
        math.max(38.0, media.textScaler.scale(CLType.bodySm) * 1.4 + 8);
    final rowCount =
        2 + _sources.length + (_loadingSources || _sourcesError ? 1 : 0);
    final desiredHeight = _loadingSources
        ? _menuMaxHeight
        : math.min(
            _menuMaxHeight,
            rowCount * rowHeight + 8 + (_sources.isEmpty ? 0 : 32),
          );
    final opensAbove = desiredHeight > below && above > below;
    setState(() {
      _sourceMenuHeight =
          (opensAbove ? above : below).clamp(1.0, _menuMaxHeight);
    });

    final minLeft = safe.left + 12;
    final maxLeft =
        math.max(minLeft, media.size.width - safe.right - 12 - width);
    final left = Directionality.of(context) == TextDirection.rtl
        ? origin.dx + box.size.width - width
        : origin.dx;
    controller.open(
        position: Offset(
      left.clamp(minLeft, maxLeft) - origin.dx,
      // At the bottom of the overlay, MenuAnchor places the measured menu
      // immediately above the trigger.
      opensAbove ? media.size.height - origin.dy : box.size.height + _menuGap,
    ));
  }

  Widget _sourceOption(String group, Widget leading, Widget label) {
    final palette = cl(context);
    final selected = _group == group;
    return Semantics(
      selected: selected,
      child: MenuItemButton(
        style: mapFeedMenuItemStyle(palette, selected),
        leadingIcon: SizedBox.square(
          dimension: 22,
          child: Center(child: leading),
        ),
        trailingIcon: selected
            ? Icon(Icons.check_circle, size: 17, color: palette.brand)
            : null,
        onPressed: () => _selectSource(group),
        child: label,
      ),
    );
  }

  Widget _sourcePicker(
      TextStyle labelStyle, String label, MapItemSource? source) {
    final palette = cl(context);
    final safe = MediaQuery.viewPaddingOf(context);
    final width = (MediaQuery.sizeOf(context).width - safe.horizontal - 24)
        .clamp(1.0, 244.0);
    return MenuAnchor(
      useRootOverlay: true,
      crossAxisUnconstrained: false,
      alignmentOffset: const Offset(0, _menuGap),
      reservedPadding: const EdgeInsets.all(12),
      style:
          mapFeedMenuStyle(palette, width: width, maxHeight: _sourceMenuHeight),
      menuChildren: [
        _sourceOption('mine', const Icon(Icons.person, size: 18),
            const Text('Your Places')),
        _sourceOption('shared', const Icon(Icons.groups, size: 18),
            const Text('Shared with you')),
        if (_sources.isNotEmpty) ...[
          mapFeedMenuLabel(context, 'Joined communities'),
          for (final realm in _sources)
            _sourceOption(realm.id, _SourceAvatar(realm), _SourceName(realm)),
        ],
        if (_loadingSources) mapFeedMenuLabel(context, 'Loading communities…'),
        if (_sourcesError)
          MenuItemButton(
            style: mapFeedMenuItemStyle(palette, false),
            onPressed: () => unawaited(_loadSources()),
            child: const Text('Retry loading communities'),
          ),
      ],
      builder: (context, controller, _) => Tooltip(
        message: 'Change Map Items source',
        child: InkWell(
          borderRadius: BorderRadius.circular(CLRadii.sm),
          onTap: () => _toggleSourceMenu(context, controller, width),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(mainAxisSize: MainAxisSize.min, spacing: 3, children: [
              if (source != null) _SourceAvatar(source, size: 17),
              Flexible(
                child: source != null
                    ? _SourceName(source, style: labelStyle)
                    : Text(label,
                        style: labelStyle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
              ),
              Icon(Icons.keyboard_arrow_down, size: 16, color: palette.text2),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _request?.cancel();
    _sourcesRequest?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    final chosenSource =
        _sources.where((source) => source.id == _group).firstOrNull;
    final label = switch (_group) {
      'mine' => 'Your Places',
      'shared' => 'Shared with you',
      _ => 'Joined communities',
    };
    final labelStyle = TextStyle(
        fontSize: CLType.caption,
        color: palette.text2,
        fontWeight: FontWeight.w600);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 9,
      children: [
        if (widget.handle case final handle?)
          ValueListenableBuilder(
            valueListenable: widget.source,
            builder: (context, source, _) {
              final identity = source ??
                  _sources.where((value) => value.handle == handle).firstOrNull;
              return _ItemPanelHeader(
                title: identity?.name ?? handle,
                source: identity,
                closeLabel: 'Close Map Items',
                icon: Icons.map_outlined,
                onClose: widget.onClose,
                subtitle: Text(
                    '${identity?.realmType == 'community' ? 'Community map' : 'Map'} · @$handle',
                    style: labelStyle),
              );
            },
          )
        else
          _ItemPanelHeader(
            title: 'Map Items',
            onClose: widget.onClose,
            icon: Icons.bookmark,
            subtitle: _sourcePicker(labelStyle, label, chosenSource),
          ),
        Wrap(spacing: 6, children: [
          _pill('Places', palette.brand, palette.brandSoft),
          _pill('Routes', palette.text2.withValues(alpha: .62), palette.input),
        ]),
        for (final item in _items)
          Material(
            color: item.id == widget.selectedId
                ? palette.brandSoft
                : palette.surface,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(9),
                side: BorderSide(color: palette.border)),
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              dense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 9),
              minLeadingWidth: 30,
              leading: _itemIconTile(
                  context, MapItemArt(item.icon, color: palette.brand)),
              title: Text(item.place.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: CLType.title, fontWeight: FontWeight.w600)),
              subtitle: item.place.address.isEmpty && item.description.isEmpty
                  ? _SourceName(item.source)
                  : Text(
                      item.place.address.isNotEmpty
                          ? item.place.address
                          : item.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
              trailing: const Icon(Icons.chevron_right, size: 18),
              onTap: () => widget.onSelect(item),
            ),
          ),
        if (_loading) const _ItemSkeleton(),
        if (_error case final error?) ...[
          Text(error, style: TextStyle(color: palette.text2)),
          CLBtn(
              label: 'Try again',
              variant: CLBtnVariant.outline,
              onPressed: () =>
                  unawaited(_load(_items.isEmpty ? 1 : _page + 1))),
        ],
        if (!_loading && _error == null && _items.isEmpty)
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('No places here yet.', style: labelStyle)),
        if (_more && !_loading && _error == null)
          CLBtn(
              label: 'Load more',
              variant: CLBtnVariant.outline,
              onPressed: () => unawaited(_load(_page + 1))),
        if (widget.handle != null &&
            _sources.any(
                (value) => value.handle == widget.handle && value.canCreate))
          CLBtn(
              label: 'Add pin',
              iconL: Icons.add_location_alt_outlined,
              variant: CLBtnVariant.soft,
              onPressed: widget.onAddPin),
      ],
    );
  }

  Widget _pill(String name, Color text, Color background) => Container(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 11),
        decoration: BoxDecoration(
            color: background, borderRadius: BorderRadius.circular(20)),
        child: Text(name,
            style: TextStyle(
                color: text,
                fontWeight: FontWeight.w600,
                fontSize: CLType.caption)),
      );
}

class SaveMapPlacePanel extends StatefulWidget {
  const SaveMapPlacePanel({
    super.key,
    required this.api,
    required this.place,
    this.item,
    this.handle,
    required this.onClose,
    required this.onSaved,
    required this.onDeleted,
  });
  final MapItemsApi api;
  final MapPlace place;
  final MapItem? item;
  final String? handle;
  final VoidCallback onClose;
  final ValueChanged<MapItem> onSaved;
  final VoidCallback onDeleted;

  @override
  State<SaveMapPlacePanel> createState() => _SaveMapPlacePanelState();
}

class _SaveMapPlacePanelState extends State<SaveMapPlacePanel> {
  late final _name = TextEditingController(
      text: widget.item?.place.name ??
          (widget.place.isDroppedPin
              ? ''
              : String.fromCharCodes(widget.place.name.runes.take(120))));
  late final _description =
      TextEditingController(text: widget.item?.description ?? '');
  late final _id = _newId();
  late MapItemAudience _audience =
      widget.item?.audience ?? MapItemAudience.private;
  late MapItemPriority _priority = widget.item?.priority ?? MapItemPriority.low;
  late String _icon = widget.item?.icon.key ?? 'pin';
  MapItemSources? _sources;
  CancelToken? _request;
  String? _owner;
  List<MapItemIcon> _icons = [];
  bool _loading = true;
  bool _busy = false;
  bool _delete = false;
  String? _error;

  String _newId() {
    final random = math.Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex =
        bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    _request?.cancel();
    final request = _request = CancelToken();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final (sources, icons) =
          await (widget.api.sources(request), widget.api.icons(request)).wait;
      if (!mounted || request.isCancelled) return;
      setState(() {
        _sources = sources;
        _icons = [
          if (widget.item case final item?
              when !icons.any((icon) => icon.key == item.icon.key))
            item.icon,
          ...icons,
        ];
        if (widget.item case final item?) {
          _owner = item.source.id;
          if (item.source.isRealm && _priority == MapItemPriority.main) {
            _priority = MapItemPriority.high;
          }
        } else {
          final owner = sources.realms
              .where((source) =>
                  source.canCreate && source.handle == widget.handle)
              .firstOrNull;
          _owner = owner?.id;
          if (owner != null) _audience = MapItemAudience.members;
          if (!_icons.any((icon) => icon.key == _icon) && _icons.isNotEmpty) {
            _icon = _icons.first.key;
          }
        }
        _loading = false;
      });
    } catch (_) {
      if (mounted && !request.isCancelled) {
        setState(() {
          _error = 'Couldn’t load save options.';
          _loading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _request?.cancel();
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy || _name.text.trim().isEmpty) return;
    final onSaved = widget.onSaved;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final item = await widget.api.save(
        place: widget.place,
        requestId: _id,
        name: _name.text.trim(),
        description: _description.text.trim(),
        icon: _icon,
        audience: _audience,
        priority: _priority,
        owner: _owner,
        existing: widget.item,
      );
      onSaved(item);
    } catch (error) {
      if (mounted) {
        setState(() =>
            _error = MapItemsApi.error(error, 'Couldn’t save this place.'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteItem() async {
    final item = widget.item;
    if (item == null || _busy) return;
    final onDeleted = widget.onDeleted;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.delete(item);
      onDeleted();
    } catch (error) {
      if (mounted) {
        setState(() =>
            _error = MapItemsApi.error(error, 'Couldn’t delete this place.'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    final existing = widget.item;
    final sources = _sources;
    final owner = existing?.source ??
        sources?.realms.where((source) => source.id == _owner).firstOrNull;
    final realm = owner?.isRealm ?? false;
    final audiences = realm
        ? [
            MapItemAudience.members,
            if (existing != null || owner!.canSavePrivate)
              MapItemAudience.private
          ]
        : [MapItemAudience.private, MapItemAudience.connections];
    final canSave = !_busy &&
        _name.text.trim().isNotEmpty &&
        (existing != null ||
            owner?.canCreate == true ||
            sources?.personal.canCreate == true);
    final targets = <({String value, MapItemSource? identity, String? label})>[
      if (existing != null)
        (
          value: existing.source.id,
          identity: existing.source,
          label: realm ? null : 'Your map'
        )
      else ...[
        (
          value: '',
          identity:
              sources?.personal.canCreate == true ? sources?.personal : null,
          label:
              sources?.personal.canCreate == true ? 'Your map' : 'Choose a map'
        ),
        if (sources != null)
          for (final source
              in sources.realms.where((source) => source.canCreate))
            (value: source.id, identity: source, label: null),
      ],
    ];
    final selectedTarget = owner ??
        (sources?.personal.canCreate == true ? sources?.personal : null);
    final saveLabel = widget.place.isDroppedPin ? 'Save place' : 'Save Map Item';
    return PopScope(
      canPop: !_busy,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          _ItemPanelHeader(
            title: existing == null ? saveLabel : 'Edit place',
            onClose: _busy ? null : widget.onClose,
            subtitle: Text(
              widget.place.isDroppedPin
                  ? 'Dropped pin · ${widget.place.address}'
                  : widget.place.address.isNotEmpty
                      ? widget.place.address
                      : widget.place.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: CLType.caption, color: palette.text2),
            ),
          ),
          if (_loading) const _ItemSkeleton(),
          if (sources != null) ...[
            _picker(
              label: 'Save to',
              enabled: !_busy && existing == null,
              leading: selectedTarget == null
                  ? const Icon(Icons.map_outlined, size: 18)
                  : Center(
                      widthFactor: 1,
                      child: _SourceAvatar(selectedTarget, size: 31)),
              selection: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Save to',
                      style: TextStyle(
                          fontSize: CLType.caption, color: palette.text2)),
                  if (selectedTarget != null)
                    _SourceName(selectedTarget,
                        label: realm ? null : 'Your map')
                  else
                    const Text('Choose a map'),
                ],
              ),
              options: [
                for (final target in targets)
                  if (target.identity case final identity?)
                    _pickerOption(
                      selected: target.value == (_owner ?? ''),
                      leading: _SourceAvatar(identity),
                      title: _SourceName(identity, label: target.label),
                      detail:
                          identity.isRealm ? 'Community map' : 'Personal map',
                      onPressed: () => setState(() {
                        _owner = target.value.isEmpty ? null : target.value;
                        if (identity.isRealm &&
                            _priority == MapItemPriority.main) {
                          _priority = MapItemPriority.high;
                        }
                        _audience = _owner == null
                            ? MapItemAudience.private
                            : MapItemAudience.members;
                      }),
                    ),
              ],
            ),
            _field(
                'Name',
                TextField(
                    controller: _name,
                    style: const TextStyle(fontSize: CLType.title),
                    enabled: !_busy,
                    maxLength: 120,
                    onChanged: (_) => setState(() {}),
                    decoration: _decoration(hint: 'Name this place'))),
            _field(
                'Description',
                TextField(
                    controller: _description,
                    enabled: !_busy,
                    style: const TextStyle(fontSize: CLType.title),
                    minLines: 2,
                    maxLines: 5,
                    maxLength: 1000,
                    decoration: _decoration(hint: 'Add a note')),
                optional: true),
            _field(
                'Icon',
                GridView.count(
                    crossAxisCount: 6,
                    padding: EdgeInsets.zero,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    crossAxisSpacing: 5,
                    mainAxisSpacing: 5,
                    mainAxisExtent: 41,
                    children: [
                      for (final icon in _icons)
                        Tooltip(
                            message: icon.label,
                            child: Semantics(
                              selected: icon.key == _icon,
                              button: true,
                              child: Material(
                                color: icon.key == _icon
                                    ? palette.brandSoft
                                    : palette.input,
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                    side: BorderSide(
                                        color: icon.key == _icon
                                            ? palette.brand
                                            : palette.border)),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: _busy
                                      ? null
                                      : () => setState(() => _icon = icon.key),
                                  child: MapItemArt(icon,
                                      color: icon.key == _icon
                                          ? palette.brand
                                          : palette.text2),
                                ),
                              ),
                            )),
                    ])),
            _field(
              'Priority',
              _picker(
                label: 'Priority',
                enabled: !_busy,
                selection: Text(_priority.label),
                options: [
                  for (final priority in MapItemPriority.values)
                    if (!realm || priority != MapItemPriority.main)
                      _pickerOption(
                        selected: priority == _priority,
                        title: Text(priority.label),
                        detail: switch (priority) {
                          MapItemPriority.main =>
                            'Visible at any zoom, with an edge marker when off-screen.',
                          MapItemPriority.high =>
                            'Visible at any zoom while this place is in view.',
                          MapItemPriority.scheduled => 'Coming soon.',
                          MapItemPriority.low =>
                            'Uses the usual map visibility.',
                        },
                        onPressed: priority == MapItemPriority.scheduled
                            ? null
                            : () => setState(() => _priority = priority),
                      ),
                ],
              ),
            ),
            _field(
              'Audience',
              _picker(
                label: 'Audience',
                enabled: !_busy,
                leading: Icon(_audienceIcon(_audience), size: 18),
                selection: Text(_audience.label(realm)),
                options: [
                  for (final audience in audiences)
                    _pickerOption(
                      selected: audience == _audience,
                      leading: Icon(_audienceIcon(audience), size: 18),
                      title: Text(audience.label(realm)),
                      detail: switch (audience) {
                        MapItemAudience.private => realm
                            ? 'Visible to community owners and admins.'
                            : 'Only you can see this place.',
                        MapItemAudience.connections =>
                          'Visible to your connections.',
                        MapItemAudience.members =>
                          'Visible to members of this community.',
                      },
                      onPressed: () => setState(() => _audience = audience),
                    ),
                ],
              ),
            ),
          ],
          if (_error case final error?)
            Text(error,
                style:
                    TextStyle(fontSize: CLType.caption, color: palette.text2)),
          if (!_loading && sources == null)
            CLBtn(
                label: 'Try again',
                variant: CLBtnVariant.outline,
                onPressed: () => unawaited(_load())),
          if (sources != null) ...[
            CLBtn(
                label: _busy
                    ? 'Working…'
                    : existing == null
                        ? saveLabel
                        : 'Save changes',
                iconL: Icons.bookmark,
                onPressed: canSave ? () => unawaited(_save()) : null),
            if (existing != null && _delete)
              Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text('Delete this saved place?'),
                    CLBtn(
                        label: 'Cancel',
                        variant: CLBtnVariant.outline,
                        onPressed: _busy
                            ? null
                            : () => setState(() => _delete = false)),
                    CLBtn(
                        label: 'Delete',
                        variant: CLBtnVariant.danger,
                        onPressed:
                            _busy ? null : () => unawaited(_deleteItem())),
                  ])
            else if (existing != null)
              CLBtn(
                  label: 'Delete place',
                  variant: CLBtnVariant.ghost,
                  onPressed:
                      _busy ? null : () => setState(() => _delete = true)),
          ],
        ],
      ),
    );
  }

  Widget _field(String label, Widget child, {bool optional = false}) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 5,
        children: [
          Row(spacing: 6, children: [
            Text(label,
                style: const TextStyle(
                  fontSize: CLType.label,
                  fontWeight: FontWeight.w600,
                )),
            if (optional)
              Text('Optional',
                  style: TextStyle(
                    fontSize: CLType.caption,
                    color: cl(context).text2,
                  )),
          ]),
          child,
        ],
      );

  IconData _audienceIcon(MapItemAudience audience) => switch (audience) {
        MapItemAudience.private => Icons.lock_outline,
        MapItemAudience.connections => Icons.people_outline,
        MapItemAudience.members => Icons.groups_outlined,
      };

  Widget _picker({
    required String label,
    required bool enabled,
    required Widget selection,
    required List<Widget> options,
    Widget? leading,
  }) {
    final palette = cl(context);
    final safe = MediaQuery.viewPaddingOf(context);
    final tabs = MapFeedTabBar.panelLayoutOf(context) == null
        ? 0.0
        : MapFeedTabBar.progressOf(context).value * MapFeedTabBar.barHeight;
    return LayoutBuilder(builder: (context, constraints) {
      return MenuAnchor(
        useRootOverlay: true,
        crossAxisUnconstrained: false,
        alignmentOffset: const Offset(0, 5),
        reservedPadding: EdgeInsets.fromLTRB(safe.left + 12, safe.top + 12,
            safe.right + 12, safe.bottom + tabs + 12),
        style: mapFeedMenuStyle(palette,
            width: constraints.maxWidth, maxHeight: 270),
        menuChildren: options,
        builder: (context, controller, _) => Semantics(
          button: enabled,
          label: label == 'Save to' ? null : label,
          child: InkWell(
            borderRadius: BorderRadius.circular(CLRadii.sm),
            onTap: !enabled || options.isEmpty
                ? null
                : () {
                    if (controller.isOpen) {
                      controller.close();
                    } else {
                      controller.open();
                    }
                  },
            child: InputDecorator(
              decoration:
                  _decoration(leading: leading).copyWith(enabled: enabled),
              child: DefaultTextStyle.merge(
                style: TextStyle(color: palette.text, fontSize: CLType.title),
                child: Row(children: [
                  Expanded(child: selection),
                  if (enabled)
                    Icon(Icons.keyboard_arrow_down,
                        size: 18, color: palette.text2),
                ]),
              ),
            ),
          ),
        ),
      );
    });
  }

  Widget _pickerOption({
    required Widget title,
    required String detail,
    required bool selected,
    VoidCallback? onPressed,
    Widget? leading,
  }) {
    final palette = cl(context);
    return Semantics(
      selected: selected,
      child: MenuItemButton(
        style: mapFeedMenuItemStyle(palette, selected),
        onPressed: onPressed,
        child: Row(spacing: 8, children: [
          if (leading != null) leading,
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 3,
                children: [
                  DefaultTextStyle.merge(
                      style: const TextStyle(fontWeight: FontWeight.w600),
                      child: title),
                  Text(detail,
                      style: TextStyle(
                        color:
                            onPressed == null ? palette.text3 : palette.text2,
                        fontSize: CLType.caption,
                      )),
                ],
              ),
            ),
          ),
          if (selected)
            Icon(Icons.check_circle, size: 17, color: palette.brand),
        ]),
      ),
    );
  }

  InputDecoration _decoration({String? hint, Widget? leading}) {
    final palette = cl(context);
    return InputDecoration(
      hintText: hint,
      counterText: '',
      isDense: true,
      filled: true,
      fillColor: palette.input,
      prefixIcon: leading,
      contentPadding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(9)),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: BorderSide(color: palette.border)),
    );
  }
}
