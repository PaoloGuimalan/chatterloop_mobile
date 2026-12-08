import 'package:flutter/widgets.dart';

/// Shared product glyphs, taken from the Scene design's stock web icons.
class PostGlyph extends StatelessWidget {
  const PostGlyph.react({super.key, required this.color, required this.size})
      : _asset = 'post_react_glyph';
  const PostGlyph.comment({super.key, required this.color, required this.size})
      : _asset = 'post_comment_glyph';
  const PostGlyph.share({super.key, required this.color, required this.size})
      : _asset = 'post_share_glyph';
  const PostGlyph.options({super.key, required this.color, required this.size})
      : _asset = 'post_options_glyph';

  final String _asset;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final image = Image.asset('assets/images/$_asset.png',
        width: size,
        height: size,
        color: color,
        colorBlendMode: BlendMode.srcIn,
        excludeFromSemantics: true);
    return _asset == 'post_share_glyph'
        ? Transform.flip(flipX: true, child: image)
        : image;
  }
}
