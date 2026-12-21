import 'package:flutter/material.dart';

import '../../l10n/app_locale.dart';
import '../../theme/app_theme.dart';
import 'dashboard_card_titles.dart';

class DashboardCardHeader extends StatelessWidget {
  const DashboardCardHeader({super.key, required this.card});

  final DashboardCardId card;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final theme = Theme.of(context);
    final (icon, description) = switch (card) {
      DashboardCardId.status => (Icons.sensors_rounded, '控制器连接与内核信息'),
      DashboardCardId.traffic => (Icons.data_usage_rounded, '订阅用量与剩余配额'),
      DashboardCardId.overview => (null, '活动连接、累计流量与实时速率'),
      DashboardCardId.operations => (Icons.build_outlined, '处理缓存、连接与代理服务'),
      DashboardCardId.currentYaml => (
          Icons.description_outlined,
          '查看、切换和编辑 YAML 配置'
        ),
      DashboardCardId.quickSettings => (Icons.tune_rounded, '调整代理模式与常用选项'),
    };
    final iconKey = ValueKey('add_card_icon_${card.name}');
    return Row(
      children: [
        Container(
          width: AppControlLayout.rowIconBox,
          height: AppControlLayout.rowIconBox,
          decoration: BoxDecoration(
            color: palette.inputBackground,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Center(
            child: icon == null
                ? CustomPaint(
                    key: iconKey,
                    size: const Size.square(20),
                    painter: _OverviewIconPainter(palette.textSecondary),
                  )
                : Icon(icon,
                    key: iconKey, size: 20, color: palette.textSecondary),
          ),
        ),
        const SizedBox(width: AppControlLayout.rowGap),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                dashboardCardTitle(card),
                style: theme.textTheme.bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 2),
              Text(
                tr(description),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: palette.textSecondary),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _OverviewIconPainter extends CustomPainter {
  const _OverviewIconPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.65
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final axes = Path()
      ..moveTo(3.5, 3)
      ..lineTo(3.5, 20.5)
      ..lineTo(21, 20.5)
      ..moveTo(1.5, 5)
      ..lineTo(3.5, 3)
      ..lineTo(5.5, 5)
      ..moveTo(19, 18.5)
      ..lineTo(21, 20.5)
      ..lineTo(19, 22.5);
    final trend = Path()
      ..moveTo(7, 16.5)
      ..lineTo(10.5, 12.5)
      ..lineTo(14, 14.5)
      ..lineTo(19, 8);
    canvas.drawPath(axes, paint);
    canvas.drawPath(trend, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OverviewIconPainter oldDelegate) =>
      oldDelegate.color != color;
}
