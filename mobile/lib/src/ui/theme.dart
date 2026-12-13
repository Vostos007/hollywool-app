import 'package:material_ui/material_ui.dart';

/// Design tokens of the new hollywool.ru design (template "hollywool", tokens.css), adapted to a phone.
/// Warm natural palette: beige page, milk cards, graphite text, terracotta as the main accent,
/// dark olive as the second one, brown for lines and icons.
abstract final class Hw {
  static const beige = Color(0xFFE5E4D9); // page background, text on dark buttons
  static const milk = Color(0xFFF8F8F6); // cards and panels
  static const white = Color(0xFFFFFFFF); // inputs
  static const graphite = Color(0xFF1E1613); // text, prices
  static const brown = Color(0xFF4A322B); // icons, outlines, borders
  static const terracotta = Color(0xFFB85C38); // main accent: "buy" button, links, sale
  static const terracottaDark = Color(0xFF9F4D2D); // pressed
  static const olive = Color(0xFF4E5340); // second accent, success
  static const star = Color(0xFFC47F12); // rating stars
  static const favorite = Color(0xFFCC283B); // active heart
  static const error = Color(0xFFB3261E); // field errors
  static const errorText = Color(0xFF7A3218);
  static const errorBg = Color(0xFFF6E7E1);
  static const line = Color(0xFFCFC9BF); // thin field lines
  static const muted = Color(0xFF6F625B); // secondary text
  static const placeholder = Color(0xFFDCD8CB); // photo placeholder on beige

  // Spacing scale (px): 4, 8, 16, 24, 32, 48.
  static const s1 = 4.0, s2 = 8.0, s3 = 16.0, s4 = 24.0, s5 = 32.0, s6 = 48.0;

  // Radii: cards 8, panels 12, blocks 16, buttons 24 (pill).
  static const rCard = 8.0, rPanel = 12.0, rBlock = 16.0, rButton = 24.0;

  static const font = 'Manrope';
  static const logoFont = 'MuseoModerno'; // Latin only: the wordmark, never Russian text

  /// Letter spacing of the site: 0.03em.
  static double track(double size) => size * 0.03;
}

TextStyle _t(double size, double height, FontWeight w, [Color color = Hw.graphite]) => TextStyle(
  fontFamily: Hw.font,
  fontSize: size,
  height: height / size,
  fontWeight: w,
  letterSpacing: Hw.track(size),
  color: color,
);

/// Phone sizes of the site (≤960px breakpoint).
TextTheme _textTheme() => TextTheme(
  displaySmall: _t(32, 40, FontWeight.w600), // hero
  headlineMedium: _t(28, 36, FontWeight.w600), // product title
  headlineSmall: _t(24, 32, FontWeight.w500), // page title
  titleLarge: _t(20, 28, FontWeight.w500), // subheading
  titleMedium: _t(16, 24, FontWeight.w600),
  titleSmall: _t(14, 20, FontWeight.w600),
  bodyLarge: _t(16, 24, FontWeight.w400),
  bodyMedium: _t(14, 20, FontWeight.w400),
  bodySmall: _t(12, 16, FontWeight.w400, Hw.muted),
  labelLarge: _t(16, 24, FontWeight.w700),
  labelMedium: _t(14, 20, FontWeight.w500),
  labelSmall: _t(12, 16, FontWeight.w500),
);

