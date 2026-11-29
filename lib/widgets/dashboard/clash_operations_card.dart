import 'dashboard_card_titles.dart';
import 'package:flutter/material.dart';
import '../../l10n/app_locale.dart';
import '../../theme/app_theme.dart';
import 'operation_button.dart';
import 'dashboard_button_style.dart';

class ClashOperationsCard extends StatelessWidget {
  final String restartLabel;
  final bool canRestart;
  final bool busy, flushingDns, flushingFakeIp, closingConnections;
  final VoidCallback onRestart, onFlushDns, onFlushFakeIp, onCloseConnections;
  const ClashOperationsCard(
      {super.key,
      required this.restartLabel,
      this.canRestart = true,
      required this.busy,
      required this.flushingDns,
      required this.flushingFakeIp,
      required this.closingConnections,
      required this.onRestart,
      required this.onFlushDns,
      required this.onFlushFakeIp,
      required this.onCloseConnections});
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final cardBg = palette.surface, cardBorder = palette.border;
    final textColor = palette.textPrimary;
    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: cardBorder, width: 0.5),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            dashboardCardTitle(DashboardCardId.operations),
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: textColor,
            ),
          ),
          const SizedBox(height: 16),
          if (canRestart)
            SizedBox(
              width: double.infinity,
              child: DashboardOperationButton(
                key: const ValueKey('maintenance_restart'),
                label: tr(restartLabel),
                icon: Icons.restart_alt_rounded,
                warning: true,
                enabled: !busy && canRestart,
                onTap: onRestart,
              ),
            ),
          if (canRestart) const SizedBox(height: DashboardButtonStyle.spacing),
          Row(
            children: [
              Expanded(
                child: DashboardOperationButton(
                  key: const ValueKey('maintenance_flush_dns'),
                  label: tr(flushingDns ? '清理中' : '清理 DNS 缓存'),
                  icon: Icons.dns_rounded,
                  enabled: !busy,
                  onTap: onFlushDns,
                ),
              ),
              const SizedBox(width: DashboardButtonStyle.spacing),
              Expanded(
                child: DashboardOperationButton(
                  key: const ValueKey(
                    'maintenance_close_connections',
                  ),
                  label: tr(closingConnections ? '关闭中' : '关闭连接'),
                  icon: Icons.link_off_rounded,
                  enabled: !busy,
                  onTap: onCloseConnections,
                ),
              ),
            ],
          ),
          const SizedBox(height: DashboardButtonStyle.spacing),
          SizedBox(
            width: double.infinity,
            child: DashboardOperationButton(
              key: const ValueKey('maintenance_flush_fake_ip'),
              label: tr(flushingFakeIp ? '清理中' : '清空 Fake IP 缓存'),
              icon: Icons.cached_rounded,
              enabled: !busy,
              onTap: onFlushFakeIp,
            ),
          ),
        ],
      ),
    );
  }
}
