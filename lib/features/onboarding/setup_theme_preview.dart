import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../../theme/appearance.dart';

class SetupThemePreview extends StatelessWidget {
  const SetupThemePreview(this.mode, {super.key, this.appearance});

  final Appearance? appearance;

  final ThemeMode mode;

  @override
  Widget build(BuildContext context) {
    final dark = mode == ThemeMode.dark;
    final style = appearance ?? Appearance.current.value;
    final theme = dark ? AppTheme.dark(style) : AppTheme.light(style);
    return RepaintBoundary(
        child: CustomPaint(
      painter: _DashboardPreviewPainter(
        theme.extension<AppPalette>()!,
        theme.colorScheme.primary,
      ),
    ));
  }
}

class _DashboardPreviewPainter extends CustomPainter {
  const _DashboardPreviewPainter(this.palette, this.primary);

  final AppPalette palette;
  final Color primary;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    void block(double x, double y, double width, double height, Color color,
        [double radius = 3]) {
      paint.color = color;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, width, height),
          Radius.circular(radius),
        ),
        paint,
      );
    }

    canvas.save();
    canvas.scale(size.width / 160, size.height / 90);
    block(0, 0, 160, 90, palette.pageBackground, 0);
    block(9, 9, 142, 16, palette.border, 5);
    block(9, 31, 83, 40, palette.surface, 5);
    block(98, 31, 53, 40, palette.border, 5);
    block(16, 39, 18, 18, palette.inputBackground, 5);
    block(21, 44, 8, 8, primary, 4);
    block(41, 40, 38, 4, palette.textSecondary);
    block(41, 50, 24, 3, palette.border);
    block(16, 62, 69, 3, primary);
    block(105, 51, 39, 13, primary, 4);
    block(9, 76, 142, 8, palette.border, 4);
    block(16, 78, 26, 4, primary, 2);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DashboardPreviewPainter oldDelegate) =>
      oldDelegate.palette != palette || oldDelegate.primary != primary;
}