ThemeData buildTheme() {
  const scheme = ColorScheme(
    brightness: Brightness.light,
    primary: Hw.terracotta,
    onPrimary: Hw.beige,
    primaryContainer: Color(0xFFF1DDD3),
    onPrimaryContainer: Hw.terracottaDark,
    secondary: Hw.olive,
    onSecondary: Hw.beige,
    secondaryContainer: Color(0xFFDCDDD0),
    onSecondaryContainer: Hw.olive,
    tertiary: Hw.brown,
    onTertiary: Hw.beige,
    error: Hw.error,
    onError: Hw.white,
    errorContainer: Hw.errorBg,
    onErrorContainer: Hw.errorText,
    surface: Hw.beige,
    onSurface: Hw.graphite,
    onSurfaceVariant: Hw.muted,
    surfaceContainerLowest: Hw.white,
    surfaceContainerLow: Hw.milk,
    surfaceContainer: Hw.milk,
    surfaceContainerHigh: Hw.milk,
    surfaceContainerHighest: Color(0xFFEFEEE7),
    outline: Hw.brown,
    outlineVariant: Hw.line,
    shadow: Color(0x40000000),
    scrim: Color(0x80000000),
    inverseSurface: Hw.graphite,
    onInverseSurface: Hw.beige,
    inversePrimary: Color(0xFFE8A587),
  );
  final text = _textTheme();
  const pill = StadiumBorder();
  final buttonText = text.labelLarge!;
  return ThemeData(
    colorScheme: scheme,
    fontFamily: Hw.font,
    textTheme: text,
    scaffoldBackgroundColor: Hw.beige,
    iconTheme: const IconThemeData(color: Hw.brown),
    appBarTheme: AppBarTheme(
      backgroundColor: Hw.beige,
      foregroundColor: Hw.graphite,
      iconTheme: const IconThemeData(color: Hw.brown),
      actionsIconTheme: const IconThemeData(color: Hw.brown),
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: text.titleLarge,
    ),
    // Main action ("В корзину", "Оформить"): terracotta pill, beige text, extra bold.
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Hw.terracotta,
        foregroundColor: Hw.beige,
        disabledBackgroundColor: Hw.terracotta.withValues(alpha: .4),
        disabledForegroundColor: Hw.beige,
        minimumSize: const Size(64, 52),
        padding: const EdgeInsets.symmetric(horizontal: Hw.s4),
        shape: pill,
        textStyle: buttonText.copyWith(fontWeight: FontWeight.w800),
      ).copyWith(overlayColor: WidgetStatePropertyAll(Hw.terracottaDark.withValues(alpha: .3))),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: Hw.olive,
        foregroundColor: Hw.beige,
        elevation: 0,
        minimumSize: const Size(64, 44),
        padding: const EdgeInsets.symmetric(horizontal: Hw.s4),
        shape: pill,
        textStyle: buttonText,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Hw.brown,
        minimumSize: const Size(64, 44),
        padding: const EdgeInsets.symmetric(horizontal: Hw.s4),
        side: const BorderSide(color: Hw.brown),
        shape: pill,
        textStyle: buttonText.copyWith(fontWeight: FontWeight.w500),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: Hw.terracotta, textStyle: text.labelMedium),
    ),
    iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(foregroundColor: Hw.brown)),
    chipTheme: ChipThemeData(
      backgroundColor: Hw.milk,
      selectedColor: Hw.olive,
      secondarySelectedColor: Hw.olive,
      checkmarkColor: Hw.beige,
      labelStyle: text.labelMedium,
      secondaryLabelStyle: text.labelMedium!.copyWith(color: Hw.beige),
      side: const BorderSide(color: Hw.line),
      shape: const StadiumBorder(),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: Hw.milk,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Hw.rCard)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Hw.white,
      contentPadding: const EdgeInsets.symmetric(horizontal: Hw.s3, vertical: 14),
      hintStyle: text.bodyLarge!.copyWith(color: Hw.muted),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Hw.rPanel),
        borderSide: const BorderSide(color: Hw.line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Hw.rPanel),
        borderSide: const BorderSide(color: Hw.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Hw.rPanel),
        borderSide: const BorderSide(color: Hw.brown, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Hw.rPanel),
        borderSide: const BorderSide(color: Hw.error),
      ),
      errorStyle: text.bodySmall!.copyWith(color: Hw.errorText),
    ),
    dividerTheme: const DividerThemeData(color: Hw.line, thickness: 1, space: 1),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Hw.beige,
      showDragHandle: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(Hw.rBlock))),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: Hw.graphite,
      contentTextStyle: text.bodyMedium!.copyWith(color: Hw.beige),
      actionTextColor: Color.lerp(Hw.terracotta, Hw.beige, .35),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Hw.rPanel)),
    ),
    badgeTheme: BadgeThemeData(backgroundColor: Hw.terracotta, textColor: Hw.beige, textStyle: text.labelSmall),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: Hw.terracotta),
    listTileTheme: ListTileThemeData(iconColor: Hw.brown, titleTextStyle: text.bodyLarge),
  );
}

/// The wordmark of the site: "hollywool" in MuseoModerno ExtraLight.
class Wordmark extends StatelessWidget {
  const Wordmark({super.key, this.size = 26});

  final double size;

  @override
  Widget build(BuildContext context) => Text(
    'hollywool',
    style: TextStyle(
      fontFamily: Hw.logoFont,
      fontWeight: FontWeight.w200,
      fontSize: size,
      height: 1,
      color: Hw.graphite,
      letterSpacing: Hw.track(size),
    ),
  );
}
