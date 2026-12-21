import '../app_buttons.dart';
import 'dashboard_card_titles.dart';
import 'package:flutter/material.dart';
import '../../l10n/app_locale.dart';
import '../../services/router_tool.dart';
import '../../theme/app_theme.dart';
import 'dashboard_button_style.dart';

class ClashStatusCard extends StatelessWidget {
  final bool loading, online, restartBusy, restartFailed;
  final String? error;
  final String coreVersion;
  final RouterTool? routerTool;
  final VoidCallback onRetry;
  const ClashStatusCard(
      {super.key,
      required this.loading,
      required this.online,
      required this.restartBusy,
      required this.restartFailed,
      required this.error,
      required this.coreVersion,
      this.routerTool,
      required this.onRetry});
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final cardBg = palette.surface, cardBorder = palette.border;
    final textPrimary = palette.textPrimary,
        textSecondary = palette.textSecondary;
    final statusColor = restartBusy
        ? palette.warning
        : restartFailed
            ? palette.error
            : online
                ? palette.success
                : textSecondary;
    final statusLabel = restartBusy
        ? '重启中'
        : restartFailed
            ? '重启失败'
            : online
                ? '运行中'
                : loading
                    ? '正在读取...'
                    : '未连接';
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
          Row(
            children: [
              Expanded(
                  child: Text(
                dashboardCardTitle(DashboardCardId.status),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: textPrimary,
                ),
              )),
              const SizedBox(width: 8),
              Flexible(
                  child:
                      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                        color: statusColor, shape: BoxShape.circle)),
                const SizedBox(width: 5),
                Flexible(
                    child: Text(
                  tr(statusLabel),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: restartBusy || restartFailed || online
                        ? statusColor
                        : textSecondary,
                  ),
                )),
              ])),
            ],
          ),
          if (!restartBusy && !restartFailed && error != null) ...[
            const SizedBox(height: 12),
            _StatusError(message: tr(error!), onRetry: onRetry),
          ],
          const SizedBox(height: 16),
          _StatusDetailRow(
              label: tr('代理软件'),
              value: routerTool == null ? '--' : tr(routerTool!.label)),
          const SizedBox(height: 12),
          _StatusDetailRow(label: tr('内核版本'), value: coreVersion),
        ],
      ),
    );
  }
}

class _StatusError extends StatelessWidget {
  const _StatusError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.inputBackground,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: LayoutBuilder(
          builder: (context, constraints) => Row(
            children: [
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    message,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: DashboardButtonStyle.spacing),
              ConstrainedBox(
                constraints:
                    BoxConstraints(maxWidth: constraints.maxWidth * .45),
                child: AppActionButton(
                  style: DashboardButtonStyle.action,
                  onPressed: onRetry,
                  child: Text(tr('重试'), textAlign: TextAlign.center),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusDetailRow extends StatelessWidget {
  const _StatusDetailRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Row(
      children: [
        Expanded(
            child: Text(
          label,
          style: TextStyle(fontSize: 12, color: palette.textSecondary),
        )),
        const SizedBox(width: 8),
        Flexible(
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 2,
              ),
              decoration: BoxDecoration(
                color: palette.inputBackground,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                value,
                style: TextStyle(
                  fontSize: 11,
                  color: palette.textPrimary,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
