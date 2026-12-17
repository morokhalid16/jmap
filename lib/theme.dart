import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Identité visuelle JMAP : design épuré (fonds neutres, une seule couleur
/// d'accent en aplat, boutons en pilule, cartes très arrondies sans ombre),
/// police Inter, mode clair et sombre.
class Brand {
  static const violet = Color(0xFF5B45F5);
  static const pink = Color(0xFFFF3B6B);
  static const orange = Color(0xFFFF9500);

  /// Accent principal. Gardé sous forme de « dégradé » (deux teintes presque
  /// identiques) pour que tous les éléments qui l'utilisent restent en aplat.
  static const gradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [violet, Color(0xFF6A55FF)],
  );

  /// Seul vrai dégradé coloré : l'anneau des stories non vues.
  static const storyRing = LinearGradient(
    begin: Alignment.topRight,
    end: Alignment.bottomLeft,
    colors: [Color(0xFFFF9500), pink, violet],
  );

  /// Dégradés pour les activités sans photo (choisi selon l'identifiant).
  static const covers = [
    [Color(0xFF6C4DFF), Color(0xFFB14DFF)],
    [Color(0xFFFF4D8D), Color(0xFFFF9F43)],
    [Color(0xFF00B894), Color(0xFF00CEC9)],
    [Color(0xFF0984E3), Color(0xFF6C4DFF)],
    [Color(0xFFFF9F43), Color(0xFFFFD166)],
    [Color(0xFF2D3436), Color(0xFF6C4DFF)],
  ];

  static LinearGradient coverFor(String seed) {
    final c = covers[seed.hashCode.abs() % covers.length];
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: c,
    );
  }

  static const radius = 24.0;
}

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: Brand.violet,
        brightness: brightness,
      ).copyWith(
        primary: dark ? const Color(0xFF8B7BFF) : Brand.violet,
        onPrimary: Colors.white,
        secondary: Brand.pink,
        tertiary: Brand.orange,
        // Fonds neutres, texte quasi noir / gris (style épuré)
        surface: dark ? Colors.black : const Color(0xFFF5F5F7),
        onSurface: dark ? const Color(0xFFF5F5F7) : const Color(0xFF1D1D1F),
        onSurfaceVariant: dark
            ? const Color(0xFF98989D)
            : const Color(0xFF6E6E73),
        surfaceContainerLowest: dark ? Colors.black : Colors.white,
        surfaceContainerLow: dark ? const Color(0xFF1C1C1E) : Colors.white,
        surfaceContainer: dark
            ? const Color(0xFF2C2C2E)
            : const Color(0xFFEDEDF0),
        surfaceContainerHighest: dark
            ? const Color(0xFF3A3A3C)
            : const Color(0xFFE8E8ED),
        outline: dark ? const Color(0xFF48484A) : const Color(0xFFD2D2D7),
        outlineVariant: dark
            ? const Color(0x1FFFFFFF)
            : const Color(0x14000000),
      );

  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
  );
  TextStyle inter(double size, FontWeight w, [double spacing = 0]) =>
      GoogleFonts.inter(
        fontSize: size,
        fontWeight: w,
        letterSpacing: spacing,
        color: scheme.onSurface,
      );
  final text = GoogleFonts.interTextTheme(base.textTheme)
      .apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface)
      .copyWith(
        displaySmall: inter(36, FontWeight.w700, -1.2),
        headlineMedium: inter(30, FontWeight.w700, -0.9),
        headlineSmall: inter(24, FontWeight.w700, -0.6),
        titleLarge: inter(20, FontWeight.w700, -0.4),
        titleMedium: inter(16, FontWeight.w600, -0.2),
        titleSmall: inter(14, FontWeight.w600, -0.1),
      );

  const pill = StadiumBorder();
  final rounded = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(14),
  );
  const buttonSize = Size.fromHeight(52);
  final buttonText = GoogleFonts.inter(
    fontSize: 16,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.2,
  );
  OutlineInputBorder field(Color c, [double w = 1]) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(14),
    borderSide: BorderSide(color: c, width: w),
  );

  return base.copyWith(
    textTheme: text,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: text.titleLarge,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Brand.radius),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: field(scheme.outlineVariant),
      enabledBorder: field(scheme.outlineVariant),
      focusedBorder: field(scheme.primary, 1.5),
      errorBorder: field(scheme.error),
      focusedErrorBorder: field(scheme.error, 1.5),
      floatingLabelStyle: TextStyle(color: scheme.primary),
      hintStyle: TextStyle(color: scheme.onSurfaceVariant),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: buttonSize,
        shape: pill,
        elevation: 0,
        textStyle: buttonText,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: buttonSize,
        shape: pill,
        textStyle: buttonText,
        foregroundColor: scheme.onSurface,
        backgroundColor: scheme.surfaceContainerLow,
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        textStyle: buttonText.copyWith(fontSize: 15),
        shape: pill,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: scheme.onSurface),
    ),
    chipTheme: ChipThemeData(
      shape: const StadiumBorder(),
      side: BorderSide(color: scheme.outlineVariant),
      backgroundColor: scheme.surfaceContainerLow,
      labelStyle: TextStyle(
        color: scheme.onSurface,
        fontWeight: FontWeight.w500,
      ),
      deleteIconColor: scheme.onSurfaceVariant,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: scheme.onSurface,
      unselectedLabelColor: scheme.onSurfaceVariant,
      indicatorColor: scheme.onSurface,
      dividerColor: scheme.outlineVariant,
      labelStyle: buttonText.copyWith(fontSize: 15),
      unselectedLabelStyle: buttonText.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w500,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: rounded,
      elevation: 0,
      backgroundColor: dark ? const Color(0xFF2C2C2E) : const Color(0xFF1D1D1F),
      contentTextStyle: GoogleFonts.inter(color: Colors.white, fontSize: 14),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainerLow,
      elevation: 2,
      shape: rounded,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    listTileTheme: ListTileThemeData(shape: rounded),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: scheme.primary),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      },
    ),
  );
}
