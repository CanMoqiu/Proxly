import 'app_buttons.dart';
import '../services/zashboard_settings_import_service.dart';
import 'package:flutter/material.dart';
import '../l10n/app_locale.dart';
import 'app_popup.dart';

enum ZashboardImportSource { core, file }

class ZashboardImportSheet extends StatelessWidget {
  const ZashboardImportSheet({super.key});

  static Future<bool> confirmIcons(
      BuildContext context, List<String> groups) async {
    if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) {
      return false;
    }
    return await AppPopup.dialog<bool>(
            context: context,
            builder: (ctx) => AppDialog(
                  title: Text(tr('替换同名组图标？')),
                  content: Text([
                    tr('其他代理组的图标会保留。'),
                    ...groups
                        .take(6)
                        .map((name) => name.characters.take(48).toString()),
                    if (groups.length > 6) '…'
                  ].join('\n')),
                  actions: [
                    AppActionButton(
                        variant: AppButtonVariant.text,
                        onPressed: () => AppPopup.close(ctx, false),
                        child: Text(tr('保留原图标'))),
                    AppActionButton(
                        onPressed: () => AppPopup.close(ctx, true),
                        child: Text(tr('替换'))),
                  ],
                )) ??
        false;
  }

  static String summary(ZashboardSettingsImportResult result) {
    final settings = result.acceptedCount - (result.mergedIcons > 0 ? 1 : 0);
    return [
      tr('已导入 {count} 项设置').replaceAll('{count}', '$settings'),
      if (result.mergedIcons > 0)
        tr('已合并 {count} 个图标').replaceAll('{count}', '${result.mergedIcons}'),
      if (result.skippedCount > 0)
        tr('已跳过 {count} 项设置').replaceAll('{count}', '${result.skippedCount}'),
      if (result.skippedIcons > 0)
        tr('保留或跳过 {count} 个图标').replaceAll('{count}', '${result.skippedIcons}'),
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) => AppOptionsSheet<ZashboardImportSource>(
        title: tr('导入配置'),
        options: [
          AppSheetOption(
              value: ZashboardImportSource.core,
              label: tr('从内核导入'),
              icon: Icons.router_outlined),
          AppSheetOption(
              value: ZashboardImportSource.file,
              label: tr('从本地导入 JS 文件'),
              icon: Icons.upload_file_outlined,
              subtitle: tr('支持 Zashboard 导出的 JSON 配置（.json / .js）')),
        ],
      );
}
