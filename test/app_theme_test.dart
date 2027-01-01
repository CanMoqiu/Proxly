import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proxly/theme/app_theme.dart';
import 'package:proxly/theme/appearance.dart';
import 'package:proxly/features/appearance/appearance_page.dart';
import 'package:proxly/features/appearance/theme_summary.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:proxly/widgets/adaptive_ui.dart';

void _expectPrimaryComponents(ThemeData theme, Color primary) {
  const enabled = <WidgetState>{};

  expect(theme.colorScheme.primary, primary);
  expect(
    theme.filledButtonTheme.style!.backgroundColor!.resolve(enabled),
    theme.colorScheme.normalAction.fill,
  );
  expect(
    theme.textButtonTheme.style!.foregroundColor!.resolve(enabled),
    theme.colorScheme.primary,
  );
  final outlined = theme.outlinedButtonTheme.style!;
  expect(outlined.foregroundColor!.resolve(enabled),
      theme.colorScheme.normalAction.onFill);
  expect(outlined.backgroundColor!.resolve(enabled),
      theme.colorScheme.normalAction.fill);
  expect(outlined.side!.resolve(enabled), BorderSide.none);
  expect(
    theme.switchTheme.thumbColor!.resolve({WidgetState.selected}),
    Colors.white,
  );
  expect(
    theme.switchTheme.trackColor!.resolve({WidgetState.selected}),
    Colors.blue,
  );
  expect(
    theme.switchTheme.trackOutlineColor!.resolve({WidgetState.selected}),
    Colors.blue,
  );
  expect(
    theme.switchTheme.trackOutlineWidth!.resolve({WidgetState.selected}),
    1.2,
  );
  expect(
    theme.switchTheme.trackOutlineColor!.resolve(const <WidgetState>{}),
    isNot(equals(Colors.transparent)),
  );
  expect(
    theme.switchTheme.trackOutlineWidth!.resolve(const <WidgetState>{}),
    0.9,
  );
  expect(
    theme.switchTheme.trackOutlineColor!.resolve({WidgetState.disabled}),
    isNot(equals(Colors.transparent)),
  );
  expect(theme.progressIndicatorTheme.color, primary);
  expect(
    theme.navigationBarTheme.indicatorColor,
    primary.withValues(alpha: 0.12),
  );

  final focusedBorder =
      theme.inputDecorationTheme.focusedBorder! as OutlineInputBorder;
  expect(focusedBorder.borderSide.color, primary);

  final palette = theme.extension<AppPalette>()!;
  expect(theme.scaffoldBackgroundColor, palette.pageBackground);
  expect(theme.cardColor, palette.surface);
  expect(theme.inputDecorationTheme.fillColor, palette.inputBackground);
  expect(theme.dividerColor, palette.border);
}

