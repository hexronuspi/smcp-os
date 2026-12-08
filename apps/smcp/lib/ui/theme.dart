import 'package:material_ui/material_ui.dart';

/// Design tokens: editorial, black-on-white, hairline dividers, no shadows.
/// Mirrors the reference look (Geist / Newsreader / Geist Mono).
class Palette {
  static const black = Color(0xFF000000);
  static const white = Color(0xFFFFFFFF);
  static const ink60 = Color(0x99000000); // secondary text
  static const ink40 = Color(0x66000000); // meta, labels, icons
  static const ink30 = Color(0x4D000000); // placeholders
  static const line = Color(0x1A000000); // 1px dividers & borders
  static const ink5 = Color(0x0D000000); // subtle fills
  static const read = Color(0xFF34B7F1); // read receipt ticks
  static const online = Color(0xFF25D366); // online presence dot
}

/// Breakpoints & spacing
class Layout {
  static const sm = 640.0; // phone → tablet/desktop
  static const minColumn = 280.0; // grid columns are at least this wide
  static const gapX = 24.0;
  static const headerHeight = 48.0;
  static bool isWide(BuildContext c) => MediaQuery.sizeOf(c).width >= sm;
}

TextStyle _font(String family, double size, int weight,
        {Color color = Palette.black, double? height, double tracking = 0}) =>
    TextStyle(
      fontFamily: family,
      fontSize: size,
      fontWeight: FontWeight.values[(weight ~/ 100) - 1],
      // Variable fonts: set the weight axis explicitly so it renders exactly.
      fontVariations: [FontVariation('wght', weight.toDouble())],
      color: color,
      height: height,
      letterSpacing: tracking * size, // tracking given in em like CSS
    );

class TextStyles {
  static final wordmark = _font('Geist', 19, 800, tracking: -0.025);
  static final body = _font('Geist', 14, 400, color: Palette.ink60, height: 1.375);
  static final meta = _font('Geist', 12, 400, color: Palette.ink40);
  static final tab = _font('Geist', 14, 400, color: Palette.ink40);
  static final tabActive = _font('Geist', 14, 400);
  static final button = _font('Geist', 13, 500, color: Palette.white);
  static final banner = _font('Geist', 13, 400, color: Palette.white);

  static final headline = _font('Newsreader', 17, 500, height: 1.25, tracking: -0.025);
  static final headlineLead = _font('Newsreader', 21, 500, height: 1.25, tracking: -0.025);
  static final display = _font('Newsreader', 28, 500, height: 1.15, tracking: -0.025);

  static final tag = _font('GeistMono', 10, 400, color: Palette.ink40, tracking: 0.15);
  static final section = _font('GeistMono', 12, 400, color: Palette.ink40, tracking: 0.12);
}

ThemeData buildTheme() {
  final base = ThemeData(
    useMaterial3: true,
    fontFamily: 'Geist',
    scaffoldBackgroundColor: Palette.white,
    colorScheme: const ColorScheme.light(
      primary: Palette.black,
      onPrimary: Palette.white,
      surface: Palette.white,
      onSurface: Palette.black,
      outline: Palette.line,
    ),
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: Colors.transparent,
  );
  return base.copyWith(
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: Palette.black,
      selectionColor: Color(0x22000000),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: Palette.black,
      contentTextStyle: TextStyles.banner,
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: const StadiumBorder(),
    ),
  );
}
