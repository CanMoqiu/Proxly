import 'package:proxly/core/files/transfer_cache.dart';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../core/files/app_file_export.dart';
import '../../widgets/app_buttons.dart';
import '../../l10n/app_locale.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_feedback.dart';
import '../../widgets/app_popup.dart';
import '../../services/connection_settings_store.dart';
import 'router_backup.dart';
import 'app_configuration.dart';

class AppConfigurationActions extends StatefulWidget {
  static Future<AppConfiguration?> resolveIcons(
      BuildContext context, AppConfiguration configuration,
      {int? generation, String? firstId}) async {
    if (await configuration.hasIconConflicts(firstId: firstId)) {
      if (!context.mounted) return null;
      final replace = await AppPopup.dialog<bool>(
          context: context,
          builder: (ctx) => AppDialog(
                  title: Text(tr('替换同名组图标？')),
                  content: Text(tr('备份包含 {count} 个图标，其他代理组会保留。').replaceAll(
                      '{count}', configuration.iconCount.toString())),
                  actions: [
                    AppActionButton(
                        variant: AppButtonVariant.text,
                        onPressed: () => AppPopup.close(ctx, false),
                        child: Text(tr('保留原图标'))),
                    AppActionButton(
                        onPressed: () => AppPopup.close(ctx, true),
                        child: Text(tr('替换'))),
                  ]));
      if (!context.mounted || replace == null) return null;
      if (generation != null) {
        ConnectionSettingsStore.instance.requireDeviceGeneration(generation);
      }
      if (!replace) configuration = configuration.keepingExistingIcons();
    }
    return configuration;
  }

  static String importSummary(AppConfiguration config) => [
        tr('应用配置已导入'),
        if (config.mergedIconCount > 0)
          tr('已合并 {count} 个图标')
              .replaceAll('{count}', config.mergedIconCount.toString()),
        if (config.skippedIconCount > 0)
          tr('已跳过 {count} 个无效图标。')
              .replaceAll('{count}', config.skippedIconCount.toString()),
      ].join(' · ');

  const AppConfigurationActions({super.key, required this.onImport})
      : forSetup = false,
        onBusyChanged = null;

  const AppConfigurationActions.forSetup({
    super.key,
    required this.onImport,
    required this.onBusyChanged,
  }) : forSetup = true;

  final Future<void> Function(AppConfiguration) onImport;
  final ValueChanged<bool>? onBusyChanged;
  final bool forSetup;

  @override
  State<AppConfigurationActions> createState() =>
      _AppConfigurationActionsState();
}

class _AppConfigurationActionsState extends State<AppConfigurationActions> {
  _ConfigurationAction? _activeAction;

  Future<void> _run(_ConfigurationAction kind, Future<void> Function() action,
      String error) async {
    if (_activeAction != null) return;
    setState(() => _activeAction = kind);
    widget.onBusyChanged?.call(true);
    try {
      await action();
    } on MissingRouterBackup {
      if (mounted) {
        AppFeedback.showSnackBar(context, tr('当前软路由上没有 Proxly 备份'),
            tone: AppFeedbackTone.warning);
      }
    } on MissingRouterPassword {
      if (mounted) {
        AppFeedback.showSnackBar(context, tr('请先在控制器设置中填写 SSH 密码'),
            tone: AppFeedbackTone.warning);
      }
    } on FormatException catch (error) {
      if (mounted) {
        AppFeedback.showSnackBar(
          context,
          tr(error.message.contains('超过')
              ? '配置超过容量限制，未应用更改'
              : '无法读取此 Proxly 配置文件'),
          tone: AppFeedbackTone.error,
        );
      }
    } catch (_) {
      if (mounted) {
        AppFeedback.showSnackBar(context, tr(error),
            tone: AppFeedbackTone.error);
      }
    } finally {
      if (mounted) {
        setState(() => _activeAction = null);
        widget.onBusyChanged?.call(false);
      }
    }
  }

  String _summary(String message, int skipped) => [
        tr(message),
        if (skipped > 0)
          tr('已跳过 {count} 个无效图标。').replaceAll('{count}', '$skipped')
      ].join(' · ');