void main() {
  test(
      'default blue is exact across brightness, fallback and previous preferences',
      () {
    const blue = Color(0xff2196f3);
    expect(Appearance.decode('system:0:0').encoded, '2196F3:0:0:0:3');
    expect(Appearance.decode('1A73E8:1:1:0:1:0:0').encoded, '2196F3:1:1:0:3');
    expect(Appearance.decode('1E90FF:1:1:2:2').encoded, '2196F3:1:1:2:2');
    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      expect(theme.colorScheme.primary.toARGB32(), blue.toARGB32());
      final dark = theme.brightness == Brightness.dark;
      expect(theme.filledButtonTheme.style!.backgroundColor!.resolve({}),
          Colors.blue);
      expect(theme.filledButtonTheme.style!.foregroundColor!.resolve({}),
          Colors.white);
      expect(
          theme.colorScheme.primaryContainer,
          Color.alphaBlend(Colors.blue.withValues(alpha: dark ? .18 : .12),
              dark ? const Color(0xff282a2f) : const Color(0xfff4f5f7)));
    }
  });

  test('appearance validates preferences and caches matching palettes', () {
    for (final invalid in [null, true, 'FFFF:1:1', '123456:2:0', 'system:0']) {
      expect(Appearance.decode(invalid).encoded, const Appearance().encoded);
    }
    const standard = Appearance();
    final black = standard.copyWith(black: true, floating: true);
    expect(Appearance.decode(black.encoded).encoded, black.encoded);
    expect(AppTheme.light(standard), same(AppTheme.light(black)));
    expect(AppTheme.dark(black).scaffoldBackgroundColor, Colors.black);
    expect(AppTheme.dark(black).cardColor, isNot(Colors.black));
    expect(
        AppTheme.dark(standard).scaffoldBackgroundColor, isNot(Colors.black));
    expect(Appearance.decode('8157CE:1:1:1:2').encoded, '2196F3:1:1:1:2');
    expect(Appearance.decode('system:1:1:2:0:110:2').encoded, '2196F3:1:1:2:3');
    expect(Appearance.decode('2196F3:0:1:1:1').glass, GlassLevel.gaussian);
    expect(Appearance.decode('00866B:0:1:2:2:90:1').glass, GlassLevel.strong);
  });

  test('foreground contrast remains readable for light and dark actions', () {
    const style = Appearance();
    for (final theme in [
      AppTheme.light(style),
      AppTheme.dark(style),
      AppTheme.dark(style.copyWith(black: true))
    ]) {
      final scheme = theme.colorScheme;
      final palette = theme.extension<AppPalette>()!;
      expect(scheme.primary, Colors.blue);
      expect(scheme.successGreen, palette.success);
      expect(palette.latency(399), palette.success);
      expect(palette.latency(400), palette.warning);
      expect(palette.latency(800), palette.error);
      expect(scheme.restartAction.fill, Colors.orange);
      expect(scheme.restartAction.text, scheme.restartAction.fill);
      expect(palette.surface, isNot(palette.inputBackground));
      expect({
        scheme.normalAction.onFill,
        scheme.restartAction.text,
        scheme.deleteAction.text
      }, hasLength(3));
      for (final pair in [
        (scheme.primaryContainer, scheme.onPrimaryContainer),
        (scheme.accentInk, scheme.surface),
        if (theme.brightness == Brightness.dark)
          (scheme.surface, scheme.restartAction.text),
        (scheme.surfaceContainerHigh, scheme.deleteAction.text),
        (palette.textSecondary, palette.inputBackground),
        (
          palette.warning,
          theme.brightness == Brightness.dark ? Colors.black : Colors.white
        ),
        (palette.success, palette.surface),
        (scheme.error, scheme.onError),
      ]) {
        final a = pair.$1.computeLuminance() + .05;
        final b = pair.$2.computeLuminance() + .05;
        expect(a > b ? a / b : b / a, greaterThanOrEqualTo(4.5),
            reason: pair.toString());
      }
    }
  });

  testWidgets('appearance choices apply directly and restore after saving',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    Appearance.current.value = const Appearance();
    addTearDown(() => Appearance.current.value = const Appearance());
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    ThemeMode? selected;
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light(),
        home: AppearancePage(onMode: (mode) async {
          selected = mode;
        })));
    expect(find.byType(ThemeSummary), findsOneWidget);
    final choiceCard = find
        .ancestor(
          of: find.text('Dark'),
          matching: find.byWidgetPredicate(
              (w) => w is Material && w.shape is RoundedRectangleBorder),
        )
        .first;
    expect(tester.getBottomLeft(find.text('Appearance')).dy,
        lessThan(tester.getTopLeft(choiceCard).dy));
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(selected, ThemeMode.dark);
    await tester.tap(find.text('Pure black'));
    await tester.pumpAndSettle();
    expect(Appearance.current.value.black, isTrue);
    expect(find.text('Theme color'), findsNothing);
    expect(find.byIcon(Icons.add_rounded), findsNothing);
    await tester.scrollUntilVisible(find.text('Transition animation'), 140);
    expect(find.text('Transition animation'), findsOneWidget);
    expect(find.text('Bottom bar effects'), findsNothing);
    for (final label in ['Floating', 'Slide', 'Standard', 'Enhanced']) {
      final choice = find.text(label).last;
      await tester.scrollUntilVisible(choice, 140);
      await tester.pumpAndSettle();
      await tester.tap(choice);
      await tester.pumpAndSettle();
      if (label == 'Floating') {
        await tester.scrollUntilVisible(find.text('Bottom bar effects'), 140);
        expect(find.text('Bottom bar effects'), findsOneWidget);
      }
      if (label == 'Standard') {
        expect(Appearance.decode(Appearance.current.value.encoded).glass,
            GlassLevel.gaussian);
      }
    }
    expect(find.text('Off'), findsNothing);
    expect(find.text('Font'), findsNothing);
    expect(find.text('Text size'), findsNothing);
    expect(Appearance.current.value.encoded, '2196F3:1:1:1:2');
    Appearance.current.value = const Appearance();
    await Appearance.restore(await SharedPreferences.getInstance());
    expect(Appearance.current.value.encoded, '2196F3:1:1:1:2');
  });

  test('ripple colors follow the surface and support explicit opt-out', () {
    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      final scheme = theme.colorScheme;
      final dark = theme.brightness == Brightness.dark;
      const pressed = {WidgetState.pressed};
      for (final ripple in AppRipple.values) {
        final style = ripple.apply(const ButtonStyle(), scheme, true);
        expect(style.overlayColor!.resolve(pressed), Colors.transparent);
        expect((style.splashFactory! as AppRippleFactory).tint,
            ripple.color(scheme));
        expect(ripple.factory(scheme, false), NoSplash.splashFactory);
      }
      expect(AppRipple.filled.color(scheme),
          (dark ? Colors.black : Colors.white).withValues(alpha: .17));
      expect(AppRipple.outlined.color(scheme),
          scheme.primary.withValues(alpha: dark ? .12 : .08));
    }
  });

  test('light theme shares one primary color across Material components', () {
    _expectPrimaryComponents(AppTheme.light(), AppTheme.lightPrimary);
  });

  test('dark theme shares one primary color across Material components', () {
    _expectPrimaryComponents(AppTheme.dark(), AppTheme.darkPrimary);
  });

  test('dark theme accents have legible contrast with their surfaces', () {
    final colors = AppTheme.dark().colorScheme;
    for (final pair in [
      (colors.primary, colors.surface),
      (colors.error, colors.onError),
      (AppPalette.dark.warning, Colors.black)
    ]) {
      expect(
          (pair.$1.computeLuminance() + .05) /
              (pair.$2.computeLuminance() + .05),
          greaterThanOrEqualTo(4.5));
    }
  });

  test('filled actions use the shared app button geometry', () {
    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      final style = theme.filledButtonTheme.style!;
      final shape = style.shape!.resolve({})! as RoundedRectangleBorder;

      expect(style.backgroundColor!.resolve({}),
          theme.colorScheme.normalAction.fill);
      expect(style.elevation!.resolve({}), 0);
      expect(
        style.padding!.resolve({}),
        const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      );
      expect(shape.borderRadius, BorderRadius.circular(12));
      expect(style.textStyle!.resolve({})?.fontSize, 14);
      expect(style.textStyle!.resolve({})?.fontWeight, FontWeight.w500);
    }
  });

  test('native UI no longer contains alternate hard-coded primary blues', () {
    const legacyActionColors = [
      'Color(0xFF1A73E8)',
      'Color(0xFF378ADD)',
      'Color(0xFF4DA3F5)',
    ];
    final dartFiles = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .where(
          (file) => !file.path.endsWith(
            'theme${Platform.pathSeparator}app_theme.dart',
          ),
        );

    for (final file in dartFiles) {
      final source = file.readAsStringSync();
      for (final color in legacyActionColors) {
        expect(source, isNot(contains(color)), reason: file.path);
      }
    }
  });

  testWidgets('theme selector uses the active color scheme primary', (
    tester,
  ) async {
    Future<void> pump(ThemeData theme, bool isDark) {
      return tester.pumpWidget(
        MaterialApp(
          theme: isDark ? AppTheme.light() : theme,
          darkTheme: isDark ? theme : AppTheme.dark(),
          themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
          home: Scaffold(
            body: ThemeModeSelector(
              mode: ThemeMode.light,
              isDark: isDark,
              lightLabel: 'Light',
              darkLabel: 'Dark',
              followSystemLabel: 'Follow system',
              onChanged: (_) {},
            ),
          ),
        ),
      );
    }

    for (final entry in [
      (theme: AppTheme.light(), isDark: false),
      (theme: AppTheme.dark(), isDark: true),
    ]) {
      await pump(entry.theme, entry.isDark);
      await tester.pumpAndSettle();

      final selectedButton = tester.widget<AnimatedContainer>(
        find.descendant(
          of: find.byKey(const ValueKey('theme_mode_light')),
          matching: find.byType(AnimatedContainer),
        ),
      );
      final border =
          (selectedButton.decoration! as BoxDecoration).border! as Border;
      expect(border.top.color, entry.theme.colorScheme.primary);
      expect(
        tester
            .widget<Switch>(
              find.byKey(const ValueKey('theme_mode_system_switch')),
            )
            .activeThumbColor,
        isNull,
      );
    }
  });
}
