import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:flutter/material.dart';

enum MapFeedMode {
  casual('Casual', 'Explore the map around you.', Icons.explore_outlined),
  driving(
      'Driving', 'Get extra tools for the road.', Icons.directions_car_filled);

  const MapFeedMode(this.label, this.description, this.icon);

  final String label;
  final String description;
  final IconData icon;
}

class MapFeedModePicker extends StatelessWidget {
  const MapFeedModePicker({
    super.key,
    required this.mode,
    required this.onChanged,
  });

  final MapFeedMode mode;
  final ValueChanged<MapFeedMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = cl(context);
    final buttonRadius = BorderRadius.circular(CLRadii.sm);
    final width = (MediaQuery.sizeOf(context).width - 24).clamp(0.0, 250.0);
    return MenuAnchor(
      alignmentOffset: const Offset(0, 8),
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(palette.surface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(4),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(4)),
        fixedSize: WidgetStatePropertyAll(Size(width, double.infinity)),
        shape: WidgetStatePropertyAll(RoundedRectangleBorder(
          side: BorderSide(color: palette.border),
          borderRadius: BorderRadius.circular(CLRadii.md),
        )),
      ),
      builder: (context, controller, _) => Material(
        color: palette.surface,
        elevation: 2,
        borderRadius: buttonRadius,
        clipBehavior: Clip.antiAlias,
        child: Tooltip(
          message: 'Map mode. ${mode.label}',
          child: InkWell(
            onTap: () =>
                controller.isOpen ? controller.close() : controller.open(),
            child: SizedBox.square(
              dimension: 44,
              child: Icon(mode.icon,
                  size: 21,
                  color: mode == MapFeedMode.driving
                      ? palette.brand
                      : palette.text2),
            ),
          ),
        ),
      ),
      menuChildren: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 7),
          child: Text('Map mode',
              style: TextStyle(
                fontSize: CLType.bodySm,
                fontWeight: FontWeight.w700,
                color: palette.text2,
              )),
        ),
        for (final option in MapFeedMode.values)
          Semantics(
            selected: mode == option,
            child: MenuItemButton(
              onPressed: () => onChanged(option),
              style: ButtonStyle(
                padding: const WidgetStatePropertyAll(
                    EdgeInsets.symmetric(horizontal: 10, vertical: 10)),
                backgroundColor: WidgetStatePropertyAll(
                    mode == option ? palette.brandSoft : Colors.transparent),
                shape: WidgetStatePropertyAll(
                    RoundedRectangleBorder(borderRadius: buttonRadius)),
              ),
              child: Row(
                children: [
                  Icon(option.icon,
                      size: 20,
                      color: mode == option ? palette.brand : palette.text2),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(option.label,
                            style: TextStyle(
                              fontSize: CLType.title,
                              fontWeight: FontWeight.w600,
                              color: palette.text,
                            )),
                        const SizedBox(height: 2),
                        Text(option.description,
                            style: TextStyle(
                              fontSize: CLType.caption,
                              color: palette.text2,
                            )),
                      ],
                    ),
                  ),
                  if (mode == option) ...[
                    const SizedBox(width: 4),
                    Icon(Icons.check_circle, size: 18, color: palette.brand),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}
