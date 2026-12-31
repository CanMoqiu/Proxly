import 'package:flutter/material.dart';

import '../../l10n/app_locale.dart';
import '../../theme/app_theme.dart';
import '../../theme/appearance.dart';

class ThemeSummary extends StatelessWidget {
  const ThemeSummary({super.key, required this.style});
  final Appearance style;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    Widget badge(Widget icon, String title) => Container(
        decoration: BoxDecoration(
            color: colors.surface, borderRadius: AppControlLayout.buttonRadius),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(width: 22, child: Center(child: icon)),
          const SizedBox(width: 7),
          Flexible(child: Text(title, style: theme.textTheme.labelMedium))
        ]));
    return LayoutBuilder(builder: (context, box) {
      final narrow =
          box.maxWidth < 200 + MediaQuery.textScalerOf(context).scale(60);
      final phone = RepaintBoundary(
          child: Container(
              width: 120,
              height: 227,
              decoration: BoxDecoration(
                  color: theme.scaffoldBackgroundColor,
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: [
                    BoxShadow(
                        color: colors.shadow.withValues(alpha: .12),
                        blurRadius: 16,
                        offset: const Offset(0, 5))
                  ]),
              clipBehavior: Clip.antiAlias,
              child: Stack(fit: StackFit.expand, children: [
                CustomPaint(
                    painter: _DashboardPainter(AppPalette.of(context), colors)),
                Align(
                    alignment: Alignment.bottomCenter,
                    child: NavigationSample(
                        floating: style.floating, glass: style.glass))
              ])));
      final details = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            badge(
                Container(
                    width: 21,
                    height: 13,
                    alignment: Alignment.bottomCenter,
                    padding: style.floating
                        ? const EdgeInsets.all(2)
                        : EdgeInsets.zero,
                    decoration: BoxDecoration(
                        border: Border.all(color: colors.accentInk),
                        borderRadius: BorderRadius.circular(3)),
                    child: Container(
                        height: 4,
                        decoration: BoxDecoration(
                            color: colors.accentInk,
                            borderRadius: BorderRadius.circular(
                                style.floating ? 3 : 0)))),
                tr(style.floating ? '悬浮' : '固定')),
            if (style.floating) ...[
              const SizedBox(height: AppControlLayout.inlineGap),
              badge(
                  Icon(Icons.water_drop_outlined,
                      size: 16, color: colors.accentInk),
                  tr(style.glass.label)),
            ],
          ]);
      return narrow
          ? Column(children: [phone, const SizedBox(height: 16), details])
          : Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              phone,
              const SizedBox(width: 20),
              Flexible(child: details)
            ]);
    });
  }
}

class NavigationSample extends StatelessWidget {
  const NavigationSample(
      {super.key, required this.floating, required this.glass});
  final bool floating;
  final GlassLevel glass;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final strong = floating && glass == GlassLevel.strong;
    return ExcludeSemantics(
        child: SizedBox(
            width: 120,
            height: 36,
            child: Stack(alignment: Alignment.bottomCenter, children: [
              Positioned.fill(
                  child: DecoratedBox(
                      decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          color: Theme.of(context).scaffoldBackgroundColor))),
              if (floating)
                Positioned(
                    left: 22,
                    right: 22,
                    bottom: 9,
                    height: 17,
                    child: DecoratedBox(
                        decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            gradient: LinearGradient(colors: [
                              c.primaryContainer,
                              c.primary,
                              c.tertiaryContainer
                            ])))),
              Container(
                  height: floating ? 25 : 29,
                  margin: floating
                      ? const EdgeInsets.fromLTRB(5, 0, 5, 5)
                      : EdgeInsets.zero,
                  decoration: BoxDecoration(
                      color: c.surface.withValues(
                          alpha: strong
                              ? .36
                              : floating
                                  ? .96
                                  : 1),
                      borderRadius: BorderRadius.circular(floating ? 18 : 0),
                      border: Border.all(
                          color: c.outlineVariant.withValues(alpha: .55),
                          width: .65)),
                  child: Row(children: [
                    for (final (i, icon) in const [
                      Icons.home_rounded,
                      Icons.hub_outlined,
                      Icons.link_rounded,
                      Icons.settings_rounded
                    ].indexed)
                      Expanded(
                          child: Center(
                              child: Container(
                                  width: 24,
                                  height: floating ? 20 : 16,
                                  decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(12),
                                      color: !floating || i != 0
                                          ? null
                                          : c.sliderFill),
                                  child: Icon(icon,
                                      size: 14,
                                      color: i == 0
                                          ? c.primary
                                          : c.onSurfaceVariant))))
                  ]))
            ])));
  }
}

class _DashboardPainter extends CustomPainter {
  const _DashboardPainter(this.palette, this.colors);
  final AppPalette palette;
  final ColorScheme colors;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    void block(double x, double y, double w, double h, Color c,
        [double radius = 2]) {
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(x, y, w, h), Radius.circular(radius)),
          paint..color = c);
    }

    final ink = colors.primary;
    final muted = palette.border;
    block(46, 12, 28, 4, palette.textPrimary);
    block(10, 12, 14, 4, muted);
    block(105, 11, 6, 6, ink, 3);
    for (final (y, h) in const [(25.0, 40.0), (71.0, 64.0), (141.0, 51.0)]) {
      block(7, y, 106, h, colors.surface, 8);
      block(14, y + 7, 24, 3, palette.textSecondary);
    }
    block(14, 43, 10, 10, muted, 3);
    block(30, 44, 32, 3, muted);
    block(30, 51, 22, 3, muted);
    block(88, 44, 17, 6, colors.successGreen, 3);
    for (var i = 0; i < 3; i++) {
      block(14 + i * 32, 88, 27, 10, palette.inputBackground, 3);
      block(14, 105 + i * 10, 92, 1, muted);
    }
    for (final (color, values) in [
      (ink, [118, 113, 115, 103, 111, 109, 117, 107, 110]),
      (colors.successGreen, [124, 118, 122, 117, 121, 115, 119, 118, 122])
    ]) {
      final path = Path()..moveTo(14, values.first.toDouble());
      for (var i = 1; i < values.length; i++) {
        path.lineTo(14 + i * 11.5, values[i].toDouble());
      }
      canvas.drawPath(
          path,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..strokeJoin = StrokeJoin.round);
    }
    block(14, 158, 92, 10, colors.restartAction.fill, 4);
    block(14, 173, 44, 10, colors.normalAction.fill, 4);
    block(62, 173, 44, 10, colors.normalAction.fill, 4);
    block(47, 162, 26, 2, colors.restartAction.onFill);
    block(26, 177, 20, 2, colors.normalAction.onFill);
    block(74, 177, 20, 2, colors.normalAction.onFill);
  }

  @override
  bool shouldRepaint(_DashboardPainter old) =>
      old.colors != colors || old.palette != palette;
}
