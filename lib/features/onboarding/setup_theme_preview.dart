import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

class SetupThemePreview extends StatelessWidget {
  const SetupThemePreview(this.mode, {super.key});

  final ThemeMode mode;

  @override
  Widget build(BuildContext context) {
    final dark = mode == ThemeMode.dark;
    final palette = dark ? AppPalette.dark : AppPalette.light;
    return CustomPaint(
      painter: _DashboardPreviewPainter(
        palette,
        dark ? AppTheme.darkPrimary : AppTheme.lightPrimary,
      ),
    );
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
    block(9, 76, 142, 8, palette.border, 4);
    block(16, 78, 26, 4, primary, 2);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_DashboardPreviewPainter oldDelegate) =>
      oldDelegate.palette != palette || oldDelegate.primary != primary;
}
