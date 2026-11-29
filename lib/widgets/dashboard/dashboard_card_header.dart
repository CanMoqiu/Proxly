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
      DashboardCardId.overview => (Icons.show_chart_rounded, '活动连接、累计流量与实时速率'),
      DashboardCardId.operations => (Icons.build_outlined, '处理缓存、连接与代理服务'),
      DashboardCardId.currentYaml => (Icons.description_outlined, null),
      DashboardCardId.quickSettings => (Icons.tune_rounded, null),
    };
    return Row(
      children: [
        Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: palette.inputBackground,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            icon,
            key: ValueKey('add_card_icon_${card.name}'),
            size: 20,
            color: palette.textSecondary,
          ),
        ),
        const SizedBox(width: 12),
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
              if (description != null) ...[
                const SizedBox(height: 2),
                Text(
                  tr(description),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: palette.textSecondary),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
