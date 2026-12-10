// ChatterLoop design tokens — mirrors webapp/src/reusables/design/theme.css.
// Two themes (light + dark), brand blue, Inter family, soft surfaces.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class CLColors {
  // Brand
  static const brand = Color(0xFF1C7DEF);
  static const brand600 = Color(0xFF1769D1);
  static const brand700 = Color(0xFF1257B0);
  static const brandSoftLight = Color(0xFFE7F0FE);
  static const brand300 = Color(0xFF9CC2FF);

  // Accents
  static const green = Color(0xFF20BD7C);
  static const greenSoftLight = Color(0xFFE2F7EE);

  // The avatar's "active N minutes ago" pill: an OPAQUE pale green ground and
  // a text weight to sit on it.
  //
  // It cannot reuse greenSoft, which is translucent in dark (0x29) - the pill
  // is drawn ON TOP of the portrait rather than on a surface, so a
  // see-through fill would take its colour from whatever face is behind it.
  //
  // `green` is not the label either: it is only 2.2:1 on the light ground -
  // fine as a shape or an icon, under AA as 9-11px type. Light darkens the
  // label (5.3:1), dark brightens it against a dim ground (7.0:1).
  static const greenPaleLight = Color(0xFFE2F7EE);
  static const greenStrongLight = Color(0xFF12734A);
  static const greenPaleDark = Color(0xFF17352C);
  static const greenStrongDark = Color(0xFF35D494);
  static const gold = Color(0xFFE69500);
  static const goldSoftLight = Color(0xFFFFF2DB);
  // The accent as a LABEL. #E69500 as text measures about 2.2:1 on goldSoft
  // and about 2.8:1 on a light surface, so the accent itself cannot be the
  // label - these are the readable forms, dark on a light surface and light
  // on a dark one. Same two steps --gold-700/--gold-300 carry on the web.
  static const goldTextLight = Color(0xFF8A5A00);
  static const goldTextDark = Color(0xFFFFD489);
  static const pink = Color(0xFFFF5B6B);
  static const pinkSoftLight = Color(0xFFFFE6E9);
  static const online = Color(0xFF2ECC71);

  // Calling - matches webapp/src/styles/styles.css's calls_v2 rules
  // exactly (.div_video_blocks's background, .btn_call_controls_enable's
  // background, .btn_call_controls_end's background) rather than reusing
  // the general palette above, since the call screen is intentionally
  // styled to look identical to webapp's call window regardless of theme.
  static const callTile = Color(0xFF3D4043);
  static const callControlOff = Color(0xFF888888);
  static const callEnd = Color(0xFFFF0000);

  // The rest of the call palette, from the redesign's "3b Active call" and
  // "3g Incoming call" screens. Both are annotated "call palette, UNCHANGED BY
  // THEME" - a call is always dark, on a light phone as much as a dark one,
  // which is why these are fixed colours rather than CLPalette lookups.
  static const callBg = Color(0xFF0B0E14);
  static const callPanel = Color(0xFF151A23);

  /// A control that is ON / neutral. The OFF state uses [callControlOff].
  static const callControl = Color(0xFF1B2230);
  static const callText = Color(0xFFE8EBF1);
  static const callText2 = Color(0xFF99A1B1);
  static const callAccept = Color(0xFF20BD7C);
  static const callSpeakerIcon = Color(0xFFE69500);
  static const callSpeakerBg = Color(0x29E69500); // rgba(230,149,0,.16)
  static const callBrand = Color(0xFF1C7DEF);
  static const callBrandSoft = Color(0x2E1C7DEF); // rgba(28,125,239,.18)
  static const callHomeIndicator = Color(0xFF313C50);

  /// Card radius shared by every panel on the call screens.
  static const double callRadius = 26;

  // Light surfaces
  static const bgLight = Color(0xFFEEF1F5);
  static const surfaceLight = Color(0xFFFFFFFF);
  static const surface2Light = Color(0xFFF6F8FB);
  static const surface3Light = Color(0xFFECEFF3);
  static const inputLight = Color(0xFFEEF1F5);
  static const borderLight = Color(0xFFE3E6EB);
  static const border2Light = Color(0xFFD7DBE2);
  static const textLight = Color(0xFF14161A);
  static const text2Light = Color(0xFF5B606B);
  static const text3Light = Color(0xFF8B909B);

  // Dark surfaces
  static const bgDark = Color(0xFF0B0E14);
  static const surfaceDark = Color(0xFF151A23);
  static const surface2Dark = Color(0xFF1B2230);
  static const surface3Dark = Color(0xFF222A3A);
  static const inputDark = Color(0xFF1B2230);
  static const borderDark = Color(0xFF262F3F);
  static const border2Dark = Color(0xFF313C50);
  static const textDark = Color(0xFFE8EBF1);
  static const text2Dark = Color(0xFF99A1B1);
  static const text3Dark = Color(0xFF6B7488);
}

