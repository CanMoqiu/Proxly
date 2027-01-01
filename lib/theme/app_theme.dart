import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';

import 'appearance.dart';

abstract final class AppControlLayout {
  static const touchTarget = 48.0;
  static const icon = 24.0;
  static const compactIcon = 18.0;
  static const rowIconBox = 36.0;
  static const actionRowHeight = 64.0;
  static const compactGap = 4.0;
  static const inlineGap = 8.0;
  static const rowGap = 12.0;
  static const inset = 16.0;
  static const sectionGap = 24.0;
  static const buttonRadius = BorderRadius.all(Radius.circular(12));
  static const buttonShape = RoundedRectangleBorder(borderRadius: buttonRadius);
  static const buttonShapeProperty =
      WidgetStatePropertyAll<OutlinedBorder>(buttonShape);
  static const groupRadius = BorderRadius.all(Radius.circular(18));
  static const groupShape = RoundedRectangleBorder(borderRadius: groupRadius);
  static const pageTitle =
      TextStyle(fontSize: 17, height: 1.3, fontWeight: FontWeight.w600);
  static const heading =
      TextStyle(fontSize: 16, height: 1.32, fontWeight: FontWeight.w600);

  static BoxDecoration group(Color surface) => BoxDecoration(
      color: surface,
      borderRadius: groupRadius,
      // Preserve content offsets when the group has no visible stroke.
      border: Border.all(color: Colors.transparent, width: 0.5));
}

@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  final Color pageBackground;
  final Color surface;
  final Color inputBackground;
  final Color textPrimary;
  final Color textSecondary;
  final Color textDisabled;
  final Color border;
  final Color success;
  final Color warning;
  final Color error;

  const AppPalette({
    required this.pageBackground,
    required this.surface,
    required this.inputBackground,
    required this.textPrimary,
    required this.textSecondary,
    required this.textDisabled,
    required this.border,
    required this.success,
    required this.warning,
    required this.error,
  });

  static const light = AppPalette(
    pageBackground: Color(0xFFF3F5F8),
    surface: Color(0xFFFFFFFF),
    inputBackground: Color(0xFFF4F5F7),
    textPrimary: Color(0xFF1B2029),
    textSecondary: Color(0xFF555F70),
    textDisabled: Color(0xFF868D99),
    border: Color(0xFFE6E9ED),
    success: Color(0xFF107455),
    warning: Color(0xFF936000),
    error: Color(0xFFB43540),
  );

  static const dark = AppPalette(
    pageBackground: Color(0xFF111215),
    surface: Color(0xFF202125),
    inputBackground: Color(0xFF282A2F),
    textPrimary: Color(0xFFF4F5F8),
    textSecondary: Color(0xFFB2BBCB),
    textDisabled: Color(0xFF868E9D),
    border: Color(0xFF393B41),
    success: Color(0xFF77D7B4),
    warning: Color(0xFFF2C36F),
    error: Color(0xFFFFA9AE),
  );

  Color latency(int milliseconds, {int low = 400, int medium = 800}) =>
      milliseconds < low
          ? success
          : milliseconds < medium
              ? warning
              : error;

  static ({Color background, Color text}) codeColors(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? (background: const Color(0xFF2D2D2D), text: const Color(0xFFCE9178))
          : (
              background: const Color(0xFFF3F3F3),
              text: const Color(0xFFAF4B4B)
            );

  static AppPalette of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<AppPalette>() ??
        (theme.brightness == Brightness.dark ? dark : light);
  }

  @override
  AppPalette copyWith({
    Color? pageBackground,
    Color? surface,
    Color? inputBackground,
    Color? textPrimary,
    Color? textSecondary,
    Color? textDisabled,
    Color? border,
    Color? success,
    Color? warning,
    Color? error,
  }) {
    return AppPalette(
      pageBackground: pageBackground ?? this.pageBackground,
      surface: surface ?? this.surface,
      inputBackground: inputBackground ?? this.inputBackground,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textDisabled: textDisabled ?? this.textDisabled,
      border: border ?? this.border,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      error: error ?? this.error,
    );
  }

  @override
  AppPalette lerp(covariant AppPalette? other, double t) {
    if (other == null) return this;
    return AppPalette(
      pageBackground: Color.lerp(pageBackground, other.pageBackground, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      inputBackground: Color.lerp(inputBackground, other.inputBackground, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textDisabled: Color.lerp(textDisabled, other.textDisabled, t)!,
      border: Color.lerp(border, other.border, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      error: Color.lerp(error, other.error, t)!,
    );
  }
}

enum AppRipple {
  filled,
  outlined,
  plain,
  row;

  Color color(ColorScheme scheme) {
    final dark = scheme.brightness == Brightness.dark;
    return switch (this) {
      filled => (dark ? Colors.black : Colors.white).withValues(alpha: .17),
      outlined => scheme.primary.withValues(alpha: dark ? .12 : .08),
      plain => scheme.onSurface.withValues(alpha: .08),
      row => (dark ? Colors.white : Colors.black).withValues(alpha: .07),
    };
  }

  InteractiveInkFeatureFactory factory(ColorScheme scheme, bool enabled) =>
      enabled ? AppRippleFactory(color(scheme)) : NoSplash.splashFactory;

  ButtonStyle apply(ButtonStyle style, ColorScheme scheme, bool enabled) {
    return style.copyWith(
      enableFeedback: false,
      splashFactory: factory(scheme, enabled),
      // Flutter uses the pressed overlay for both the highlight and the ink.
      // The factory owns the ink tint so the entire control never flashes.
      overlayColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.pressed)
              ? Colors.transparent
              : style.overlayColor?.resolve(states)),
    );
  }
}

