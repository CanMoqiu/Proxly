import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart' show MethodChannel;

import '../../services/app_platform.dart';
import 'transfer_cache.dart';

abstract final class AppFileExport {
  static const _iosChannel = MethodChannel('proxly/file_export');

  static Future<bool> save({
    required String dialogTitle,
    required String fileName,
    required List<String> extensions,
    required Uint8List bytes,
  }) =>
      TransferCache.guard.use(() async {
        if (AppPlatform.isIOS) {
          return await _iosChannel.invokeMethod<bool>('saveFile', {
                'name': fileName,
                'bytes': bytes,
              }) ??
              false;
        }
        return await FilePicker.platform.saveFile(
              dialogTitle: dialogTitle,
              fileName: fileName,
              type: FileType.custom,
              allowedExtensions: extensions,
              bytes: bytes,
            ) !=
            null;
      });
}