/// The app's type scale. Every piece of UI text picks a step from here instead
/// of an ad-hoc literal.
///
/// The steps are the ones the redesigned Notifications screen established, and
/// the rest of the app was unified onto them - before this the app used ~21
/// distinct sizes (9, 10, 10.5, 11, 11.5, 12, 12.5, 13, 13.5, 14, 14.5, 15,
/// 16, 17, 18, 19, 20, 22, 24, 26, 40), most of them one-offs that only
/// differed from a neighbour by half a point.
///
/// Sizes only, deliberately not whole TextStyles: weight and colour vary
/// independently of size at every step (a [title] is w700 on `p.text` in a row
/// but w600 on `p.text2` in a chip), so bundling them would need a token per
/// combination rather than per step.
///
/// EMOJI are deliberately NOT tokenized. A mood glyph or a reaction is content
/// sized to its container, not text in the hierarchy, so those keep literals.
class CLType {
  // ─── Body scale ──────────────────────────────────────────────────────────

  /// A section heading inside a screen - "Activity", "Group chats", "People".
  static const double sectionTitle = 15;

  /// A row's or card's primary line: a person's name, a conversation title.
  /// Also the step for text the user actually READS at length - a message
  /// bubble, a post caption, a diary entry - and for text they type into a
  /// field. Those want the largest comfortable body step, not the densest.
  static const double title = 14;

  /// Default running text.
  static const double body = 13.5;

  /// Denser running text - for rows that must also fit an action beside it.
  static const double bodySm = 13;

  /// Buttons, chips and inline links ("See all 38").
  static const double label = 12.5;

  /// The secondary line under a title - handles, counts, descriptions.
  static const double caption = 12;

  /// Timestamps and badge counts; the smallest step that stays readable.
  static const double meta = 11;

  // ─── Display scale ───────────────────────────────────────────────────────
  // Above the body scale, for text that IS a screen's heading rather than
  // content inside one.

  /// Every screen title, app-wide: the tab bar's header, each AppBar, dialog
  /// titles, empty-state headings. Deliberately ONE size - an ordinary screen
  /// and a pushed detail screen reading at the same weight is most of what
  /// makes them feel like the same app. Also the size the mobile design
  /// specifies for a top bar.
  static const double screenTitle = 17;

  /// A line that owns its whole screen - the wordmark and headings on the auth
  /// screens, a caller's name mid-call.
  static const double hero = 24;

  /// The marketing headline on the brand panel, and the single giant avatar
  /// initial on the incoming-call screen.
  static const double display = 40;
}

/// "Chatterloop" as the brand sets it - webapp's wordmark (login, splash,
/// legal pages): Inter ExtraBold, tracked in by 2% of its size.
TextStyle clWordmark({required double fontSize, required Color color}) =>
    TextStyle(
      fontFamily: 'Inter',
      fontSize: fontSize,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.02 * fontSize,
      color: color,
    );

class CLRadii {
  static const xs = 8.0;
  static const sm = 10.0;
  static const md = 14.0;
  static const lg = 20.0;
  static const pill = 999.0;
}

class CLSpacing {
  /// Left/right gutter for every content section on a scrolling content
  /// screen - a profile's actions, its details, its posts.
  ///
  /// Shared because sections that stack vertically have to share an edge:
  /// the profile screens used 20 above the feed's 14, and a 6px step in the
  /// middle of a scroll reads as one of the two blocks being misaligned. Any
  /// new section on those screens uses this rather than its own number.
  static const contentGutter = 14.0;