class AppRippleFactory extends InteractiveInkFeatureFactory {
  const AppRippleFactory(this.tint);
  final Color tint;

  @override
  InteractiveInkFeature create({
    required MaterialInkController controller,
    required RenderBox referenceBox,
    required Offset position,
    required Color color,
    required TextDirection textDirection,
    bool containedInkWell = false,
    RectCallback? rectCallback,
    BorderRadius? borderRadius,
    ShapeBorder? customBorder,
    double? radius,
    VoidCallback? onRemoved,
  }) =>
      _ControlRipple(
        controller: controller,
        referenceBox: referenceBox,
        tint: tint,
        position: position,
        textDirection: textDirection,
        clip: rectCallback ?? () => Offset.zero & referenceBox.size,
        border: customBorder,
        corners: borderRadius ?? BorderRadius.zero,
        onRemoved: onRemoved,
      );
}

class _ControlRipple extends InteractiveInkFeature {
  _ControlRipple({
    required super.controller,
    required super.referenceBox,
    required this.tint,
    required super.onRemoved,
    required this.position,
    required this.textDirection,
    required this.clip,
    required this.border,
    required this.corners,
  }) : super(color: tint) {
    _progress = AnimationController(
      vsync: controller.vsync,
      duration: const Duration(milliseconds: 240),
    )
      ..addListener(controller.markNeedsPaint)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) dispose();
      });
    controller.addInkFeature(this);
    _progress.forward();
  }

  // InkWell may reset the inherited color to its transparent overlay on rebuild.
  final Color tint;
  final Offset position;
  final TextDirection textDirection;
  final RectCallback clip;
  final ShapeBorder? border;
  final BorderRadius corners;
  late final AnimationController _progress;

  @override
  void paintFeature(Canvas canvas, Matrix4 transform) {
    final t = _progress.value;
    final bounds = clip();
    final delta = position - bounds.center;
    final reach = Offset(delta.dx.abs() + bounds.width / 2,
            delta.dy.abs() + bounds.height / 2)
        .distance;
    paintInkCircle(
      canvas: canvas,
      transform: transform,
      paint: Paint()..color = tint.withValues(alpha: tint.a * (1 - t)),
      center: position,
      radius: reach * Curves.easeOutQuad.transform(t),
      textDirection: textDirection,
      customBorder: border,
      borderRadius: corners,
      clipCallback: clip,
    );
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }
}

/// Centralizes the native app's semantic colors and component behavior.
abstract final class AppTheme {
  static Color get lightPrimary => light().colorScheme.primary;
  static Color get darkPrimary => dark().colorScheme.primary;