  Future<void> _upload() => _run(_ConfigurationAction.upload, () async {
        final store = ConnectionSettingsStore.instance;
        final generation = store.deviceGeneration;
        final device = store.activeDevice!;
        final confirmed = await AppPopup.dialog<bool>(
          context: context,
          builder: (context) => AppDialog(
            title: Text(tr('上传到软路由')),
            content: Text(
                '${device.name} · ${device.host}\n${RouterBackup.path}\n\n${tr("将覆盖该路由上的 Proxly 备份。包含应用偏好、代理组图标和所有真实设备的基本信息，不含密钥和密码。")}'),
            actions: [
              AppActionButton(
                  variant: AppButtonVariant.text,
                  onPressed: () => AppPopup.close(context, false),
                  child: Text(tr('取消'))),
              AppActionButton(
                  onPressed: () => AppPopup.close(context, true),
                  child: Text(tr('备份'))),
            ],
          ),
        );
        if (!mounted || confirmed != true) return;
        store.requireDeviceGeneration(generation);
        var skipped = 0;
        final bytes =
            await AppConfiguration.export(onSkippedIcons: (n) => skipped += n);
        if (!mounted) return;
        await RouterBackup.upload(generation, bytes);
        if (mounted) {
          AppFeedback.showSnackBar(context, _summary('已备份到软路由', skipped),
              tone: skipped > 0
                  ? AppFeedbackTone.warning
                  : AppFeedbackTone.success);
        }
      }, '上传到软路由失败');

  Future<void> _export() => _run(_ConfigurationAction.save, () async {
        var skipped = 0;
        final bytes =
            await AppConfiguration.export(onSkippedIcons: (n) => skipped += n);
        if (!mounted) return;
        final saved = await AppFileExport.save(
          dialogTitle: tr('导出应用配置'),
          fileName: 'Proxly-Configuration.json',
          extensions: const ['json'],
          bytes: bytes,
        );
        if (!mounted || !saved) return;
        AppFeedback.showSnackBar(context, _summary('应用配置已导出', skipped),
            tone: skipped > 0
                ? AppFeedbackTone.warning
                : AppFeedbackTone.success);
      }, '导出应用配置失败');

  Future<void> _import() => _run(_ConfigurationAction.load, () async {
        final bytes = await TransferCache.pick(
            () => FilePicker.platform.pickFiles(
                  dialogTitle: tr('导入应用配置'),
                  type: FileType.custom,
                  allowedExtensions: const ['json'],
                  withData: false,
                  withReadStream: true,
                ),
            _readFile);
        if (!mounted || bytes == null) return;
        await _confirmImport(AppConfiguration.decode(bytes));
      }, '导入应用配置失败');

  Future<void> _download() => _run(_ConfigurationAction.download, () async {
        final store = ConnectionSettingsStore.instance;
        final generation = store.deviceGeneration;
        final device = store.activeDevice!;
        final configuration = await RouterBackup.download(generation);
        if (!mounted) return;
        await _confirmImport(configuration,
            generation: generation,
            source:
                '${device.name} · ${device.host}\n${RouterBackup.path}\n\n');
      }, '从软路由导入失败');