  /// Vertical space between adjacent sections on a profile.
  static const profileSectionGap = 18.0;

  static const railWidth = 76.0;
  static const headerHeight = 60.0;
  static const bottomnavHeight = 60.0;
}

/// Per-theme palette accessed via `Theme.of(context).extension<CLPalette>()`
@immutable
class CLPalette extends ThemeExtension<CLPalette> {
  final Color bg;
  final Color surface;
  final Color surface2;
  final Color surface3;
  final Color surfaceHover;
  final Color input;
  final Color border;
  final Color border2;
  final Color text;
  final Color text2;
  final Color text3;
  final Color brand;
  final Color brandSoft;
  final Color green;
  final Color greenSoft;
  final Color greenPale;
  final Color greenStrong;
  final Color gold;
  final Color goldSoft;

  /// The accent in the form that is legible as TEXT on an ordinary surface.
  final Color goldText;
  final Color pink;
  final Color pinkSoft;
  final Color online;
  final LinearGradient rail;
  final Color railIcon;
  final Color railIconActive;
  final Color railActiveBg;

  const CLPalette({
    required this.bg,
    required this.surface,
    required this.surface2,
    required this.surface3,
    required this.surfaceHover,
    required this.input,
    required this.border,
    required this.border2,
    required this.text,
    required this.text2,
    required this.text3,
    required this.brand,
    required this.brandSoft,
    required this.green,
    required this.greenSoft,
    required this.greenPale,
    required this.greenStrong,
    required this.gold,
    required this.goldSoft,
    required this.goldText,
    required this.pink,
    required this.pinkSoft,
    required this.online,
    required this.rail,
    required this.railIcon,
    required this.railIconActive,
    required this.railActiveBg,
  });

  static const light = CLPalette(
    bg: CLColors.bgLight,
    surface: CLColors.surfaceLight,
    surface2: CLColors.surface2Light,
    surface3: CLColors.surface3Light,
    surfaceHover: Color(0xFFF0F2F6),
    input: CLColors.inputLight,
    border: CLColors.borderLight,
    border2: CLColors.border2Light,
    text: CLColors.textLight,
    text2: CLColors.text2Light,
    text3: CLColors.text3Light,
    brand: CLColors.brand,
    brandSoft: CLColors.brandSoftLight,
    green: CLColors.green,
    greenSoft: CLColors.greenSoftLight,
    greenPale: CLColors.greenPaleLight,
    greenStrong: CLColors.greenStrongLight,
    gold: CLColors.gold,
    goldSoft: CLColors.goldSoftLight,
    goldText: CLColors.goldTextLight,
    pink: CLColors.pink,
    pinkSoft: CLColors.pinkSoftLight,
    online: CLColors.online,
    rail: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [CLColors.brand, Color(0xFF1466CF)],
    ),
    railIcon: Color(0xCCFFFFFF),
    railIconActive: CLColors.brand,
    railActiveBg: Color(0xFFFFFFFF),
  );

  static const dark = CLPalette(
    bg: CLColors.bgDark,
    surface: CLColors.surfaceDark,
    surface2: CLColors.surface2Dark,
    surface3: CLColors.surface3Dark,
    surfaceHover: Color(0xFF1E2532),
    input: CLColors.inputDark,
    border: CLColors.borderDark,
    border2: CLColors.border2Dark,
    text: CLColors.textDark,
    text2: CLColors.text2Dark,
    text3: CLColors.text3Dark,
    brand: CLColors.brand,
    brandSoft: Color(0x293C8BFF),
    green: CLColors.green,
    greenSoft: Color(0x2920BD7C),
    greenPale: CLColors.greenPaleDark,
    greenStrong: CLColors.greenStrongDark,
    gold: CLColors.gold,
    goldSoft: Color(0x29E69500),
    goldText: CLColors.goldTextDark,
    pink: CLColors.pink,
    pinkSoft: Color(0x29FF5B6B),
    online: CLColors.online,
    rail: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xFF14233B), Color(0xFF0F1A2E)],
    ),
    railIcon: Color(0x9DFFFFFF),
    railIconActive: Color(0xFFFFFFFF),
    railActiveBg: Color(0x383C8BFF),
  );

  @override
  CLPalette copyWith() => this;

  @override
  CLPalette lerp(ThemeExtension<CLPalette>? other, double t) {
    if (other is! CLPalette) return this;
    return t < 0.5 ? this : other;
  }
}

