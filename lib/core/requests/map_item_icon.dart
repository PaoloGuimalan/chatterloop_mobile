class MapItemIcon {
  const MapItemIcon(this.key, this.label, this.glyph, this.image);

  factory MapItemIcon.fromJson(Map<String, dynamic> json) => MapItemIcon(
        json['key'] as String,
        json['label'] as String,
        json['glyph'] as String? ?? '',
        json['image_url'] as String?,
      );

  final String key;
  final String label;
  final String glyph;
  final String? image;

  Map<String, Object?> toJson() => {
        'key': key,
        'label': label,
        'glyph': glyph,
        'image_url': image,
      };
}
