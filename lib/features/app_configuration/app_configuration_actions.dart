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
import 'app_configuration.dart';

class AppConfigurationActions extends StatefulWidget {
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
    } on FormatException {
      if (mounted) {
        AppFeedback.showSnackBar(
          context,
          tr('无法读取此 Proxly 配置文件'),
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

  Future<void> _export() => _run(_ConfigurationAction.save, () async {
        final bytes = await AppConfiguration.export();
        if (!mounted) return;
        final saved = await AppFileExport.save(
          dialogTitle: tr('导出应用配置'),
          fileName: 'Proxly-Configuration.json',
          extensions: const ['json'],
          bytes: bytes,
        );
        if (!mounted || !saved) return;
        AppFeedback.showSnackBar(context, tr('应用配置已导出'),
            tone: AppFeedbackTone.success);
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
        final configuration = AppConfiguration.decode(bytes);
        final confirmed = await AppPopup.dialog<bool>(
          context: context,
          builder: (context) => AppDialog(
            title: Text(tr('导入应用配置？')),
            content: Text(tr(widget.forSetup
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
        await widget.onImport(configuration);
        if (!mounted) return;
        AppFeedback.showSnackBar(
          context,
          tr(widget.forSetup ? '配置已载入，完成设置后保存' : '应用配置已导入'),
          tone: AppFeedbackTone.success,
        );
      }, '导入应用配置失败');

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
    final palette = AppPalette.of(context);
    return Column(
      children: [
        AppSheetOptionTile(
          label: tr('导入应用配置'),
          leading: const Icon(Icons.file_open_outlined),
          minHeight: AppControlLayout.actionRowHeight,
          trailing: const SizedBox.square(dimension: AppControlLayout.icon),
          loading: _activeAction == _ConfigurationAction.load,
          onTap: _activeAction == null ? _import : null,
        ),
        if (!widget.forSetup) ...[
          Divider(height: 0, color: palette.border),
          AppSheetOptionTile(
            label: tr('导出应用配置'),
            leading: const Icon(Icons.outbox_rounded),
            minHeight: AppControlLayout.actionRowHeight,
            trailing: const SizedBox.square(dimension: AppControlLayout.icon),
            loading: _activeAction == _ConfigurationAction.save,
            onTap: _activeAction == null ? _export : null,
          ),
        ],
      ],
    );
  }
}

enum _ConfigurationAction { load, save }
