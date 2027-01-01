import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../services/openclash_restart_coordinator.dart';

import '../../widgets/app_buttons.dart';
import '../../core/proxy_backends/passwall_adapter.dart';
import '../../l10n/app_locale.dart';
import '../../theme/app_theme.dart';
import '../../widgets/adaptive_ui.dart';
import '../../widgets/app_feedback.dart';
import '../../widgets/app_popup.dart';
import '../../widgets/dashboard/dashboard_button_style.dart';
import '../../widgets/dashboard/operation_button.dart';

class PassWallPanel extends StatefulWidget {
  const PassWallPanel({
    super.key,
    required this.active,
    required this.generation,
    this.onConnected,
    this.adapter = const PassWallAdapter(),
  });

  final VoidCallback? onConnected;
  final bool active;
  final int generation;
  final PassWallAdapter adapter;

  @override
  State<PassWallPanel> createState() => _PassWallPanelState();
}

class _PassWallPanelState extends State<PassWallPanel> {
  bool _confirming = false;
  Timer? _refreshTimer;
  PassWallStatus? _status;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_read());
    });
  }

  @override
  void didUpdateWidget(covariant PassWallPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.generation != oldWidget.generation) {
      _refreshTimer?.cancel();
      _busy = false;
      _status = null;
      _error = null;
      if (widget.active) unawaited(_read());
    } else if (!widget.active) {
      _refreshTimer?.cancel();
    } else if (!oldWidget.active && !_confirming) {
      unawaited(_read());
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }

  void _scheduleRead() {
    _refreshTimer?.cancel();
    if (widget.active && _error == null) {
      _refreshTimer = Timer(const Duration(seconds: 15), _read);
    }
  }

  Future<void> _read() => _perform(widget.adapter.inspectActive);

  Future<void> _perform(Future<PassWallStatus> Function(int) action,
      {bool changing = false}) async {
    if (!widget.active || _busy) return;
    _refreshTimer?.cancel();
    final generation = widget.generation;
    setState(() => _busy = true);
    try {
      final status = await action(generation);
      if (!mounted || generation != widget.generation) return;
      setState(() {
        _status = status;
        _error = null;
      });
      widget.onConnected?.call();
    } catch (error) {
      if (!mounted || generation != widget.generation) return;
      setState(() {
        _status = null;
        _error = changing
            ? '未能确认 PassWall 操作结果，请刷新状态。'
            : PassWallAdapter.failureMessage(error);
      });
    } finally {
      if (mounted && generation == widget.generation) {
        setState(() => _busy = false);
        _scheduleRead();
      }
    }
  }

  Future<void> _operate(PassWallAction action) async {
    if (_busy || _confirming || !widget.active) return;
    _confirming = true;
    final target = widget.generation;
    _refreshTimer?.cancel();
    final clearRuntimeLog = action == PassWallAction.restart &&
        OpenClashRestartCoordinator.readManualLogCleanup(
            await SharedPreferences.getInstance());
    if (!mounted || target != widget.generation || !widget.active) {
      _confirming = false;
      return;
    }
    final (title, confirm, success) = switch (action) {
      PassWallAction.start => ('启动 PassWall？', '启动', 'PassWall 已启动'),
      PassWallAction.stop => ('停止 PassWall？', '停止', 'PassWall 已停止'),
      PassWallAction.restart => ('重启 PassWall？', '重启', 'PassWall 已重启'),
    };
    final accepted = await AppPopup.dialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: Text(tr(title)),
        content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Text(tr(switch (action) {
                PassWallAction.stop => '停止后，使用该代理的设备可能无法联网。',
                PassWallAction.start => '将按路由器上的当前配置启动代理。',
                PassWallAction.restart => '重启期间，代理连接可能会暂时中断。'
              })),
              if (clearRuntimeLog) Text(tr('本次会先清空代理运行日志。')),
            ]),
        actions: [
          AppActionButton(
            variant: AppButtonVariant.text,
            onPressed: () => AppPopup.close(context, false),
            child: Text(tr('取消')),
          ),
          AppActionButton(
            onPressed: () => AppPopup.close(context, true),
            variant: action == PassWallAction.restart
                ? AppButtonVariant.caution
                : AppButtonVariant.primary,
            child: Text(tr(confirm)),
          ),
        ],
      ),
    );
    _confirming = false;
    if (!mounted || target != widget.generation || !widget.active) return;
    if (accepted != true) {
      _scheduleRead();
      return;
    }
    await _perform((generation) async {
      final status = await widget.adapter
          .operate(generation, action, clearRuntimeLog: clearRuntimeLog);
      if (mounted && generation == widget.generation) {
        AppFeedback.showSnackBar(
          context,
          tr(success),
          tone: AppFeedbackTone.success,
        );
      }
      return status;
    }, changing: true);
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final palette = AppPalette.of(context);
    return AdaptiveContent(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 24, 16, 24),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: palette.border, width: 0.5),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const Expanded(child: Text('PassWall')),
                  AppIconButton(
                    tooltip: tr('刷新'),
                    style: DashboardButtonStyle.icon,
                    onPressed: _busy ? null : _read,
                    icon: Icon(Icons.refresh_rounded,
                        size: 20, color: palette.textSecondary),
                  ),
                ]),
                if (_busy && status == null) const LinearProgressIndicator(),
                if (_error case final error?) Text(tr(error)),
                if (status != null) ...[
                  Text(tr(!status.known
                      ? '无法确认运行状态，请在 LuCI 中查看'
                      : status.running
                          ? '默认代理运行中'
                          : status.enabled
                              ? '未检测到默认代理进程'
                              : 'PassWall 已关闭')),
                  if (status.node case final node?)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(tr('默认节点')),
                      subtitle: Text(node),
                      trailing: status.core == null ? null : Text(status.core!),
                    ),
                ],
              ],
            ),
          ),
          if (status != null && status.enabled && status.known) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: palette.border, width: 0.5),
              ),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(tr('运行操作'),
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: palette.textPrimary)),
                    const SizedBox(height: 16),
                    if (status.running) ...[
                      DashboardOperationButton(
                          label: tr('重启 PassWall'),
                          icon: Icons.restart_alt_rounded,
                          warning: true,
                          enabled: !_busy,
                          onTap: () => _operate(PassWallAction.restart)),
                      const SizedBox(height: DashboardButtonStyle.spacing),
                      DashboardOperationButton(
                          label: tr('停止 PassWall'),
                          icon: Icons.stop_circle_outlined,
                          enabled: !_busy,
                          onTap: () => _operate(PassWallAction.stop)),
                    ] else
                      DashboardOperationButton(
                          label: tr('启动 PassWall'),
                          icon: Icons.play_circle_outline,
                          enabled: !_busy,
                          onTap: () => _operate(PassWallAction.start)),
                  ]),
            ),
          ],
        ],
      ),
    );
  }
}