/// Helper to read the palette from any BuildContext.
CLPalette cl(BuildContext context) =>
    Theme.of(context).extension<CLPalette>() ?? CLPalette.light;

/// The Chatterloop wordmark asset for the current theme. The `-dark` variant
/// reads on dark surfaces - matches webapp's
/// `theme === "dark" ? ChatterLoopDarkImg : ChatterLoopImg`.
String clLogoAsset(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
        ? 'assets/images/chatterloop-dark.png'
        : 'assets/images/chatterloop.png';

/// How the OS status bar (the notification tray) and the bottom navigation bar
/// should be drawn for a given app theme.
///
/// ONE definition, used from two places, because the two bars are decided
/// differently and would otherwise disagree:
///   - a screen WITH an AppBar takes its style from AppBarTheme below, which
///     overrides anything set globally;
///   - a screen WITHOUT one takes it from the AnnotatedRegion in main.dart.
/// Before this the style was set once at startup, hardcoded to dark icons, and
/// never revisited - so switching to the dark theme left black status icons on
/// a black tray, and the navigation bar was never themed at all.
///
/// BOTH BARS ARE TRANSPARENT, deliberately. The app runs edge-to-edge (see
/// main.dart), so each bar shows whatever the app paints underneath it - the
/// screen's own themed background - and follows the theme for free.
///
/// Colouring the navigation bar directly does not work here and cannot be made
/// to: this app targets SDK 36, and from SDK 35 Android enforces edge-to-edge
/// and ignores `systemNavigationBarColor` entirely. Setting it looked correct
/// and did nothing.
///
/// What DOES apply on every version is the icon brightness, which is the part
/// that stops the bars becoming unreadable against the background behind them.
SystemUiOverlayStyle clSystemOverlayStyle(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  // Icons must CONTRAST the bar, so they invert the theme: light icons on a
  // dark app, dark icons on a light one.
  final icons = isDark ? Brightness.light : Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    // Android reads this one...
    statusBarIconBrightness: icons,
    // ...and iOS reads this one, where the value means the BAR's brightness
    // rather than the icons' - hence the opposite of the line above.
    statusBarBrightness: brightness,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarIconBrightness: icons,
    systemNavigationBarDividerColor: Colors.transparent,
  );
}

ThemeData buildCLTheme(Brightness brightness) {
  final p = brightness == Brightness.dark ? CLPalette.dark : CLPalette.light;
  final base =
      brightness == Brightness.dark ? ThemeData.dark() : ThemeData.light();
  return base.copyWith(
    extensions: [p],
    scaffoldBackgroundColor: p.bg,
    colorScheme: base.colorScheme.copyWith(
      primary: p.brand,
      secondary: p.green,
      surface: p.surface,
      error: p.pink,
    ),
    // Inter is bundled (pubspec.yaml fonts). The primary text theme too - the
    // few Material widgets that read it would otherwise fall back to the
    // platform font.
    textTheme: base.textTheme.apply(
      fontFamily: 'Inter',
      bodyColor: p.text,
      displayColor: p.text,
    ),
    primaryTextTheme: base.primaryTextTheme.apply(fontFamily: 'Inter'),
    iconTheme: IconThemeData(color: p.text2),
    dividerColor: p.border,
    appBarTheme: AppBarTheme(
      backgroundColor: p.surface,
      foregroundColor: p.text,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      // An AppBar sets its own overlay style, overriding whatever is set
      // globally, so it has to be told the theme too - otherwise every screen
      // with a header keeps the startup style regardless of the theme.
      systemOverlayStyle: clSystemOverlayStyle(brightness),
      // Set explicitly, or every AppBar falls back to Material's titleLarge
      // (22) - which made a pushed screen's header noticeably bigger than the
      // tab bar's own header on the screen it was pushed from. One screen-title
      // size, everywhere.
      titleTextStyle: TextStyle(
        fontFamily: 'Inter',
        fontSize: CLType.screenTitle,
        fontWeight: FontWeight.w700,
        color: p.text,
      ),
    ),
  );
}
