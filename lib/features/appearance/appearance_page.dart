import 'package:flutter/material.dart';

import '../../l10n/app_locale.dart';
import '../../main.dart' show ProxlyApp;
import '../../theme/app_theme.dart';
import '../../theme/appearance.dart';
import '../../widgets/adaptive_ui.dart';
import '../../widgets/app_buttons.dart';
import '../../widgets/app_feedback.dart';
import '../onboarding/setup_theme_preview.dart';
import 'theme_summary.dart';

class AppearancePage extends StatefulWidget {
  const AppearancePage({super.key, required this.onMode, this.onAppearance});
  final Future<void> Function(ThemeMode) onMode;
  final Future<void> Function(Appearance)? onAppearance;

  @override
  State<AppearancePage> createState() => _AppearancePageState();
}

class _AppearancePageState extends State<AppearancePage> {
  bool saving = false;

  Future<void> update(Future<void> Function() change) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      await change();
    } catch (_) {
      if (mounted) {
        AppFeedback.showSnackBar(context, tr('主题保存失败'),
            tone: AppFeedbackTone.error);
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  void _changeAppearance(Appearance appearance) =>
      update(() => widget.onAppearance?.call(appearance) ?? appearance.save());

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
      valueListenable: Appearance.current,
      builder: (context, style, _) {
        final mode = ProxlyApp.activeThemeMode;
        final palette = AppPalette.of(context);

        return Scaffold(
          appBar: AppBar(
              centerTitle: true,
              title: Text(tr('外观主题'), style: AppControlLayout.pageTitle),
              scrolledUnderElevation: 0,
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(.5),
                child: Container(height: .5, color: palette.border),
              ),
              leading: AppIconButton(
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: () => Navigator.maybePop(context))),
          body: SafeArea(
              bottom: false,
              child: AdaptiveContent(
                  child: ListView(
                      padding: AdaptiveScrollPadding.page(context,
                          top: 24, bottom: 40),
                      children: [
                    ThemeSummary(style: style),
                    SettingsSection(
                        title: tr('外观模式'),
                        dividerIndent: 72,
                        children: [
                          for (final (value, label) in const [
                            (ThemeMode.system, '跟随系统'),
                            (ThemeMode.light, '浅色'),
                            (ThemeMode.dark, '深色')
                          ])
                            _Choice(
                                label: label,
                                selected: mode == value,
                                preview: _Thumb(value, style),
                                onTap: saving || mode == value
                                    ? null
                                    : () => update(() => widget.onMode(value))),
                        ]),
                    SettingsSection(
                        title: tr('纯黑模式'),
                        dividerIndent: 72,
                        children: [
                          for (final black in [false, true])
                            _Choice(
                                label: black ? '纯黑' : '标准',
                                selected: style.black == black,
                                preview: _Thumb(ThemeMode.dark,
                                    style.copyWith(black: black)),
                                onTap: saving || style.black == black
                                    ? null
                                    : () => _changeAppearance(
                                        style.copyWith(black: black))),
                        ]),
                    SettingsSection(
                        title: tr('底栏样式'),
                        dividerIndent: 72,
                        children: [
                          for (final value in [false, true])
                            _Choice(
                                label: value ? '悬浮' : '固定',
                                selected: style.floating == value,
                                preview: _BarSample(floating: value),
                                onTap: saving || style.floating == value
                                    ? null
                                    : () => _changeAppearance(
                                        style.copyWith(floating: value))),
                        ]),
                    SettingsSection(
                        title: tr('切换动画'),
                        dividerIndent: 72,
                        children: [
                          for (final value in TabMotion.values)
                            _Choice(
                                label: value.label,
                                selected: style.motion == value,
                                preview: _MotionSample(value),
                                onTap: saving || style.motion == value
                                    ? null
                                    : () => _changeAppearance(
                                        style.copyWith(motion: value))),
                        ]),
                    if (style.floating)
                      SettingsSection(
                          title: tr('底栏效果'),
                          dividerIndent: 72,
                          children: [
                            for (final value in GlassLevel.values)
                              _Choice(
                                  label: value.label,
                                  selected: style.glass == value,
                                  preview:
                                      _BarSample(floating: true, glass: value),
                                  onTap: saving || style.glass == value
                                      ? null
                                      : () => _changeAppearance(
                                          style.copyWith(glass: value))),
                          ]),
                  ]))),
        );
      });
}

