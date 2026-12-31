import '../../core/files/cache_guard.dart';
import 'package:flutter/material.dart';

import '../../l10n/app_locale.dart';
import '../../services/startup_cache_maintenance.dart';
import '../../theme/app_theme.dart';
import '../../utils/traffic_formatter.dart';
import '../../widgets/app_buttons.dart';
import '../../widgets/app_feedback.dart';
import 'storage_usage.dart';

class CacheCleanupRow extends StatefulWidget {
  const CacheCleanupRow({
    super.key,
    this.readUsage = CacheUsage.read,
    this.maintenance,
  });

  final Future<int?> Function() readUsage;
  final StartupCacheMaintenance? maintenance;

  @override
  State<CacheCleanupRow> createState() => _CacheCleanupRowState();
}

class _CacheCleanupRowState extends State<CacheCleanupRow> {
  late Future<int?> _usage = widget.readUsage();
  bool _clearing = false;
  StartupCacheMaintenance get _maintenance =>
      widget.maintenance ?? StartupCacheMaintenance.instance;

  @override
  void initState() {
    super.initState();
    _maintenance.revision.addListener(_refresh);
  }

  @override
  void didUpdateWidget(CacheCleanupRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.maintenance != widget.maintenance) {
      (oldWidget.maintenance ?? StartupCacheMaintenance.instance)
          .revision
          .removeListener(_refresh);
      _maintenance.revision.addListener(_refresh);
      _usage = widget.readUsage();
    }
  }

  void _refresh() {
    if (_clearing) return;
    final next = widget.readUsage();
    setState(() {
      _usage = next;
    });
  }

  @override
  void dispose() {
    _maintenance.revision.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _clear() async {
    if (_clearing) return;
    setState(() => _clearing = true);
    var success = false;
    var partial = false;
    try {
      await _maintenance.clearManualCache();
      success = true;
    } on PartialCleanup {
      partial = true;
    } catch (_) {
      // Refresh the estimate even when only some cleanup operations succeed.
    }
    if (!mounted) return;
    final usage = widget.readUsage();
    setState(() {
      _usage = usage;
      _clearing = false;
    });
    AppFeedback.showSnackBar(
      context,
      tr(partial
          ? '部分缓存未清理，请稍后重试'
          : success
              ? '缓存清理完成'
              : '无法清理缓存，请重试'),
      tone: partial
          ? AppFeedbackTone.info
          : success
              ? AppFeedbackTone.success
              : AppFeedbackTone.error,
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      constraints:
          const BoxConstraints(minHeight: AppControlLayout.actionRowHeight),
      padding: const EdgeInsets.symmetric(horizontal: AppControlLayout.inset),
      child: Row(
        children: [
          Expanded(
            child: Text(tr('清理缓存'),
                style: TextStyle(fontSize: 13, color: palette.textPrimary)),
          ),
          const SizedBox(width: AppControlLayout.inlineGap),
          Expanded(
            child: FutureBuilder<int?>(
              future: _usage,
              builder: (context, snapshot) {
                final size = snapshot.data;
                final pending =
                    snapshot.connectionState != ConnectionState.done;
                final label = size != null
                    ? tr('约 {size}').replaceFirst(
                        '{size}', TrafficFormatter.formatBytes(size))
                    : tr(pending ? '计算中…' : '无法统计');
                return Text(label,
                    textAlign: TextAlign.end,
                    style:
                        TextStyle(fontSize: 12, color: palette.textSecondary));
              },
            ),
          ),
          const SizedBox(width: AppControlLayout.inlineGap),
          AppActionButton(
            variant: AppButtonVariant.text,
            style: const ButtonStyle(
              minimumSize: WidgetStatePropertyAll(Size(80, 38)),
              padding: WidgetStatePropertyAll(
                  EdgeInsets.symmetric(horizontal: 16, vertical: 6)),
            ),
            onPressed: _clearing ? null : _clear,
            loading: _clearing,
            loadingLabel: tr('清理中'),
            child: Text(tr('清理')),
          ),
        ],
      ),
    );
  }
}
