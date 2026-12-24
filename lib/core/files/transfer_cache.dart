import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../services/app_platform.dart';
import 'cache_guard.dart';

abstract final class TransferCache {
  static final guard = CacheGuard();

  static Future<T?> pick<T>(Future<FilePickerResult?> Function() select,
          Future<T> Function(PlatformFile) read) =>
      guard.use(() async {
        final result = await select();
        if (result == null || result.files.isEmpty) return null;
        final file = result.files.single;
        try {
          return await read(file);
        } finally {
          // iOS imports have no dedicated subdirectory. Only release the exact
          // sandbox copy returned by this picker, never sweep the tmp root.
          final path = file.path;
          if (Platform.isIOS && path != null) {
            try {
              final copy = File(path);
              if (await FileSystemEntity.type(path, followLinks: false) ==
                      FileSystemEntityType.file &&
                  await copy.parent.resolveSymbolicLinks() ==
                      await Directory.systemTemp.resolveSymbolicLinks()) {
                await copy.delete();
              }
            } on FileSystemException {
              // The picker or OS may have already reclaimed it.
            }
          }
        }
      });

  static Future<void> clear() => guard.clear(() async {
        await _scan(remove: true);
      });

  static Future<int> scan() => _scan(remove: false);

  static Future<int> _scan({required bool remove}) async {
    if (guard.busy || !AppPlatform.isMobile) return 0;
    final android = AppPlatform.isAndroid;
    if (!android && !Platform.isIOS) return 0;
    final base = (android
        ? Directory('${(await getTemporaryDirectory()).path}/file_picker')
        : Directory.systemTemp);
    if (await FileSystemEntity.type(base.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      return 0;
    }
    final pattern = android
        ? RegExp(r'^\d{13}$')
        : RegExp(
            r'^proxly-export-[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$');
    var bytes = 0;
    var failed = false;
    await for (final folder in base.list(followLinks: false)) {
      if (folder is! Directory ||
          !pattern.hasMatch(
              folder.uri.pathSegments.lastWhere((s) => s.isNotEmpty))) {
        continue;
      }
      try {
        final entries = await folder.list(followLinks: false).take(2).toList();
        if (entries case [final File copy]) {
          if (remove) {
            await copy.delete();
          } else {
            bytes += await copy.length();
          }
        } else if (entries.isNotEmpty) {
          continue;
        }
        if (remove) await folder.delete();
      } on FileSystemException {
        failed = true;
      }
    }
    if (failed) throw StateError('Some transfer files are unavailable');
    return bytes;
  }
}