  static ThemeMode modeFromPreference(Object? value) => switch (value) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };

  static final _cache = <(TargetPlatform, Brightness, bool), ThemeData>{};

  static ThemeData light([Appearance appearance = const Appearance()]) =>
      _resolve(Brightness.light, appearance);

  static ThemeData dark([Appearance appearance = const Appearance()]) =>
      _resolve(Brightness.dark, appearance);

  static ThemeData _resolve(Brightness brightness, Appearance appearance) {
    final dark = brightness == Brightness.dark;
    final black = dark && appearance.black;
    final key = (defaultTargetPlatform, brightness, black);
    final cached = _cache.remove(key);
    if (cached != null) return _cache[key] = cached;
    if (_cache.length >= 16) _cache.remove(_cache.keys.first);
    return _cache[key] = _build(brightness, black);
  }

  static ThemeData _build(Brightness brightness, bool black) {
    final generated = ColorScheme.fromSeed(
      seedColor: Appearance.defaultBlue,
      brightness: brightness,
      primary: Appearance.defaultBlue,
      onPrimary: Colors.white,
    );
    final dark = brightness == Brightness.dark;
    final neutral = dark ? AppPalette.dark : AppPalette.light;
    final card = neutral.surface;
    final page = black ? Colors.black : neutral.pageBackground;
    final button = dark ? const Color(0xff2e3035) : const Color(0xfff1f3f6);
    final block = neutral.inputBackground;
    final selected = Color.alphaBlend(
        generated.normalAction.fill.withValues(alpha: dark ? .18 : .12), block);
    final palette = neutral.copyWith(
      pageBackground: page,
      textPrimary: generated.onSurface,
      textSecondary: generated.onSurfaceVariant,
      textDisabled:
          Color.alphaBlend(generated.onSurface.withValues(alpha: .38), card),
      error: generated.error,
    );
    final floating = dark ? block : card;
    final colorScheme = generated.copyWith(
      surface: card,
      surfaceContainerLowest: page,
      surfaceContainerLow: card,
      surfaceContainer: block,
      surfaceContainerHigh: button,
      outlineVariant: palette.border,
      primaryContainer: selected,
      onPrimaryContainer: dark ? Colors.blue.shade200 : Colors.blue.shade800,
    );
    final primary = colorScheme.primary;
    final fill = colorScheme.normalAction.fill;
    final ink = colorScheme.normalAction.onFill;
    final base = ThemeData(
      brightness: brightness,
      colorScheme: colorScheme,
      useMaterial3: true,
    );
    final roundedBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: palette.border),
    );

    final buttonBackground = WidgetStateProperty.resolveWith<Color>((states) =>
        states.contains(WidgetState.disabled)
            ? palette.textPrimary.withValues(alpha: .10)
            : fill);
    final buttonForeground = WidgetStateProperty.resolveWith<Color>((states) =>
        states.contains(WidgetState.disabled) ? palette.textDisabled : ink);
    return base.copyWith(
      splashFactory: AppRipple.row.factory(colorScheme, true),
      splashColor: AppRipple.row.color(colorScheme),
      highlightColor: Colors.transparent,
      hoverColor: primary.withValues(
        alpha: brightness == Brightness.dark ? 0.055 : 0.08,
      ),
      focusColor: primary.withValues(
        alpha: brightness == Brightness.dark ? 0.08 : 0.12,
      ),
      disabledColor: palette.textDisabled,
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: primary,
        selectionColor: primary.withValues(alpha: .24),
        selectionHandleColor: primary,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: floating,
        modalBackgroundColor: floating,
        surfaceTintColor: Colors.transparent,
        dragHandleColor: palette.textDisabled,
      ),
      scaffoldBackgroundColor: palette.pageBackground,
      extensions: <ThemeExtension<dynamic>>[palette],
      textTheme: base.textTheme
          .copyWith(
            titleSmall: AppControlLayout.heading,
            bodyLarge: const TextStyle(fontSize: 16, height: 1.32),
            bodyMedium: const TextStyle(fontSize: 15, height: 1.34),
            bodySmall: const TextStyle(fontSize: 13, height: 1.38),
          )
          .apply(
            bodyColor: palette.textPrimary,
            displayColor: palette.textPrimary,
          ),
      primaryTextTheme: base.primaryTextTheme.apply(
        bodyColor: palette.textPrimary,
        displayColor: palette.textPrimary,
      ),
      iconTheme: IconThemeData(color: palette.textSecondary),
      dividerColor: palette.border,
      cardColor: palette.surface,
      canvasColor: palette.surface,
      dialogTheme: DialogThemeData(
        surfaceTintColor: Colors.transparent,
        backgroundColor: floating,
        titleTextStyle: base.textTheme.titleLarge?.copyWith(
          color: palette.textPrimary,
          fontWeight: FontWeight.w600,
        ),
        contentTextStyle: base.textTheme.bodyMedium?.copyWith(
          color: palette.textSecondary,
        ),
      ),
      appBarTheme: AppBarTheme(
        scrolledUnderElevation: 0,
        titleTextStyle:
            AppControlLayout.pageTitle.copyWith(color: palette.textPrimary),
        backgroundColor: palette.pageBackground,
        foregroundColor: palette.textPrimary,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        color: palette.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: AppControlLayout.groupShape,
      ),
      listTileTheme: ListTileThemeData(
        enableFeedback: false,
        textColor: palette.textPrimary,
        iconColor: palette.textSecondary,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          enableFeedback: false,
          backgroundColor: buttonBackground,
          foregroundColor: buttonForeground,
          elevation: const WidgetStatePropertyAll(0),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          ),
          shape: AppControlLayout.buttonShapeProperty,
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: AppControlLayout.buttonShape,
          enableFeedback: false,
          foregroundColor: colorScheme.normalAction.text,
          disabledForegroundColor: palette.textDisabled,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          enableFeedback: false,
          backgroundColor: buttonBackground,
          foregroundColor: buttonForeground,
          shape: AppControlLayout.buttonShapeProperty,
          side: const WidgetStatePropertyAll(BorderSide.none),
        ),
      ),
      iconButtonTheme: const IconButtonThemeData(
        style: ButtonStyle(
            enableFeedback: false, shape: AppControlLayout.buttonShapeProperty),
      ),
      checkboxTheme: const CheckboxThemeData(splashRadius: 8),
      switchTheme: SwitchThemeData(
        splashRadius: 12,
        thumbColor: WidgetStateProperty.resolveWith((states) {
          final disabled = states.contains(WidgetState.disabled);
          final selected = states.contains(WidgetState.selected);
          if (selected) {
            return disabled ? ink.withValues(alpha: 0.55) : ink;
          }
          return disabled
              ? palette.textDisabled.withValues(alpha: 0.7)
              : palette.textSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          final disabled = states.contains(WidgetState.disabled);
          final selected = states.contains(WidgetState.selected);
          if (selected) {
            return disabled ? palette.textDisabled.withValues(alpha: .4) : fill;
          }
          return palette.inputBackground.withValues(alpha: disabled ? 0.55 : 1);
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          final disabled = states.contains(WidgetState.disabled);
          final selected = states.contains(WidgetState.selected);
          if (selected) {
            return disabled ? fill.withValues(alpha: 0.42) : fill;
          }
          return (disabled ? palette.textDisabled : palette.textSecondary)
              .withValues(alpha: disabled ? 0.55 : 0.75);
        }),
        trackOutlineWidth: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected) ? 1.2 : 0.9),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: palette.inputBackground,
        hintStyle: TextStyle(color: palette.textSecondary),
        labelStyle: TextStyle(color: palette.textSecondary),
        border: roundedBorder,
        enabledBorder: roundedBorder,
        disabledBorder: roundedBorder.copyWith(
          borderSide: BorderSide(color: palette.textDisabled),
        ),
        focusedBorder: roundedBorder.copyWith(
          borderSide: BorderSide(color: primary, width: 1.4),
        ),
        errorBorder: roundedBorder.copyWith(
          borderSide: BorderSide(color: palette.error),
        ),
        focusedErrorBorder: roundedBorder.copyWith(
          borderSide: BorderSide(color: palette.error, width: 1.4),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: palette.surface,
        contentTextStyle: TextStyle(color: palette.textPrimary),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: palette.border),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: primary),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: palette.surface,
        indicatorColor: primary.withValues(alpha: 0.12),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            color: states.contains(WidgetState.selected)
                ? primary
                : palette.textSecondary,
          ),
        ),
      ),
    );
  }
}

typedef ActionPalette = ({Color fill, Color onFill, Color text});

extension ActionColors on ColorScheme {
  Color get controlInk => onPrimary;

  // Bright blue is a fill. Small text on light surfaces needs a deeper tone.
  Color get accentInk =>
      brightness == Brightness.light ? const Color(0xff0866bc) : primary;
  Color get successGreen =>
      (brightness == Brightness.dark ? AppPalette.dark : AppPalette.light)
          .success;
  Color get sliderFill => brightness == Brightness.dark
      ? const Color(0xff404248)
      : const Color(0xffe7e9ed);
  ActionPalette get normalAction =>
      (fill: primary, onFill: onPrimary, text: primary);
  ActionPalette get restartAction => (
        fill: Colors.orange,
        onFill: Colors.white,
        text: Colors.orange,
      );
  ActionPalette get deleteAction =>
      (fill: Colors.red, onFill: Colors.white, text: error);
}
