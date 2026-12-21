import '../../services/update_service.dart';
import '../../services/web_panel_service.dart';

abstract final class CacheUsage {
  // WebView has no portable size API. Count only identifiable staging files.
  static Future<int?> read() async {
    try {
      final panel = await WebPanelService.temporaryFilesSize();
      if (panel == null) return null;
      return panel + await UpdateService.instance.abandonedIpaBytes();
    } catch (_) {
      return null;
    }
  }
}