class _Choice extends StatelessWidget {
  const _Choice(
      {required this.label,
      required this.selected,
      required this.preview,
      required this.onTap});
  final String label;
  final bool selected;
  final Widget preview;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
      selected: selected,
      button: true,
      child: AppInkWell(
          onTap: onTap,
          child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              child: Row(children: [
                preview,
                const SizedBox(width: 12),
                Expanded(
                    child: Text(tr(label),
                        style: TextStyle(
                            fontSize: 15,
                            color: AppPalette.of(context).textPrimary))),
                if (selected)
                  Icon(Icons.check_rounded,
                      color: Theme.of(context).colorScheme.primary),
              ]))));
}

class _Thumb extends StatelessWidget {
  const _Thumb(this.mode, this.style);
  final ThemeMode mode;
  final Appearance style;
  @override
  Widget build(BuildContext context) => ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
          width: 44,
          height: 30,
          child: mode != ThemeMode.system
              ? SetupThemePreview(mode, appearance: style)
              : Stack(fit: StackFit.expand, children: [
                  SetupThemePreview(ThemeMode.light, appearance: style),
                  ClipPath(
                      clipper: const _SplitScreen(),
                      child:
                          SetupThemePreview(ThemeMode.dark, appearance: style)),
                ])));
}

class _SplitScreen extends CustomClipper<Path> {
  const _SplitScreen();
  @override
  Path getClip(Size size) => Path()
    ..moveTo(size.width * .65, 0)
    ..lineTo(size.width, 0)
    ..lineTo(size.width, size.height)
    ..lineTo(size.width * .35, size.height)
    ..close();
  @override
  bool shouldReclip(_SplitScreen oldClipper) => false;
}

class _MotionSample extends StatelessWidget {
  const _MotionSample(this.motion);
  final TabMotion motion;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget page(double left, double opacity) => Positioned(
          left: left,
          top: 4,
          bottom: 4,
          width: 17,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surface.withValues(alpha: opacity),
              borderRadius: BorderRadius.circular(3),
              border:
                  Border.all(color: colors.primary.withValues(alpha: opacity)),
            ),
            child: Padding(
              padding: const EdgeInsets.all(3),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                        width: 7,
                        height: 2,
                        color: colors.primary.withValues(alpha: opacity)),
                    const SizedBox(height: 3),
                    Container(
                        height: 6,
                        color: colors.primary.withValues(alpha: .25 * opacity)),
                  ]),
            ),
          ),
        );
    return ExcludeSemantics(
      child: Container(
        width: 44,
        height: 30,
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Stack(
            alignment: Alignment.center,
            children: switch (motion) {
              TabMotion.none => [
                  page(13.5, .45),
                  Icon(Icons.block_rounded, size: 18, color: colors.accentInk),
                ],
              TabMotion.slide => [
                  page(3, .45),
                  page(24, 1),
                  Icon(Icons.arrow_forward_rounded,
                      size: 16, color: colors.accentInk),
                ],
              TabMotion.fade => [page(5, .22), page(13.5, .52), page(22, 1)],
            }),
      ),
    );
  }
}

class _BarSample extends StatelessWidget {
  const _BarSample({required this.floating, this.glass});
  final bool floating;
  final GlassLevel? glass;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final enhanced = glass == GlassLevel.strong;
    final inset = floating ? 4.0 : 0.0;
    return ExcludeSemantics(
      child: Container(
        width: 44,
        height: 30,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Stack(children: [
          if (glass == null) ...[
            Positioned(
                left: 5,
                top: 5,
                width: 19,
                height: 3,
                child: DecoratedBox(
                    decoration: BoxDecoration(
                        color: colors.onSurface.withValues(alpha: .32),
                        borderRadius: BorderRadius.circular(2)))),
            Positioned(
                left: 5,
                right: 5,
                top: 10,
                height: 2,
                child:
                    ColoredBox(color: colors.onSurface.withValues(alpha: .12))),
          ] else
            Positioned.fill(
                child: DecoratedBox(
                    decoration: BoxDecoration(
                        gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                  colors.primaryContainer,
                  colors.primary,
                  colors.tertiary
                ],
                            stops: const [
                  0,
                  .55,
                  1
                ])))),
          Positioned(
            left: inset,
            right: inset,
            bottom: glass == null ? inset : 8,
            height: glass == null ? 11 : 14,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surface.withValues(alpha: enhanced ? .39 : .96),
                borderRadius: BorderRadius.circular(floating ? 8 : 0),
                border: Border.all(
                    color: enhanced ? Colors.white70 : colors.outlineVariant,
                    width: .7),
              ),
              child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    for (var i = 0; i < 4; i++)
                      DecoratedBox(
                          decoration: BoxDecoration(
                            color: i == 0
                                ? colors.primary
                                : colors.onSurfaceVariant,
                            shape: BoxShape.circle,
                          ),
                          child: SizedBox.square(dimension: i == 0 ? 5 : 3)),
                  ]),
            ),
          ),
        ]),
      ),
    );
  }
}
