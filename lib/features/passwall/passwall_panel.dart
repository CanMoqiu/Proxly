import 'dart:async';

import 'package:flutter/material.dart';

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
  });

  final bool active;
  final int generation;

  @override
  State<PassWallPanel> createState() => _PassWallPanelState();
}

class _PassWallPanelState extends State<PassWallPanel> {
  final _adapter = const PassWallAdapter();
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
    if (!widget.active) {
      _refreshTimer?.cancel();
    } else if (!oldWidget.active) {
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

  Future<void> _read() => _perform(_adapter.inspectActive);

  Future<void> _perform(Future<PassWallStatus> Function(int) action) async {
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
    } catch (error) {
      if (!mounted || generation != widget.generation) return;
      setState(() {
        _status = null;
        _error = PassWallAdapter.failureMessage(error);
      });
    } finally {
      if (mounted && generation == widget.generation) {
        setState(() => _busy = false);
        _scheduleRead();
      }
    }
  }

  Future<void> _restart() async {
    final accepted = await AppPopup.dialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: Text(tr('重启 PassWall？')),
        content: Text(tr('重启期间，代理连接可能会暂时中断。')),
        actions: [
          AppActionButton(
            variant: AppButtonVariant.text,
            onPressed: () => AppPopup.close(context, false),
            child: Text(tr('取消')),
          ),
          AppActionButton(
            onPressed: () => AppPopup.close(context, true),
            child: Text(tr('重启')),
          ),
        ],
      ),
    );
    if (!mounted || accepted != true) return;
    await _perform((generation) async {
      final status = await _adapter.restart(generation);
      if (mounted && generation == widget.generation) {
        AppFeedback.showSnackBar(
          context,
          tr(status.running ? 'PassWall 已重启' : '未能确认 PassWall 已恢复运行'),
          tone:
              status.running ? AppFeedbackTone.success : AppFeedbackTone.error,
        );
      }
      return status;
    });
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
                  Text(tr(status.running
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
                  if (status.enabled)
                    SizedBox(
                      width: double.infinity,
                      child: DashboardOperationButton(
                        label: tr('重启 PassWall'),
                        icon: Icons.restart_alt_rounded,
                        warning: true,
                        enabled: !_busy,
                        onTap: _restart,
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
