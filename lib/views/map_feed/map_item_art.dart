import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:chatterloop_app/core/requests/map_item_icon.dart';
import 'package:flutter/material.dart';

import 'map_palm_tree_icon.dart';

class MapItemRealmBadge extends StatelessWidget {
  const MapItemRealmBadge(this.realmType, {super.key});

  final String realmType;

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    final community = realmType == 'community';
    return Material(
      elevation: 2,
      color: palette.input,
      shape: CircleBorder(side: BorderSide(color: palette.surface, width: 2)),
      child: SizedBox.square(
        dimension: 20,
        child: Icon(community ? Icons.groups_outlined : Icons.flag_outlined,
            color: palette.text3,
            semanticLabel: community ? 'Community' : 'Page',
            size: community ? 15 : 13),
      ),
    );
  }
}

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