  Future<void> _confirmImport(AppConfiguration configuration,
      {int? generation, String source = ''}) async {
    final confirmed = await AppPopup.dialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: Text(tr(generation == null ? '导入应用配置？' : '从软路由导入')),
        content: Text(source +
            tr(widget.forSetup
                ? '将载入应用偏好和设备信息。下一步可填写设备凭据。'
                : '将应用文件中的偏好设置，并添加缺少的设备。新设备需要重新填写凭据。')),
        actions: [
          AppActionButton(
            variant: AppButtonVariant.text,
            onPressed: () => AppPopup.close(context, false),
            child: Text(tr('取消')),
          ),
          AppActionButton(
            onPressed: () => AppPopup.close(context, true),
            child: Text(tr('导入应用配置')),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    if (generation != null) {
      ConnectionSettingsStore.instance.requireDeviceGeneration(generation);
    }
    final chosen = await AppConfigurationActions.resolveIcons(
        context, configuration,
        generation: generation);
    if (!mounted || chosen == null) return;
    configuration = chosen;
    await widget.onImport(configuration);
    if (!mounted) return;
    AppFeedback.showSnackBar(
      context,
      widget.forSetup
          ? tr('配置已载入，完成设置后保存')
          : AppConfigurationActions.importSummary(configuration),
      tone: configuration.skippedIconCount > 0
          ? AppFeedbackTone.warning
          : AppFeedbackTone.success,
    );
  }

  static Future<Uint8List> _readFile(PlatformFile file) async {
    if (file.size > AppConfiguration.maxBytes) {
      throw const FormatException('File too large');
    }
    final bytes = file.bytes;
    if (bytes != null) return bytes;
    final path = file.path;
    final stream =
        file.readStream ?? (path == null ? null : File(path).openRead());
    if (stream == null) throw const FormatException('File unavailable');
    final builder = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      if (builder.length + chunk.length > AppConfiguration.maxBytes) {
        throw const FormatException('File too large');
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  @override
  Widget build(BuildContext context) {
    final store = ConnectionSettingsStore.instance;
    final remote =
        !widget.forSetup && store.activeDevice != null && !store.isDemo;
    Widget row(_ConfigurationAction kind, String label, Widget icon,
            VoidCallback action) =>
        AppSheetOptionTile(
          label: tr(label),
          leading: icon,
          minHeight: AppControlLayout.actionRowHeight,
          trailing: const SizedBox.square(dimension: AppControlLayout.icon),
          loading: _activeAction == kind,
          onTap: _activeAction == null ? action : null,
        );
    final rows = [
      row(_ConfigurationAction.load, '导入应用配置',
          const _LocalTransferIcon(importing: true), _import),
      if (!widget.forSetup)
        row(_ConfigurationAction.save, '导出应用配置',
            const _LocalTransferIcon(importing: false), _export),
      if (remote) ...[
        row(_ConfigurationAction.upload, '上传到软路由',
            const Icon(Icons.cloud_upload_outlined), _upload),
        row(_ConfigurationAction.download, '从软路由导入',
            const Icon(Icons.cloud_download_outlined), _download),
      ],
    ];
    return Column(children: [
      for (final (i, child) in rows.indexed) ...[
        if (i > 0)
          Divider(
              height: 1,
              thickness: .5,
              indent: 16,
              endIndent: 16,
              color: AppPalette.of(context).border),
        child,
      ],
    ]);
  }
}

enum _ConfigurationAction { load, save, upload, download }

class _LocalTransferIcon extends StatelessWidget {
  const _LocalTransferIcon({required this.importing});

  final bool importing;

  @override
  Widget build(BuildContext context) {
    final style = IconTheme.of(context);
    final size = style.size ?? AppControlLayout.icon;
    return ExcludeSemantics(
      child: CustomPaint(
        key: ValueKey(importing
            ? 'configuration_import_icon'
            : 'configuration_export_icon'),
        size: Size.square(size),
        painter: _LocalTransferPainter(
          importing: importing,
          color: style.color ?? Theme.of(context).colorScheme.onSurface,
        ),
      ),
    );
  }
}

class _LocalTransferPainter extends CustomPainter {
  const _LocalTransferPainter({required this.importing, required this.color});

  final bool importing;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    final tray = Path()
      ..moveTo(4, 14)
      ..lineTo(4, 19)
      ..quadraticBezierTo(4, 21, 6, 21)
      ..lineTo(18, 21)
      ..quadraticBezierTo(20, 21, 20, 19)
      ..lineTo(20, 14);
    canvas.drawPath(tray, stroke);

    final tip = importing ? 15.0 : 3.0;
    final wing = importing ? 11.0 : 7.0;
    canvas.drawLine(const Offset(12, 3), const Offset(12, 15), stroke);
    canvas.drawPath(
        Path()
          ..moveTo(8, wing)
          ..lineTo(12, tip)
          ..lineTo(16, wing),
        stroke);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LocalTransferPainter oldDelegate) =>
      importing != oldDelegate.importing || color != oldDelegate.color;
}
