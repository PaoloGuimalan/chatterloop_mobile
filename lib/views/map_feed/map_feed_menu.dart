import 'package:chatterloop_app/core/design/tokens.dart';
import 'package:flutter/material.dart';

MenuStyle mapFeedMenuStyle(CLPalette palette,
        {required double width, double? maxHeight}) =>
    MenuStyle(
      backgroundColor: WidgetStatePropertyAll(palette.surface),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      padding: const WidgetStatePropertyAll(EdgeInsets.all(4)),
      minimumSize: WidgetStatePropertyAll(Size(width, 0)),
      maximumSize:
          WidgetStatePropertyAll(Size(width, maxHeight ?? double.infinity)),
      shape: WidgetStatePropertyAll(RoundedRectangleBorder(
        side: BorderSide(color: palette.border),
        borderRadius: BorderRadius.circular(CLRadii.md),
      )),
    );

ButtonStyle mapFeedMenuItemStyle(CLPalette palette, bool selected) =>
    MenuItemButton.styleFrom(
      backgroundColor: selected ? palette.brandSoft : null,
      foregroundColor: selected ? palette.brand : palette.text,
      minimumSize: const Size(0, 38),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      textStyle: const TextStyle(fontFamily: 'Inter', fontSize: CLType.bodySm),
    );

Widget mapFeedMenuLabel(BuildContext context, String label) => Padding(
      padding: const EdgeInsets.fromLTRB(9, 4, 9, 3),
      child: Text(label,
          style: TextStyle(
            fontSize: CLType.caption,
            fontWeight: FontWeight.w700,
            color: cl(context).text2,
          )),
    );
