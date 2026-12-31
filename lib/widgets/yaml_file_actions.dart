import 'package:proxly/core/files/transfer_cache.dart';
import 'app_buttons.dart';
import 'app_popup.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/files/app_file_export.dart';
import '../l10n/app_locale.dart';
import '../services/clash_config_file_service.dart';
import '../services/connection_settings_store.dart';
import 'yaml_file_dialogs.dart';

class YamlFileActions {
  final Future<void> Function(String) _deleteFile;

  YamlFileActions({Future<void> Function(String)? deleteFile})
      : _deleteFile = deleteFile ?? ClashConfigFileService.deleteFile;

  Future<bool> delete(BuildContext context, ClashConfigFile file,
      {bool hasUnsavedChanges = false}) async {
    final confirmed = await AppPopup.dialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: Text(tr('删除配置文件？')),
        content: Text([
          file.name,
          file.displayPath,
          tr('此操作无法撤销。'),
          if (hasUnsavedChanges) tr('未保存的修改也会丢弃。'),
        ].join('\n\n')),
        actions: [
          AppActionButton(
              variant: AppButtonVariant.text,
              onPressed: () => AppPopup.close(context, false),
              child: Text(tr('取消'))),
          AppActionButton(
              variant: AppButtonVariant.danger,
              onPressed: () => AppPopup.close(context, true),
              child: Text(tr('删除'))),
        ],
      ),
    );
    if (!context.mounted || confirmed != true) return false;
    await _deleteFile(file.path);
    return true;
  }

  Future<ClashConfigFile?> upload(BuildContext context) async {
    final result = await TransferCache.pick(
        () => FilePicker.platform.pickFiles(
            // Android providers can advertise YAML as plain text or binary.
            type: Platform.isAndroid ? FileType.any : FileType.custom,
            allowedExtensions: Platform.isAndroid ? null : const ['yaml'],
            withData: false,
            withReadStream: true,
            dialogTitle: tr('选择 YAML 配置文件')), (picked) async {
      if (!ClashConfigFileService.isImportName(picked.name)) {
        throw const FormatException('请选择 .yaml 文件');
      }
      return (picked.name, await readPickedFileBytes(picked));
    });
    if (!context.mounted || result == null) return null;
    final (originalName, bytes) = result;
    final name = await AppPopup.dialog<String>(
        context: context,
        builder: (_) => YamlUploadFileNameDialog(initialValue: originalName));
    if (!context.mounted || name == null) return null;
    final path = ClashConfigFileService.uploadPathForFileName(name,
        tool: await ConnectionSettingsStore.instance.loadRouterTool());
    final files = await ClashConfigFileService.listFiles();
    if (!context.mounted) return null;
    if (files.any((file) => file.path == path)) {
      final overwrite = await AppPopup.dialog<bool>(
          context: context,
          builder: (context) => AppDialog(
                  title: Text(tr('覆盖已有配置？')),
                  content: Text(name),
                  actions: [
                    AppActionButton(
                        variant: AppButtonVariant.text,
                        onPressed: () => AppPopup.close(context, false),
                        child: Text(tr('取消'))),
                    AppActionButton(
                        variant: AppButtonVariant.primary,
                        onPressed: () => AppPopup.close(context, true),
                        child: Text(tr('覆盖'))),
                  ]));
      if (!context.mounted || overwrite != true) return null;
    }
    await ClashConfigFileService.writeFileBytes(path, bytes);
    return ClashConfigFile(path: path);
  }

  static Future<Uint8List> readPickedFileBytes(PlatformFile picked) async {
    const limit = ClashConfigFileService.maxConfigBytes;
    if (picked.size > limit) throw const FormatException('文件超过 5 MB 限制');
    final bytes = picked.bytes;
    if (bytes != null) {
      if (bytes.length > limit) throw const FormatException('文件超过 5 MB 限制');
      return bytes;
    }
    final stream = picked.readStream;
    if (stream != null) {
      final builder = BytesBuilder(copy: false);
      await for (final chunk in stream) {
        if (builder.length + chunk.length > limit) {
          throw const FormatException('文件超过 5 MB 限制');
        }
        builder.add(chunk);
      }
      return builder.takeBytes();
    }
    final path = picked.path;
    if (path == null) throw const FormatException('读取本地文件失败');
    // Stream fallback paths too: a file can grow after the picker reports its size.
    return readPickedFileBytes(PlatformFile(
        name: picked.name,
        size: picked.size,
        readStream: File(path).openRead()));
  }

  Future<ClashConfigFile?> rename(
      BuildContext context, ClashConfigFile file) async {
    final name = await AppPopup.dialog<String>(
        context: context,
        builder: (_) => YamlFileNameDialog(
            title: '重命名',
            confirmText: '重命名',
            description: '所在目录：${file.directory}',
            initialValue: file.name,
            fieldKey: const ValueKey('yaml_rename_file_name'),
            showFieldTitle: false));
    if (!context.mounted || name == null || name == file.name) return null;
    return ClashConfigFileService.renameFile(file.path, name);
  }

  Future<bool> export(
      BuildContext context, ClashConfigFile file, String content) async {
    final bytes = Uint8List.fromList(utf8.encode(content));
    if (bytes.length > ClashConfigFileService.maxConfigBytes) {
      throw const FormatException('文件超过 5 MB 限制');
    }
    return AppFileExport.save(
        dialogTitle: tr('导出配置'),
        fileName: file.name,
        extensions: const ['yaml', 'yml'],
        bytes: bytes);
  }
}
