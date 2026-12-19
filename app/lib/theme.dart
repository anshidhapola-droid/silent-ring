import 'package:flutter/material.dart';

/// "Calm Care" visual design (design §5.9).

const kPrimary = Color(0xFF0D47A1);
const kBackground = Color(0xFFFFF8F0);
const kCard = Color(0xFFFFFFFF);
const kText = Color(0xFF1D1B20);
const kTextSecondary = Color(0xFF5D5A63);
const kSuccess = Color(0xFF00695C);
const kSuccessContainer = Color(0xFFE0F2F1);
const kWarning = Color(0xFFD84315);
const kWarningContainer = Color(0xFFFFF3E0);
const kError = Color(0xFFC62828);
const kErrorContainer = Color(0xFFFFEBEE);

/// Alert background. Deliberately darker than the prototype's #FF7043 so white text reaches
/// about 4.4–5.6:1 (NFR-10).
const kAlertGradient = [Color(0xFFD84315), Color(0xFFBF360C)];

/// Card shadow `0 2 8 #0000000F`.
const kCardShadow = [BoxShadow(color: Color(0x0F000000), offset: Offset(0, 2), blurRadius: 8)];

/// Text styles from the design's typography table. Sizes are logical pixels and follow the
/// system font size.
abstract final class AppText {
  static const _base = TextStyle(fontFamily: 'Nunito', color: kText, height: 1.2);

  static final alertTitle = _base.copyWith(fontSize: 48, fontWeight: FontWeight.w900, color: Colors.white);
  static final alertButton = _base.copyWith(fontSize: 32, fontWeight: FontWeight.w900, color: kPrimary);
  static final title = _base.copyWith(fontSize: 24, fontWeight: FontWeight.w900);
  static final cardTitle = _base.copyWith(fontSize: 22, fontWeight: FontWeight.w900);
  static final itemTitle = _base.copyWith(fontSize: 20, fontWeight: FontWeight.w800);
  static final body = _base.copyWith(fontSize: 16, fontWeight: FontWeight.w600);
  static final caption = _base.copyWith(fontSize: 14, fontWeight: FontWeight.w600, color: kTextSecondary);
  static final pill = _base.copyWith(fontSize: 15, fontWeight: FontWeight.w800);
}

/// The Calm Care tokens that Material's [ColorScheme] has no slot for.
@immutable
class SilentRingColors extends ThemeExtension<SilentRingColors> {
  const SilentRingColors({
    this.success = kSuccess,
    this.successContainer = kSuccessContainer,
    this.warning = kWarning,
    this.warningContainer = kWarningContainer,
    this.errorContainer = kErrorContainer,
    this.textSecondary = kTextSecondary,
    this.alertGradient = kAlertGradient,
  });

  final Color success;
  final Color successContainer;
  final Color warning;
  final Color warningContainer;
  final Color errorContainer;
  final Color textSecondary;
  final List<Color> alertGradient;

  static SilentRingColors of(BuildContext context) =>
      Theme.of(context).extension<SilentRingColors>() ?? const SilentRingColors();

  @override
  SilentRingColors copyWith({
    Color? success,
    Color? successContainer,
    Color? warning,
    Color? warningContainer,
    Color? errorContainer,
    Color? textSecondary,
    List<Color>? alertGradient,
  }) => SilentRingColors(
    success: success ?? this.success,
    successContainer: successContainer ?? this.successContainer,
    warning: warning ?? this.warning,
    warningContainer: warningContainer ?? this.warningContainer,
    errorContainer: errorContainer ?? this.errorContainer,
    textSecondary: textSecondary ?? this.textSecondary,
    alertGradient: alertGradient ?? this.alertGradient,
  );

  @override
  SilentRingColors lerp(SilentRingColors? other, double t) {
    if (other == null) return this;
    return SilentRingColors(
      success: Color.lerp(success, other.success, t)!,
      successContainer: Color.lerp(successContainer, other.successContainer, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningContainer: Color.lerp(warningContainer, other.warningContainer, t)!,
      errorContainer: Color.lerp(errorContainer, other.errorContainer, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      alertGradient: [
        for (var i = 0; i < alertGradient.length; i++) Color.lerp(alertGradient[i], other.alertGradient[i], t)!,
      ],
    );
  }
}

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: kPrimary).copyWith(
    primary: kPrimary,
    onPrimary: Colors.white,
    surface: kBackground,
    onSurface: kText,
    onSurfaceVariant: kTextSecondary,
    error: kError,
    errorContainer: kErrorContainer,
  );
  final textTheme = TextTheme(
    headlineSmall: AppText.title,
    titleLarge: AppText.cardTitle,
    titleMedium: AppText.itemTitle,
    bodyLarge: AppText.body,
    bodyMedium: AppText.body,
    bodySmall: AppText.caption,
    labelLarge: AppText.pill,
    labelMedium: AppText.caption,
  );
  final buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(24));
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: 'Nunito',
    textTheme: textTheme,
    scaffoldBackgroundColor: kBackground,
    extensions: const [SilentRingColors()],
    appBarTheme: AppBarTheme(
      backgroundColor: kBackground,
      foregroundColor: kText,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: AppText.title,
    ),
    cardTheme: CardThemeData(
      color: kCard,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 56),
        shape: buttonShape,
        textStyle: AppText.itemTitle,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 56),
        shape: buttonShape,
        textStyle: AppText.itemTitle,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: const Size(48, 48), textStyle: AppText.pill),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: kCard,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: const BorderSide(color: Color(0x1F000000)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(20),
        borderSide: const BorderSide(color: kPrimary, width: 2),
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        minimumSize: const Size(48, 52),
        textStyle: AppText.pill,
        selectedBackgroundColor: kPrimary,
        selectedForegroundColor: Colors.white,
      ),
    ),
  );
}
