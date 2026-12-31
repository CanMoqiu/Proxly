import 'dart:io';

import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/files/transfer_cache.dart';
import '../../services/app_platform.dart';
import '../../services/update_service.dart';
import '../../services/web_panel_service.dart';
import '../demo/demo_loader.dart';
import '../web_panel/geoip_cache.dart';

abstract final class CacheUsage {
  static Future<int?> read() async {
    final sources = [
      WebPanelService.temporaryFilesSize,
      DemoLoader.partialBytes,
      GeoIpCache.instance.size,
      TransferCache.scan,
      webCacheBytes,
      if (AppPlatform.isAndroid) UpdateService.instance.cachedApkBytes,
      if (AppPlatform.isIOS) UpdateService.instance.abandonedIpaBytes,
    ];
    final sizes = await Future.wait(sources.map((source) async {
      try {
        return await source();
      } catch (_) {
        return null;
      }
    }));
    final bytes = sizes.whereType<int>().fold(0, (a, b) => a + b);
    return bytes == 0 && sizes.contains(null) ? null : bytes;
  }

  // Read only known HTTP cache subtrees. The WebView API owns their removal.
  static Future<int> webCacheBytes() async {
    final root = await getTemporaryDirectory();
    final paths = AppPlatform.isAndroid
        ? [
            'WebView/Default/HTTP Cache',
            'WebView/Default/Cache/Cache_Data',
          ]
        : [
            '${(await PackageInfo.fromPlatform()).packageName}/WebKit/NetworkCache',
            'WebKit/NetworkCache',
          ];
    var bytes = 0;
    for (final path in paths) {
      var directory = root;
      var found = true;
      for (final part in path.split('/')) {
        directory = Directory('${directory.path}/$part');
        if (await FileSystemEntity.type(directory.path, followLinks: false) !=
            FileSystemEntityType.directory) {
          found = false;
          break;
        }
      }
      if (!found) continue;
      await for (final entry
          in directory.list(recursive: true, followLinks: false)) {
        if (entry is File) {
          try {
            bytes += await entry.length();
          } on PathNotFoundException {
            // WebView can evict an entry during measurement.
          }
        }
      }
    }
    return bytes;
  }
}
