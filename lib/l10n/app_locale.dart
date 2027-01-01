import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../widgets/adaptive_ui.dart';
import '../widgets/app_feedback.dart';

enum AppLanguage { simplifiedChinese, english }

class AppLocaleController extends ChangeNotifier {
  AppLocaleController._();

  static final instance = AppLocaleController._();
  static const preferenceKey = 'app_language';

  AppLanguage _language = AppLanguage.english;

  AppLanguage get language => _language;

  Locale get locale => switch (_language) {
        AppLanguage.simplifiedChinese => const Locale('zh', 'CN'),
        AppLanguage.english => const Locale('en'),
      };

  Locale get effectiveLocale => locale;

  String get zashboardLanguage =>
      _language == AppLanguage.simplifiedChinese ? 'zh-CN' : 'en-US';

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(preferenceKey);
    final previous = _language;
    _language = switch (saved) {
      'zh_CN' || 'zh_HK' || 'zh_TW' => AppLanguage.simplifiedChinese,
      'en' => AppLanguage.english,
      _ => resolveSystemLanguage(
          WidgetsBinding.instance.platformDispatcher.locales),
    };
    if (saved != _storageValue(_language)) {
      await prefs.setString(preferenceKey, _storageValue(_language));
    }
    if (previous != _language) notifyListeners();
  }

  Future<void> setLanguage(AppLanguage language) async {
    if (_language == language) return;
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(preferenceKey, _storageValue(language))) {
      throw StateError('Language preference was not saved');
    }
    _language = language;
    notifyListeners();
  }

  static AppLanguage resolveSystemLanguage(List<Locale>? locales) {
    final locale = locales?.isNotEmpty == true ? locales!.first : null;
    return locale?.languageCode == 'zh'
        ? AppLanguage.simplifiedChinese
        : AppLanguage.english;
  }

  static String _storageValue(AppLanguage language) => switch (language) {
        AppLanguage.simplifiedChinese => 'zh_CN',
        AppLanguage.english => 'en',
      };
}

class AppLocaleScope extends InheritedNotifier<AppLocaleController> {
  const AppLocaleScope({
    super.key,
    required AppLocaleController controller,
    required super.child,
  }) : super(notifier: controller);

  static AppLocaleController watch(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<AppLocaleScope>()!
        .notifier!;
  }
}

String tr(String source) {
  final locale = AppLocaleController.instance.effectiveLocale;
  if (locale.languageCode == 'zh') return source;
  return _english[source] ?? _dynamicEnglish(source) ?? source;
}

class AppLanguagePicker extends StatelessWidget {
  final bool compact;

  const AppLanguagePicker({super.key, this.compact = false});

  @override
  Widget build(BuildContext context) {
    AppLocaleScope.watch(context);
    final appLocale = AppLocaleController.instance;
    final current = appLocale.language;

    return AppSelect<AppLanguage>(
      value: current,
      options: {
        for (final value in [
          AppLanguage.english,
          AppLanguage.simplifiedChinese
        ])
          value: _languageLabel(value)
      },
      icon: Icons.language_rounded,
      tooltip: tr('切换语言'),
      compact: compact,
      fitLongestOption: true,
      onChanged: (language) async {
        try {
          await appLocale.setLanguage(language);
        } catch (_) {
          if (context.mounted) {
            AppFeedback.showSnackBar(context, tr('保存语言失败，请重试'),
                tone: AppFeedbackTone.error);
          }
        }
      },
    );
  }
}

String _languageLabel(AppLanguage language) => switch (language) {
      AppLanguage.simplifiedChinese => '简体中文',
      AppLanguage.english => 'English',
    };

const _english = <String, String>{
  '代理与连接面板': 'Proxy and connection panels',
  '原生': 'Native',
  '定位当前节点': 'Locate selected proxy',
  '代理组图标': 'Proxy group icons',
  '导入 Zashboard 配置': 'Import Zashboard settings',
  '替换': 'Replace',
  '替换同名组图标？': 'Replace matching group icons?',
  '其他代理组的图标会保留。': 'Icons for other groups will be kept.',
  '保留原图标': 'Keep existing icons',
  '已导入 {count} 项设置': 'Imported {count} settings',
  '已合并 {count} 个图标': 'Merged {count} icons',
  '已跳过 {count} 项设置': 'Skipped {count} settings',
  '保留或跳过 {count} 个图标': 'Kept or skipped {count} icons',
  '导入组图标': 'Import group icons',
  '配置中没有可导入的组图标。': 'The settings contain no supported group icons.',
  '可导入 {count} 个组图标。同名组的图标会被替换，其他设置保持不变。':
      'Import {count} group icons? Icons for groups with the same name will be replaced. Other settings stay as they are.',
  '已跳过 {count} 个无效图标。': 'Skipped {count} invalid icons.',
  '已导入 {count} 个组图标。': 'Imported {count} group icons.',
  '无法导入组图标，请检查 Zashboard 配置文件。':
      'Could not import group icons. Check the Zashboard settings file.',
  '代理组': 'Proxy group',
  '选择代理组': 'Choose a proxy group',
  '选择图片': 'Choose image',
  '图标地址': 'Icon URL',
  '本地图标': 'Local icon',
  '添加组图标': 'Add group icon',
  '移除组图标？': 'Remove group icon?',
  '移除图标': 'Remove icon',
  '无法读取图标，请选择不超过 512 KB 的图片。':
      'Could not read the icon. Choose an image up to 512 KB.',
  '请输入有效的 HTTPS 图片地址。': 'Enter a valid HTTPS image URL.',
  '组图标保存失败，请重试。': 'Could not save the group icon. Try again.',
  '搜索连接': 'Search connections',
  '清空': 'Clear',
  '节点': 'Nodes',
  '订阅': 'Subscriptions',
  '跳过': 'Skip',
  '恢复': 'Restore',
  '保存到本机': 'Save on this device',
  '上传到软路由': 'Upload to router',
  '从软路由导入': 'Import from router',
  '当前软路由上没有 Proxly 备份': 'No Proxly backup found on this router',
  '上传到软路由失败': 'Could not upload the router backup',
  '从软路由导入失败': 'Could not import the router backup',
  '从软路由恢复': 'Restore from router',
  '备份': 'Back up',
  '发现 Proxly 备份。恢复应用偏好、代理组图标和其他设备？本次填写的连接信息会保留。':
      'Proxly backup found. Restore preferences, proxy group icons and other devices? Your current connection details will be kept.',
  '请先在控制器设置中填写 SSH 密码': 'Enter the SSH password in Controller settings first',
  '已备份到软路由': 'Backed up to router',
  '将覆盖该路由上的 Proxly 备份。包含应用偏好、代理组图标和所有真实设备的基本信息，不含密钥和密码。':
      'This replaces the Proxly backup on this router. It includes app preferences, proxy group icons and basic details for all non-demo devices. Keys and passwords are excluded.',
  '搜索节点组': 'Search node groups',
  '搜索订阅组': 'Search subscription groups',
  '暂无订阅': 'No subscriptions',
  '测速进度 {done}/{total}': 'Latency tests {done}/{total}',
  '测速完成，{success} 个成功，{failure} 个超时':
      'Tests complete. {success} succeeded, {failure} timed out',
  '测速超时': 'Latency test timed out',
  '{count} 个节点': '{count} nodes',
  '更新订阅': 'Update subscription',
  '{available}/{total} 个节点可用': '{available}/{total} nodes available',
  '无更新时间': 'No update recorded',
  '更新于 {time}': 'Updated {time}',
  '搜索节点': 'Search proxies',
  '暂无代理组': 'No proxy groups',
  '暂无节点': 'No proxies',
  '整组测速': 'Test group latency',
  '测速': 'Test',
  '超时': 'Timeout',
  '断开连接': 'Disconnect',
  '确定断开所有活动连接？': 'Close all active connections?',
  '全部协议': 'All protocols',
  '最新连接': 'Newest first',
  '来源 IP': 'Source IP',
  '嗅探域名': 'Sniffed host',
  '入站名称': 'Inbound name',
  '连接时间': 'Connection start',
  '控制器日志': 'Controller logs',
  '搜索日志': 'Search logs',
  '调试': 'Debug',
  '信息': 'Info',
  '警告': 'Warning',
  '错误': 'Error',
  '未知级别': 'Unknown level',
  '继续接收日志': 'Resume logs',
  '暂停接收日志': 'Pause logs',
  '清空当前日志': 'Clear current logs',
  '已暂停接收日志': 'Logs paused',
  '日志级别': 'Log level',
  '全部级别': 'All levels',
  '日志连接已断开': 'Log stream disconnected',
  '暂无日志': 'No logs yet',
  '没有匹配的日志': 'No matching logs',
  '展开控制器设置': 'Expand controller settings',
  '折叠控制器设置': 'Collapse controller settings',
  '累计流量': 'Total traffic',
  '选择控制器': 'Select controller',
  '控制器设置': 'Controller settings',
  '名称': 'Name',
  '代理后端': 'Proxy backend',
  'API 地址': 'API address',
  'API 端口': 'API port',
  'API 密钥': 'API secret',
  '路由器地址': 'Router address',
  '设备设置': 'Device settings',
  '连接时需要': 'Required to connect',
  '请输入 SSH 密钥': 'Enter the SSH password',
  '无法确认运行状态，请在 LuCI 中查看': 'Status unknown. Check LuCI.',
  '无法读取 PassWall，请检查 SSH 和 OpenWrt 上的 PassWall。':
      'Could not read PassWall. Check SSH and PassWall on OpenWrt.',
  '启动': 'Start',
  '停止': 'Stop',
  '未能确认 PassWall 操作结果，请刷新状态。':
      'Could not confirm the PassWall operation. Refresh its status.',
  '等待代理服务上线...': 'Waiting for the proxy service...',
  '启动 PassWall？': 'Start PassWall?',
  '停止 PassWall？': 'Stop PassWall?',
  '启动 PassWall': 'Start PassWall',
  '停止 PassWall': 'Stop PassWall',
  'PassWall 已启动': 'PassWall started',
  'PassWall 已停止': 'PassWall stopped',
  '停止后，使用该代理的设备可能无法联网。': 'Devices using this proxy may lose network access.',
  '将按路由器上的当前配置启动代理。': 'Start the proxy using the current router configuration.',
  '重启 PassWall？': 'Restart PassWall?',
  '重启 PassWall': 'Restart PassWall',
  '重启期间，代理连接可能会暂时中断。': 'Proxy connections may briefly drop during the restart.',
  'PassWall 已重启': 'PassWall restarted',
  '默认代理运行中': 'Default proxy is running',
  '未检测到默认代理进程': 'Default proxy process not detected',
  'PassWall 已关闭': 'PassWall is disabled',
  '默认节点': 'Default node',
  '自动识别': 'Detect automatically',
  '控制器端口': 'Controller port',
  '控制器端口必须为 1–65535 之间的整数':
      'Controller port must be an integer between 1 and 65535',
  'SSH 密钥': 'SSH secret',
  '可选': 'Optional',
  '切换': 'Switch',
  '编辑': 'Edit',
  '显示': 'Show',
  '隐藏': 'Hide',
  '已连接': 'Connected',
  '设备离线': 'Device offline',
  '请检查控制器密钥。': 'Check the controller secret.',
  '远端操作完成后可切换设备。': 'You can switch devices when the remote operation finishes.',
  '控制器响应无效，请检查端口。': 'Invalid controller response. Check the port.',
  '新增设备': 'Add device',
  '编辑设备': 'Edit device',
  '删除设备': 'Delete device',
  '删除演示数据？': 'Delete demo data?',
  '这是唯一的设备。删除后将返回引导页，保留应用偏好。也可以取消，先新增设备。':
      'This is your only device. Deleting it returns you to setup and keeps your preferences. You can also cancel and add a device first.',
  '将移除本机的演示包，其他设备不受影响。':
      'This removes the demo package from this device. Other devices are unaffected.',
  '删除并返回引导页': 'Delete and return to setup',
  '设备名称': 'Device name',
  '设备名称（可选）': 'Device name (optional)',
  '留空时使用控制器地址作为名称': 'Leave blank to use the controller address',
  '请填写设备名称': 'Enter a device name',
  '设备名称已使用': 'This device name is already in use',
  '无法切换设备，请稍后重试。': 'Could not switch devices. Try again shortly.',
  '无法读取目标设备的凭据，请解锁后重试。':
      'Unlock your device to access the saved credentials and try again.',
  '无法删除设备，请重试。': 'Could not delete the device. Try again.',
  '无法保存设备，请重试。': 'Could not save the device. Try again.',
  '重新填写凭据': 'Enter replacement credentials',
  'SSH 设置': 'SSH settings',
  '选择代理软件': 'Select proxy software',
  '未能自动识别代理软件，请选择当前使用的软件。':
      'Could not identify the proxy software automatically. Select the software you use.',
  '仅使用通用控制器功能': 'Use common controller features only',
  '保存代理软件失败，请重试': 'Could not save the proxy software. Please retry',
  '选择后会写入代理服务当前配置，并在确认后重启。':
      'Select a profile to activate, then confirm the service restart.',
  "代理软件": "Proxy software",
  'Mihomo 通用配置': 'Mihomo generic configuration',
  'Mihomo / Clash通用配置': 'Mihomo / Clash generic configuration',
  '通用配置': 'Generic config',
  '已根据连接自动选择，也可手动修改':
      'Selected from your connection; you can change it manually',
  '默认自动识别，也可手动选择当前使用的软件':
      'Detect automatically by default, or select the software you use',
  '连接已改变，请重新选择代理软件':
      'The connection changed. Please select the proxy software again',
  'DNS 遵循规则': 'DNS respect rules',
  '当前 IPv4/IPv6 绕过设置不同，选择后将统一设置':
      'IPv4/IPv6 bypass settings differ. Selecting an option will set both.',
  "未识别内核": "Unidentified core",
  "正在识别...": "Detecting...",
  "识别代理软件和内核": "Identify proxy software and core",
  "填写地址后识别；未识别的软件可使用 Clash API 模式，或手动选择。":
      "Identify after entering an address. Use Clash API mode or select manually if the software is not recognized.",
  " · 检测到多个服务，请手动选择": " · Multiple services detected; select manually",
  "填写 Clash API 地址，格式为 IP:端口": "Enter the Clash API address as IP:port",
  "用于识别代理软件、管理 YAML 和重启服务，未使用 SSH 可留空":
      "Used to identify proxy software, manage YAML, and restart services. Leave blank if SSH is unused.",
  "连接正常": "Connection successful",
  "Proxly 帮你管理软路由代理工具，查看运行状态、流量、连接和 YAML 配置。":
      "Manage router proxy tools and view status, traffic, connections, and YAML configurations.",
  "读取、编辑并上传代理 YAML": "Read, edit, and upload proxy YAML files",
  "当前代理软件尚不支持此功能":
      "This feature is not available for the selected proxy software",
  "当前代理软件尚不支持 SSH 配置管理":
      "SSH configuration management is not available for this proxy software",
  "配置可能已改变，请刷新状态后重试":
      "Configuration may have changed. Refresh before retrying.",
  "重启代理服务": "Restart proxy service",
  "正在重启代理服务...": "Restarting proxy service...",
  "确认重启代理服务": "Confirm proxy service restart",
  "配置已保存，是否立即重启代理服务使修改生效？":
      "Configuration saved. Restart the proxy service now to apply it?",
  "代理服务重启成功": "Proxy service restarted successfully",
  "没有从代理服务配置中找到本地 YAML 文件":
      "No local YAML file found in the proxy service configuration",
  "读取代理服务当前使用的配置来源": "Read the active configuration source",
  "应用结果未确认，请检查代理服务状态后重试":
      "The result could not be confirmed. Check the proxy service state before retrying.",
  "代理服务重启或上线验证失败": "Proxy service restart or online verification failed",
  "Proxly 是一款用于管理软路由代理工具的监控面板，让你在手机上实时掌握代理状态、流量用量与连接详情，无需打开浏览器。":
      "Proxly manages router proxy tools and shows proxy status, traffic usage, and connection details without opening a browser.",
  "无法确认当前配置；若修改了运行配置，请稍后手动重启代理服务":
      "Could not identify the active configuration. Restart the proxy service manually if you changed it.",
  "重命名失败且无法完整回滚，请检查当前配置文件和代理服务配置引用":
      "Rename and rollback failed. Check the configuration file and active service reference.",
  "无法更新代理服务配置引用，文件名已恢复":
      "Could not update the proxy service reference. The original filename was restored.",
  '打开外部链接': 'Open external link',
  '将在浏览器中打开以下链接：': 'Open this link in your browser:',
  'SSH 设备尚未信任': 'SSH device not trusted',
  '已暂停 SSH 连接。确认设备指纹后可恢复配置与快捷操作。':
      'SSH connections are paused. Review the device fingerprint to restore configuration and quick controls.',
  '查看并确认 SSH 身份': 'Review SSH identity',
  '正在连接…': 'Connecting…',
  'SSH 连接未建立，请检查设备和凭据后重试':
      'SSH connection failed. Check the device and credentials, then retry.',
  '暂时无法连接软路由。请连接软路由所在网络，并确认 Clash 已启动。连接恢复后会自动重试。':
      'Router unavailable. Connect to its network and make sure Clash is running. Retrying automatically when the connection recovers.',
  '控制器认证失败，请在设置中检查 Token。':
      'Controller authentication failed. Check the token in Settings.',
  '控制器请求失败，请检查地址、端口及 Clash 运行状态。':
      'Controller request failed. Check the address, port and Clash status.',
  '读取控制器数据失败，请重试。': 'Unable to load controller data. Please retry.',
  '当前配置暂时无法读取，请检查软路由连接和 SSH 设置。':
      'Current configuration unavailable. Check the router connection and SSH settings.',
  '快捷设置暂时无法刷新，请检查软路由连接和 SSH 设置。':
      'Quick settings could not refresh. Check the router connection and SSH settings.',
  '已检测到 SFTP 组件，但服务不可用，请检查路由器 SSH 的 SFTP 配置。':
      'The SFTP component is installed, but unavailable. Check the router’s SSH SFTP configuration.',
  '路由器缺少 SFTP 组件，无法读写 YAML 文件。':
      'The router is missing SFTP support, which is required to read and write YAML files.',
  'SFTP 服务不可用，请在路由器上启用 SFTP。':
      'SFTP is unavailable. Enable SFTP on the router.',
  '连接设置已改变，请重新检测 SFTP 后再安装。':
      'Connection settings changed. Check SFTP again before installing.',
  'SFTP 状态已改变，请重新检测后再操作。':
      'The SFTP status changed. Check again before continuing.',
  '未能确认安装完成。请检查路由器联网、软件源和剩余空间，重新检测 SFTP 后再试。':
      'Installation could not be verified. Check the router’s internet connection, package repositories and free space, then check SFTP again.',
  '正在安装 SFTP 组件，请稍候。': 'SFTP installation is already in progress. Please wait.',
  '安装 SFTP 组件？': 'Install SFTP support?',
  '将在路由器上更新软件包索引并安装 openssh-sftp-server，需要路由器联网及可用存储空间。不执行全量升级或重启 Clash。':
      'This updates the router’s package index and installs openssh-sftp-server. Internet access and free storage are required. No full system upgrade or Clash restart will be performed.',
  '确认安装': 'Confirm installation',
  '自动安装需要 root 权限及 opkg 或 apk，请在路由器上手动安装 openssh-sftp-server。':
      'Automatic installation requires root and opkg or apk. Install openssh-sftp-server manually on the router.',
  '正在检查或安装 SFTP，请稍候…': 'Checking or installing SFTP. Please wait…',
  '安装 SFTP 组件': 'Install SFTP support',
  '重新检测': 'Check again',
  'SFTP 已可用，请重新执行刚才的文件操作。': 'SFTP is ready. Retry the previous file operation.',
  '从内核导入': 'Import from core',
  '从本地导入 JS 文件': 'Import local JS file',
  '支持 Zashboard 导出的 JSON 配置（.json / .js）':
      'Zashboard JSON settings (.json / .js)',
  '内核未保存 Zashboard 配置，或不支持从内核导入。':
      'No Zashboard settings are stored in the core, or this core does not support importing them.',
  '无法读取内核中的 Zashboard 配置，请检查连接和访问权限。':
      'Unable to read Zashboard settings from the core. Check the connection and access permissions.',
  '将合并内核中保存的 Zashboard 配置，覆盖同名面板设置。':
      'Merge Zashboard settings stored in the core, replacing matching panel preferences.',
  '导入失败，请检查连接或文件格式后重试。':
      'Import failed. Check the connection or file format and try again.',
  '只能重命名配置目录中的普通 YAML 文件':
      'Only regular YAML files in configuration directories can be renamed',
  '无法确认当前运行配置，请刷新连接后重试重命名':
      'Could not identify the active configuration. Refresh the connection before retrying the rename',
  '不能重命名当前运行的订阅配置，请先切换到其他配置':
      'Switch to another configuration before renaming the active subscription file',
  '关闭连接失败，请检查网络和 Token 后重试':
      'Could not close the connection. Check the network and token, then retry',
  '应用结果未确认，请检查 OpenClash 状态后重试':
      'The result could not be confirmed. Check the OpenClash state before retrying',
  '删除配置': 'Delete configuration',
  '删除配置文件？': 'Delete configuration file?',
  '删除': 'Delete',
  '此操作无法撤销。': 'This cannot be undone.',
  '未保存的修改也会丢弃。': 'Unsaved changes will also be discarded.',
  '只能删除配置目录中的普通 YAML 文件':
      'Only regular YAML files in configuration directories can be deleted',
  '无法确认当前运行配置，请刷新连接后重试删除':
      'Could not identify the active configuration. Refresh the connection before retrying deletion',
  '不能删除当前运行配置，请先切换到其他配置':
      'Switch to another configuration before deleting the active file',
  '运行状态': 'Runtime status',
  '当前配置': 'Current configuration',
  '正在检查当前配置...': 'Checking the active configuration...',
  '运行操作': 'Runtime actions',
  '长按卡片拖动排序': 'Touch and hold a card to reorder it',
  '可添加功能': 'Available to add',
  '添加': 'Add',
  '无法确认当前配置；若修改了运行配置，请稍后手动重启 OpenClash':
      'Could not identify the active configuration. Restart OpenClash manually if you changed it.',
  'Clash 状态': 'Clash status',
  '当前 YAML': 'Current YAML',
  'Clash 操作': 'Clash actions',
  '快捷设置': 'Quick settings',
  '自定义首页': 'Customize dashboard',
  '拖动排序': 'Drag to reorder',
  '恢复默认': 'Reset layout',
  '卡片已隐藏，点击下方自定义首页以恢复。':
      'Cards are hidden. Use Customize dashboard below to restore them.',
  '读取首页布局失败': 'Could not load the dashboard layout',
  '保存首页布局失败，请重试': 'Could not save the dashboard layout. Please try again.',
  '暂无订阅流量': 'No subscription traffic available',
  '编辑配置': 'Edit configuration',
  '文件管理': 'File actions',
  '文件操作': 'File operation',
  '完成': 'Done',
  '选择要编辑的文件，不改变当前运行配置。':
      'Choose a file to edit. The running configuration stays unchanged.',
  '导出当前内容': 'Export current content',
  '选择 YAML 或上传新配置开始编辑':
      'Choose a YAML file or upload a configuration to start editing',
  '覆盖已有配置？': 'Overwrite existing configuration?',
  '覆盖': 'Overwrite',
  '版本': 'Version',
  '已保存到「文件」中的 Proxly/Downloads。请用自签工具安装。':
      'Saved to Proxly/Downloads in Files. Use your signing tool to install it.',
  '正式版': 'Release',
  '测试版': 'Test build',
  '版本信息读取失败，重试': 'Could not load version information. Retry',
  '无法打开链接，请检查浏览器设置': 'Could not open the link. Check your browser settings',
  '使用与支持': 'Help and support',
  'iOS 安装与更新': 'iOS installation and updates',
  '问题反馈': 'Report an issue',
  '项目源码': 'Source code',
  '开源致谢': 'Open-source acknowledgements',
  '第三方许可证': 'Third-party licenses',
  "通过自签安装新版": "Install new versions with your signing tool",
  "凭据暂时不可用，请解锁设备后重试。已保存的配置未被删除。":
      "Credentials are temporarily unavailable. Unlock the device and retry. Your saved settings have been preserved.",
  "启动失败，请重试。已保存的配置未被删除。":
      "Startup failed. Retry to continue. Your saved settings have been preserved.",
  "请检查控制器地址、网络连接，以及系统设置中的 Proxly 局域网权限。":
      "Check the controller address, network connection, and Proxly local network permission in Settings.",
  "面板加载超时，请重试": "The panel took too long to load. Please retry.",
  "面板启动失败，请重试": "Could not start the panel. Please retry.",
  "面板加载失败，请重试": "Could not load the panel. Please retry.",
  "面板初始化失败，请重试": "Could not initialize the panel. Please retry.",
  "面板进程已停止，请重试": "The panel process stopped. Please retry.",
  "新面板加载失败，请重试激活": "The new panel could not be loaded. Retry activation.",
  "正在加载新面板…": "Loading the new panel…",
  "面板更新完成": "Panel update complete",
  "Zashboard 是内置 Web 控制面板。新版可能影响页面适配，更新后将重新加载面板。":
      "Zashboard is the built-in web panel. A new version may affect the layout. The panel will reload after updating.",
  "Proxly 是一款专为 OpenClash / Mihomo 设计的监控面板，让你在手机上实时掌握代理状态、流量用量与连接详情，无需打开浏览器。":
      "Proxly is a monitoring dashboard for OpenClash / Mihomo that displays proxy status, traffic usage, and connection details on your phone.",
  'Clash 地址仅支持本机、局域网或本地域名':
      'Only localhost, private network addresses, or local domains are supported',
  'Clash 控制中心': 'Clash Control Center',
  'Clash 配置文件': 'Clash configuration files',
  'DNS 缓存已清理': 'DNS cache cleared',
  'Fake IP 缓存已清空': 'Fake IP cache cleared',
  '清空 Fake IP 缓存': 'Clear Fake IP cache',
  '清空 Fake IP 缓存？': 'Clear the Fake IP cache?',
  '清空后，内核会在下一次 DNS 查询时重新建立 Fake IP 映射。':
      'The core will rebuild Fake IP mappings as new DNS queries arrive.',
  '清空 Fake IP 缓存超时，请检查控制器连接':
      'Clearing the Fake IP cache timed out. Check the controller connection.',
  '当前内核不支持清空 Fake IP 缓存':
      'This core does not support clearing the Fake IP cache.',
  '重启代理服务？': 'Restart the proxy service?',
  '重启期间，代理连接会短暂中断。':
      'Proxy connections will briefly disconnect during the restart.',
  '本次会先清空代理运行日志。': 'The proxy runtime log will be cleared first.',
  '重启前清空代理日志': 'Clear proxy logs before restart',
  '将使用当前设备已保存的 SSH 密码。': 'The saved SSH password for this device will be used.',
  '输入的密码会保存在 Proxly 的设备设置中。':
      'The password you enter will be saved in Proxly’s device settings.',
  '路由器 SSH 密码': 'Router SSH password',
  '请填写路由器 SSH 密码': 'Enter the router SSH password',
  '无法保存这台设备的 SSH 密码，请重试':
      'Could not save the SSH password for this device. Try again.',
  '显示密码': 'Show password',
  '隐藏密码': 'Hide password',
  '正在保存路由器密码': 'Saving the router password',
  '清空运行日志失败，未重启代理服务':
      'Could not clear the runtime log. The proxy service was not restarted.',
  '控制器连接与内核信息': 'Controller connection and core details',
  '订阅用量与剩余配额': 'Subscription usage and remaining quota',
  '活动连接、累计流量与实时速率': 'Active connections, total traffic, and live speeds',
  '处理缓存、连接与代理服务': 'Manage caches, connections, and the proxy service',
  '查看、切换和编辑 YAML 配置': 'View, switch, and edit YAML configurations',
  '调整代理模式与常用选项': 'Adjust the proxy mode and common options',
  '查看首次设置、面板使用和备份恢复指南':
      'Set up Proxly, use the panels, and back up or restore your settings.',
  '查看各版本的改动与安装包': 'See release notes and downloads',
  '了解 IPA 下载、安装与续签': 'Learn how to download, install, and renew the IPA',
  '查看已知问题或提交反馈': 'Browse known issues or report a problem',
  '浏览代码与贡献指南': 'Browse the source code and contribution guide',
  '查看内置 Web 面板的上游项目': 'Visit the project behind the bundled web panel',
  'Proxly 是独立项目，与 Clash、OpenClash、Mihomo、Nikki 和 Zashboard 无官方关联。':
      'Proxly is independent of Clash, OpenClash, Mihomo, Nikki, and Zashboard.',
  'DNS模式': 'DNS mode',
  'GitHub API 返回格式异常': 'GitHub API returned an unexpected response',
  'GitHub API 请求频率超限，请稍后再试':
      'GitHub API rate limit exceeded. Please try again later',
  'IP:端口': 'IP:port',
  'OpenClash 地址': 'OpenClash address',
  'OpenClash 重启成功': 'OpenClash restarted successfully',
  'OpenClash 重启命令已发送': 'OpenClash restart command sent',
  'Proxly 帮你在手机上管理 OpenClash / Mihomo，':
      'Proxly helps you manage OpenClash / Mihomo from your phone,',
  'Proxly 帮你在手机上管理 OpenClash / Mihomo，查看运行状态、流量、连接和 YAML 配置。':
      'Manage OpenClash / Mihomo from your phone and view status, traffic, connections, and YAML configurations.',
  'Proxly 是一款专为 OpenClash / Mihomo 设计的 Android 监控面板，':
      'Proxly is an Android monitoring dashboard designed for OpenClash / Mihomo,',
  'Proxly 是一款专为 OpenClash / Mihomo 设计的 Android 监控面板，让你在手机上实时掌握代理状态、流量用量与连接详情，无需打开浏览器。':
      'Proxly is an Android monitoring dashboard for OpenClash / Mihomo that lets you monitor proxy status, traffic usage, and connection details from your phone without opening a browser.',
  'Proxly 与 Clash / OpenClash / Mihomo 项目无官方关联':
      'Proxly is not officially affiliated with Clash, OpenClash, or Mihomo',
  'SSH 登录': 'SSH login',
  'SSH 密码': 'SSH password',
  'SSH 端口': 'SSH port',
  '留空使用默认端口 22': 'Leave blank to use the default port 22',
  'SSH 端口必须为 1–65535 之间的整数': 'SSH port must be an integer between 1 and 65535',
  'SSH 密码（可选）': 'SSH password (optional)',
  'Token 错误': 'Invalid token',
  'Zashboard 面板更新': 'Zashboard panel update',
  '更新会替换控制台及 Zashboard 模式下的代理和连接界面。更新完成后，Proxly 会自动重启。':
      'The update replaces the console and the Zashboard views for Proxies and Connections. Proxly restarts automatically afterward.',
  '保存': 'Save',
  '保存设置': 'Save settings',
  '本地': 'Local',
  '本软件按"原样"提供，不附带任何明示或暗示的担保。':
      'This software is provided "as is", without warranty of any kind, express or implied.',
  '本软件以 MIT 协议开源，允许任何人免费使用、复制、修改、合并、':
      'This software is licensed under the MIT License. Anyone may use, copy, modify, merge,',
  '编辑 YAML 配置': 'Edit YAML configuration',
  '打开文件选择器': 'Open file picker',
  '安装': 'Install',
  '不保存': "Don't save",
  '测试连接': 'Test connection',
  '查看活跃连接和完整代理链路': 'View active connections and full proxy chains',
  '查看速率曲线与上传、下载用量': 'View speed charts and upload/download usage',
  '查看运行状态、流量、连接和 YAML 配置。':
      'View status, traffic, connections, and YAML configurations.',
  '处理中': 'Processing',
  '传输协议': 'Transport protocol',
  '代理': 'Proxy',
  '代理控制': 'Proxy control',
  '代理链路': 'Proxy chain',
  '当前更像是订阅链接或远程配置模式':
      'The current setup appears to use a subscription URL or remote configuration',
  '当前使用配置': 'Active configuration',
  '当前仍显示为订阅模式，请检查 OpenClash 配置':
      'The active source is still shown as subscription mode. Check the OpenClash configuration',
  '当前 Clash 内核不支持清理 DNS 缓存':
      'The current core does not support clearing the DNS cache',
  '当前 Clash 内核不支持关闭所有连接':
      'The current core does not support closing all connections',
  '导入配置': 'Import settings',
  '等待 Clash 重新上线...': 'Waiting for Clash to come back online...',
  '等待超时，请手动检查 Clash 状态': 'Timed out. Please check the Clash status manually',
  '第三方依赖': 'Third-party dependencies',
  '读取 OpenClash 当前使用的配置来源':
      'Read the configuration source currently used by OpenClash',
  '读取、编辑并上传 OpenClash YAML': 'Read, edit, and upload OpenClash YAML files',
  '读取、编辑并上传 YAML 配置': 'Read, edit, and upload YAML configurations',
  '读取、上传并编辑 OpenClash YAML 配置':
      'Read, upload, and edit OpenClash YAML configurations',
  '读取当前配置失败：请先在设置页填写并保存 SSH 密码':
      'Unable to load the active configuration. Save the SSH password in Settings first',
  '读取本地文件失败': 'Failed to read the local file',
  '读取本地文件': 'Read local file',
  '读取当前配置': 'Load active configuration',
  '读取配置列表': 'Load configuration list',
  '读取文件': 'Read file',
  '读取文件失败': 'Failed to read file',
  '读取更新检测设置失败': 'Failed to load update check setting',
  '保存更新检测设置失败': 'Failed to save update check setting',
  '更新版本': 'Update version',
  '应用更新': 'App updates',
  '自动检查更新': 'Check automatically',
  '断开全部连接': 'Close all connections',
  '允许局域网连接': 'Allow LAN connections',
  '运行时间': 'Uptime',
  '内存': 'Memory',
  '演示数据': 'Demo',
  '安装演示包失败，请重试。': 'Could not install the demo. Try again.',
  '退出演示': 'Exit demo',
  '演示配置': 'Demo configuration',
  '删除演示设备及演示包？': 'Delete the demo device and package?',
  '已清空模拟连接': 'Demo connections cleared',
  '缺少 SFTP 组件': 'SFTP component missing',
  '保存对配置的修改？': 'Save configuration changes?',
  '放弃后将无法恢复未保存的修改。': 'Discarded changes cannot be recovered.',
  '保存并退出': 'Save and exit',
  '保存并切换': 'Save and switch',
  '已保存': 'Saved',
  '保存设置失败，请重试': 'Could not save settings. Try again.',
  '读取中…': 'Loading…',
  '发布、分发、再授权及销售本软件的副本，但须保留上述版权声明与本许可声明。\n\n':
      'publish, distribute, sublicense, and/or sell copies of the software, provided that the copyright and permission notices are retained.\n\n',
  '发布包缺少 SHA256 摘要，已拒绝更新':
      'The release package has no SHA256 digest. Update rejected',
  '发布包下载地址不可信，已拒绝更新': 'The release package URL is not trusted. Update rejected',
  '发布包中未找到 dist.zip': 'dist.zip was not found in the release package',
  '返回': 'Back',
  '格式错误：不是有效的配置文件': 'Invalid format: not a valid configuration file',
  '跟随系统': 'Follow system',
  '更新': 'Update',
  '解析失败：文件内容不是合法 JSON': 'Parsing failed: the file does not contain valid JSON',
  '解析': 'Parse',
  '更新日志': 'Release notes',
  '更新完成，正在重启 Proxly…': 'Update complete. Restarting Proxly…',
  '更新中': 'Updating',
  '更新检测已关闭，可在关于页重新开启':
      'Update checks disabled. You can re-enable them on the About page.',
  '使用指南': 'User guide',
  '关于': 'About',
  '关于 Proxly': 'About Proxly',
  '搜索': 'Search',
  '规则列表': 'Rules',
  '规则提供者': 'Rule providers',
  '规则设置': 'Rule settings',
  '显示选中节点': 'Show selected node',
  '显示延迟数值': 'Show latency',
  '搜索 | 正则表达式': 'Search | Regex',
  '搜索规则': 'Search rules',
  '搜索规则提供者': 'Search rule providers',
  '规则类型': 'Rule type',
  '全部类型': 'All types',
  '策略': 'Policy',
  '全部策略': 'All policies',
  '暂无规则': 'No rules',
  '暂无规则提供者': 'No rule providers',
  '没有匹配的规则': 'No matching rules',
  '没有匹配的规则提供者': 'No matching rule providers',
  '控制器不支持读取规则': 'This controller does not expose rules',
  '读取规则失败': 'Could not load rules',
  '读取规则提供者失败': 'Could not load rule providers',
  '刷新规则': 'Refresh rules',
  '更新规则提供者': 'Update rule provider',
  '规则提供者更新失败': 'Failed to update rule provider',
  '规则提供者已更新': 'Rule provider updated',
  '规则数量': 'Rule count',
  '更新时间': 'Last updated',
  '规则': 'Rule',
  '欢迎使用 Proxly': 'Welcome to Proxly',
  '活跃连接': 'Active',
  '即将在外部浏览器中打开，确定继续？': 'This link will open in an external browser. Continue?',
  '继续': 'Continue',
  '继续更新': 'Continue update',
  '检查并更新': 'Check and update',
  '检查更新': 'Check for updates',
  '检查连接': 'Check connection',
  '检查失败，重试': 'Check failed. Retry',
  '检查中…': 'Checking…',
  '解压后未找到 index.html，发布包格式有误':
      'index.html was not found after extraction. The release package is invalid',
  '仅首尾': 'First and last only',
  '进程': 'Process',
  '进站地址': 'Inbound address',
  '进站名': 'Inbound name',
  '开发者选项': 'Developer options',
  '高级选项': 'Advanced options',
  '导入应用配置': 'Import app configuration',
  '导出应用配置': 'Export app configuration',
  '导入应用配置？': 'Import app configuration?',
  '将应用文件中的偏好设置，并添加缺少的设备。新设备需要重新填写凭据。':
      'Apply the preferences from this file and add missing devices. Enter credentials again for new devices.',
  '将载入应用偏好和设备信息。下一步可填写设备凭据。':
      'Load app preferences and device details. You can enter device credentials in the next step.',
  '配置已载入，完成设置后保存': 'Configuration loaded. Finish setup to save it.',
  '应用配置已导入': 'App configuration imported',
  '应用配置已导出': 'App configuration exported',
  '无法读取此 Proxly 配置文件': 'Could not read this Proxly configuration file',
  '导入应用配置失败': 'Could not import app configuration',
  '导出应用配置失败': 'Could not export app configuration',
  '清理 DNS 缓存': 'Clear DNS cache',
  '清理 DNS 缓存？': 'Clear DNS cache?',
  '清理 DNS 缓存超时，请检查控制器连接':
      'Clearing the DNS cache timed out. Check the controller connection',
  '将清理内核的 DNS 解析缓存。确定继续？': 'This clears the DNS cache. Continue?',
  '清理失败': 'Cleanup',
  '清理中': 'Clearing',
  '清理': 'Clear',
  '清理缓存': 'Clear cache',
  '计算中…': 'Calculating…',
  '无法统计': 'Size unavailable',
  '暂不支持 HTTPS，请确认控制器的局域网 HTTP 地址':
      'HTTPS is not supported. Check your controller’s local HTTP address.',
  '部分缓存未清理，请稍后重试': 'Some cached data remains. Try again later.',
  '更新包缺少有效的校验信息': 'Missing or invalid package checksum',
  '缓存清理完成': 'Cache cleared',
  '无法清理缓存，请重试': 'Unable to clear cache. Try again',
  '约 {size}': 'About {size}',
  '设置保存失败': 'Unable to save settings',
  '关闭连接': 'Close connections',
  '关闭所有连接？': 'Close all connections?',
  '关闭连接超时，请检查控制器连接':
      'Closing connections timed out. Check the controller connection',
  '将立即关闭当前所有代理连接，部分应用可能会自动重新连接。确定继续？':
      'This immediately closes all active proxy connections. Some apps may reconnect automatically. Continue?',
  '关闭中': 'Closing',
  '关闭更新检测': 'Disable update checks',
  '开始设置': 'Get started',
  '协议与声明': 'Legal documents',
  '使用须知': 'Terms of Use',
  '免责声明': 'Disclaimer',
  '隐私政策': 'Privacy Policy',
  '我已阅读并同意《使用须知》、《免责声明》及《隐私政策》。':
      'I have read and agree to the Terms of Use, the Disclaimer, and the Privacy Policy.',
  '请阅读并同意《使用须知》、《免责声明》及《隐私政策》后继续。':
      'Please read and agree to the Terms of Use, the Disclaimer, and the Privacy Policy to continue.',
  '使用前请阅读': 'Before you get started',
  '不同意': 'Disagree',
  '同意并继续': 'Agree and continue',
  '无法读取此文档': 'Could not load this document',
  '开源协议': 'Open-source license',
  '控制器地址': 'Controller address',
  '控制器密钥': 'Controller secret',
  '控制台': 'Console',
  '累计上传': 'Total upload',
  '累计下载': 'Total download',
  '立即更新': 'Update now',
  '立即重启': 'Restart now',
  '例如 192.168.1.1:9090': 'For example, 192.168.1.1:9090',
  '连接': 'Connections',
  '连接ID': 'Connection ID',
  '连接类型': 'Connection type',
  '已关闭': 'Closed',
  '改为升序': 'Sort ascending',
  '改为降序': 'Sort descending',
  '全部来源': 'All sources',
  '当前来源暂无连接': 'No connections from this source',
  '暂无活动连接': 'No active connections',
  '暂无已关闭的连接': 'No closed connections',
  '暂无连接': 'No connections',
  '清除筛选': 'Clear filters',
  '没有匹配的订阅': 'No matching subscriptions',
  '没有匹配的代理组': 'No matching proxy groups',
  '将断开全部 {count} 条活动连接，包括筛选范围以外的连接。':
      'Disconnect all {count} active connections, including those outside the filter?',
  '配置超过容量限制，未应用更改':
      'Configuration exceeds the size limit. No changes were applied.',
  '备份包含 {count} 个图标，其他代理组会保留。':
      'The backup contains {count} icons. Other groups will be kept.',
  '测速已停止，完成 {done}/{total}': 'Test stopped after {done}/{total}',
  '没有匹配的连接': 'No matching connections',
  '显示完整代理链': 'Show full proxy chain',
  '活跃': 'Active',
  '基本': 'Basic',
  '来源与目标': 'Source and destination',
  '入站用户': 'Inbound user',
  '显示简短代理链': 'Shorten proxy chain',
  '继续刷新连接': 'Resume connection refresh',
  '暂停刷新连接': 'Pause connection refresh',
  '简介': 'Overview',
  '详情': 'Details',
  '连接设置': 'Connection settings',
  '连接详情': 'Connection details',
  '连接信息': 'Connection information',
  '链接': 'Link',
  '流量信息': 'Traffic information',
  '路由器密码': 'Router password',
  '没有从 OpenClash 配置中找到本地 YAML 文件':
      'No local YAML file was found in the OpenClash configuration',
  '没有可导入的非冲突配置': 'No non-conflicting settings to import',
  '没有找到 YAML 配置文件，可上传新配置。':
      'No YAML configuration found. You can upload a new one.',
  '没有找到可切换的 YAML 配置文件': 'No switchable YAML configuration found',
  '密钥错误，请检查后重试': 'Invalid secret. Check it and try again',
  '密钥验证失败，请检查后重试': 'Secret verification failed. Check it and try again',
  '面板发布包校验失败，请稍后重试':
      'Panel release package verification failed. Please try again later',
  '面板尚未加载，请稍后再试': 'The panel is not ready. Please try again shortly',
  '目标地址': 'Destination address',
  '内核版本': 'Core version',
  '排序': 'Sort',
  '配置文件': 'Configuration file',
  '点按切换主题，长按拖动': 'Tap to switch themes. Hold to move.',
  '浅色': 'Light',
  '切换并重启': 'Switch and restart',
  '切换当前配置？': 'Switch the active configuration?',
  '切换配置': 'Switch configuration',
  '切换配置失败：请先在设置页填写并保存 SSH 密码':
      'Unable to switch configurations. Save the SSH password in Settings first',
  '切换语言': 'Change language',
  '通用设置': 'General',
  '面板设置': 'Panels',
  '运行设置': 'Operation',
  '配置管理': 'Configuration',
  '缓存管理': 'Cache',
  '应用语言': 'App language',
  '语言': 'Language',
  '请求超时，请检查网络连接后重试':
      'Request timed out. Check your network connection and try again',
  '请输入密码': 'Enter password',
  '请输入路径': 'Enter path',
  '请输入密钥': 'Enter secret',
  '请输入(IP:端口)': 'Enter IP:port',
  '请输入管理密钥': 'Enter the controller secret',
  '控制器地址或端口无效': 'Invalid controller address or port',
  '请填写 Clash 控制器地址': 'Enter the Clash controller address',
  '请先填写 Clash 控制器地址': 'Enter the Clash controller address first',
  '请先填写 OpenClash 地址': 'Enter the OpenClash address first',
  '请先填写控制器地址': 'Enter the controller address first',
  '请先在设置页填写 Clash 地址': 'Enter the Clash address in Settings first',
  '请先在设置页填写 OpenClash 地址': 'Enter the OpenClash address in Settings first',
  '请先在设置页填写 SSH 密码': 'Enter the SSH password in Settings first',
  '请先在设置页填写并保存 SSH 密码': 'Enter and save the SSH password in Settings first',
  '请选择 .yaml 文件': 'Select a .yaml file',
  '请允许"安装未知应用"\n开启后重新点击更新':
      'Allow "Install unknown apps"\nThen tap Update again',
  '清除 SSH 信任失败，请重试': 'Could not clear SSH trust. Please retry.',
  '继续编辑': 'Keep editing',
  '放弃修改': 'Discard changes',
  '保存语言失败，请重试': 'Could not save language. Please retry.',
  '保存 SSH 密码失败，请重试': 'Could not save the SSH password. Please retry.',
  '操作失败，请重试': 'Operation failed. Please retry.',
  '取消下载': 'Cancel download',
  '下载 IPA': 'Download IPA',
  '下载完成': 'Download complete',
  '分享 IPA': 'Share IPA',
  '取消': 'Cancel',
  '稍后': 'Later',
  '去开启': 'Open settings',
  '去设置': 'Go to Settings',
  '确定': 'OK',
  '确认': 'Confirm',
  '确认更新 Zashboard？': 'Update Zashboard?',
  '确认重启': 'Confirm restart',
  '确认重启 OpenClash': 'Restart OpenClash?',
  '配置已保存，是否立即重启 OpenClash 使修改生效？':
      'The configuration was saved. Restart OpenClash now to apply the changes?',
  '让你在手机上实时掌握代理状态、流量用量与连接详情，无需打开浏览器。':
      'so you can monitor proxy status, traffic usage, and connection details without opening a browser.',
  '上传': 'Upload',
  '上传量': 'Uploaded',
  '上传配置': 'Upload configuration',
  '上传速度': 'Upload speed',
  '上传新配置': 'Upload new configuration',
  '文件名': 'File name',
  '请输入文件名': 'Enter a file name',
  '上传目录：/etc/openclash/config': 'Upload directory: /etc/openclash/config',
  '文件名不能为空': 'File name cannot be empty',
  '文件名不能是 . 或 ..': 'File name cannot be . or ..',
  '文件名不能包含路径分隔符或控制字符':
      'File name cannot contain path separators or control characters',
  '文件名需以 .yaml 结尾': 'File name must end with .yaml',
  '文件名无效，请输入 .yaml 文件名': 'Invalid file name. Enter a .yaml file name',
  '目标文件名已存在': 'A file with that name already exists',
  '重命名失败且无法完整回滚，请检查当前配置文件和 OpenClash 配置引用':
      'Rename failed and could not be fully rolled back. Check the configuration file and OpenClash reference',
  '无法更新 OpenClash 配置引用，文件名已恢复':
      'The OpenClash configuration reference could not be updated. The file name was restored',
  '重命名': 'Rename',
  '导出': 'Export',
  '导出配置': 'Export configuration',
  '正在使用': 'Active configuration',
  '总行数': 'Lines',
  '编码': 'Encoding',
  '尚未读取': 'Not loaded yet',
  '设置': 'Settings',
  '设置已保存': 'Settings saved',
  '已临时切换代理后端，下次冷启动或后台满 5 分钟返回后将重新识别':
      'Proxy backend switched temporarily. Detection resumes on the next cold start or after 5 minutes in the background.',
  '深色': 'Dark',
  '时间 旧→新': 'Time: oldest first',
  '时间 新→旧': 'Time: newest first',
  '实时流量': 'Live traffic',
  '使用偏好': 'Preferences',
  '是否立即下载并安装？': 'Download and install now?',
  '首页': 'Home',
  '刷新当前配置': 'Refresh active configuration',
  '刷新列表': 'Refresh list',
  '填写控制器地址；密钥和 SSH 密码可按需填写，之后可在设置页修改':
      'Enter the controller address. The secret and SSH password are optional and can be changed later in Settings',
  '填写 OpenClash 外部控制地址，格式为 IP:端口':
      'Enter the OpenClash controller address in IP:port format',
  '填写 config 文件夹内的目标路径，例如 /etc/openclash/config/config.yaml':
      'Enter a target path in the config folder, for example /etc/openclash/config/config.yaml',
  '跳过此版本': 'Skip this version',
  '切换代理节点并测试延迟': 'Switch proxies and test latency',
  '外部控制密钥（可选）': 'External controller secret (optional)',
  '外观模式': 'Appearance',
  '更多': 'More',
  '外观主题': 'Theme',
  '纯黑模式': 'Pure black mode',
  '深色使用纯黑背景': 'Use true black in dark mode',
  '标准': 'Standard',
  '纯黑': 'Pure black',
  '底栏样式': 'Navigation bar',
  '固定': 'Docked',
  '悬浮': 'Floating',
  '切换动画': 'Transition animation',
  '无动画': 'None',
  '滑动': 'Slide',
  '淡入淡出': 'Fade',
  '底栏效果': 'Bottom bar effects',
  '关闭': 'Off',
  '主题保存失败': 'Could not save theme',
  '完成设置': 'Finish setup',
  '完整链路': 'Full chain',
  '未保存': 'Unsaved',
  '未连接': 'Not connected',
  '未配置 Clash 地址': 'Clash address not configured',
  '未设置密钥可留空': 'Leave blank if no secret is configured',
  '未使用 YAML 配置': 'Not using a YAML configuration',
  '未知版本': 'Unknown version',
  '文件超过 5 MB 限制': 'File exceeds the 5 MB limit',
  '无法连接，请检查地址是否正确': 'Unable to connect. Check the address',
  '无法连接控制器，请检查地址和端口':
      'Unable to connect to the controller. Check the address and port',
  '无更新': 'No updates',
  '下载量': 'Downloaded',
  '下载': 'Download',
  '下载内容 SHA256 校验失败': 'Downloaded file failed SHA256 verification',
  '下载内容不是有效 APK': 'Downloaded file is not a valid APK',
  '下载内容不是有效 IPA': 'Downloaded file is not a valid IPA',
  '下载速度': 'Download speed',
  '显示控制台按钮': 'Show Console button',
  '显示主题悬浮球': 'Show floating theme button',
  '新连接': 'New connection',
  '嗅探主机': 'Sniffed host',
  '需要 SSH 密码': 'SSH password required',
  '选择 YAML 配置': 'Select YAML configuration',
  'YAML 配置文件': 'YAML configuration files',
  '选择 YAML 配置文件': 'Select a YAML configuration file',
  '选择后会写入 OpenClash 当前配置，并在确认后重启。':
      'The selected file becomes the active OpenClash configuration and OpenClash restarts after confirmation.',
  '已复制': 'Copied',
  '版本号已复制': 'Version copied',
  '已同步': 'Synced',
  '用于读取和编辑 OpenClash 配置文件':
      'Used to read and edit OpenClash configuration files',
  '用于访问已设置密钥的控制器，未设置可留空': 'Required only when the controller uses a secret',
  '用于管理 YAML 配置和重启 OpenClash，未使用 SSH 可留空':
      'Used to manage YAML configurations and restart OpenClash; optional when SSH is not used',
  '用于管理配置文件和重启 OpenClash':
      'Used to manage configuration files and restart OpenClash',
  '已用': 'Used',
  '源地址': 'Source address',
  '远程路径': 'Remote path',
  '远程路径需以 .yaml 或 .yml 结尾': 'The remote path must end with .yaml or .yml',
  '远端地址': 'Remote address',
  '运行概览': 'Overview',
  '运行中': 'Running',
  '暂无活跃连接': 'No active connections',
  '正在读取...': 'Loading...',
  '正在加载控制台': 'Loading console',
  '正在检查最新版本…': 'Checking for the latest version…',
  '正在解压…': 'Extracting…',
  '正在解压面板文件…': 'Extracting panel files…',
  '正在连接 SSH...': 'Connecting over SSH...',
  '正在保存设置...': 'Saving settings...',
  '正在切换配置并重启 OpenClash...':
      'Switching configuration and restarting OpenClash...',
  '正在重启 OpenClash...': 'Restarting OpenClash...',
  '正在验证设置...': 'Verifying settings...',
  '剩余': 'Remaining',
  '总量': 'Total',
  '无限制': 'Unlimited',
  '维护操作': 'Maintenance',
  '直连': 'Direct',
  '只扫描 Clash/OpenClash 目录下的 config 文件夹。':
      'Only config folders under Clash/OpenClash directories are scanned.',
  '只支持上传到 Clash/OpenClash config 文件夹内的 YAML 文件':
      'YAML files can only be uploaded into a Clash/OpenClash config folder',
  '只支持上传到 Clash/OpenClash 的 config 文件夹':
      'Uploads are limited to Clash/OpenClash config folders',
  '重启 Clash': 'Restart Clash',
  '重启': 'Restart',
  '重启 OpenClash': 'Restart OpenClash',
  '重启中': 'Restarting',
  '重启失败': 'Restart failed',
  '重试': 'Retry',
  'OpenClash 快捷设置': 'OpenClash quick settings',
  '正在应用设置...': 'Applying setting...',
  'Clash 返回了不支持的代理模式': 'Clash returned an unsupported proxy mode',
  '读取快捷设置': 'Load quick settings',
  '直接读取并调整 OpenClash 当前运行参数':
      'Read and adjust the active OpenClash runtime settings',
  '运行模式': 'Running mode',
  '所有代理连接已关闭': 'All proxy connections have been closed',
  '更新检测': 'Update checks',
  '增强': 'Enhanced',
  '兼容': 'Compatible',
  '混合': 'Mixed',
  '代理模式': 'Proxy mode',
  '全局': 'Global',
  '区域绕过': 'Area bypass',
  '未知错误': 'Unknown error',
  '大陆': 'Mainland',
  '海外': 'Overseas',
  '停用': 'Off',
  '域名嗅探': 'Domain sniffing',
  'DNS 代理': 'DNS proxy',
  '流媒体解锁': 'Streaming unlock',
  '当前 OpenClash 未提供流媒体解锁组件':
      'The current OpenClash installation does not provide streaming unlock',
  '需要先在 OpenClash 中启用路由器本机代理': 'Enable router-self proxy in OpenClash first',
  '仅支持规则代理模式': 'Available only in Rule mode',
  '流媒体解锁仅支持规则代理模式': 'Streaming unlock is available only in Rule mode',
  '请先在 OpenClash 中启用路由器本机代理': 'Enable router-self proxy in OpenClash first',
  '请先关闭流媒体解锁': 'Turn off streaming unlock first',
  '运行模式已更新': 'Running mode updated',
  '代理模式已更新': 'Proxy mode updated',
  '区域绕过已更新': 'Area bypass updated',
  '域名嗅探已更新': 'Domain sniffing updated',
  'DNS 代理已更新': 'DNS proxy updated',
  '流媒体解锁已更新': 'Streaming unlock updated',
  '流媒体解锁已启用，后台任务将在下一轮检测中生效':
      'Streaming unlock enabled; the background task will pick it up on its next check',
  '流媒体解锁已关闭': 'Streaming unlock disabled',
  '增加缩进': 'Indent',
  '减少缩进': 'Outdent',
  '光标左移': 'Move cursor left',
  '光标右移': 'Move cursor right',
  '光标上移': 'Move cursor up',
  '光标下移': 'Move cursor down',
  '当前环境缺少 UCI 工具': 'UCI is unavailable in the current environment',
  '当前环境缺少 Curl 工具': 'Curl is unavailable in the current environment',
  '当前环境缺少 Ruby，无法安全修改运行时配置':
      'Ruby is unavailable, so the runtime configuration cannot be changed safely',
  'Mihomo 当前未运行': 'Mihomo is not running',
  '未找到 OpenClash 生成的运行时配置':
      'The OpenClash-generated runtime configuration was not found',
  '当前环境不支持 OpenClash 防火墙重载':
      'The current environment does not support OpenClash firewall reloads',
  '当前运行模式不支持无重启切换':
      'The current running mode cannot be changed without a restart',
  '无法创建设置备份': 'Unable to create a settings backup',
  '运行时配置修改失败': 'Failed to modify the runtime configuration',
  'Mihomo 热重载失败': 'Mihomo hot reload failed',
  'OpenClash 防火墙重载失败': 'OpenClash firewall reload failed',
  'OpenClash 设置保存失败': 'Failed to save OpenClash settings',
  '重新读取后设置未生效': 'The setting did not take effect after verification',
  'Mihomo 未能连续通过健康检查': 'Mihomo did not pass consecutive health checks',
  '安装包超过 250 MB 限制': 'The package exceeds the 250 MB limit',
  '检测到 Mihomo 进程发生变化': 'The Mihomo process changed during the operation',
  '实际状态可能不完整，请检查 OpenClash':
      'The actual state may be incomplete; check OpenClash',
  '当前环境无法完成无重启切换':
      'The current environment cannot complete a restart-free change',
  '检测版本': 'Check version',
  '检测中…': 'Checking…',
  '检查': 'Check',
  '版本格式异常': 'Invalid version format',
  'SSH 设备信任': 'Trusted SSH devices',
  '尚未信任 SSH 设备': 'No trusted SSH devices',
  '清除 SSH 信任': 'Clear SSH trust',
  '清除 SSH 信任？': 'Clear trusted SSH devices?',
  '清除后，下次执行 YAML、快捷设置或重启操作时，需要重新确认设备指纹。':
      'After clearing trust, you must verify the device fingerprint again before using YAML, quick settings, or restart actions.',
  'SSH 信任已清除': 'SSH trust cleared',
  '确认 SSH 设备身份': 'Verify SSH device identity',
  'SSH 身份指纹已变化': 'SSH host fingerprint changed',
  '首次连接此 SSH 设备。请确认该指纹属于你的路由器，确认前不会发送 SSH 密码。':
      'This is the first connection to this SSH device. Verify that the fingerprint belongs to your router. The SSH password will not be sent before confirmation.',
  '设备指纹与此前记录不一致。可能是路由器重装或更新，也可能存在冒充风险。请确认后再继续。':
      'The device fingerprint differs from the trusted record. The router may have been reinstalled or updated, but this can also indicate impersonation. Verify it before continuing.',
  '设备': 'Device',
  '算法': 'Algorithm',
  '旧指纹': 'Previous fingerprint',
  '新指纹': 'New fingerprint',
  'SHA-256 指纹': 'SHA-256 fingerprint',
  '信任并继续': 'Trust and continue',
  '信任新指纹并继续': 'Trust new fingerprint and continue',
  '发布包超过 50 MB，已停止下载': 'The release package exceeds 50 MB. Download stopped',
  '发布包文件数量超过 2000 项': 'The release package contains more than 2,000 entries',
  '发布包包含异常条目': 'The release package contains an invalid entry',
  '发布包解压后的总大小超过 100 MB': 'The extracted release package exceeds 100 MB',
  '配置文件超过 5 MB，无法导入': 'The settings file exceeds 5 MB and cannot be imported',
  '配置项超过 2000 个，无法导入':
      'The settings file contains more than 2,000 entries and cannot be imported',
  'Copyright © 2026 Proxly\n\n本软件以 MIT 协议开源，允许任何人免费使用、复制、修改、合并、发布、分发、再授权及销售本软件的副本，但须保留上述版权声明与本许可声明。\n\n本软件按"原样"提供，不附带任何明示或暗示的担保。':
      'Copyright © 2026 Proxly\n\nThis software is licensed under the MIT License. Permission is granted to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies, provided that the copyright and permission notices are retained.\n\nThis software is provided "as is", without warranty of any kind, express or implied.',
};

String? _dynamicEnglish(String source) {
  final savedFailure = RegExp(r'^设置已保存，但代理服务未恢复正常：(.+)$').firstMatch(source);
  if (savedFailure != null) {
    final detail =
        savedFailure[1]!.replaceAll('。可使用重启按钮重试', '. Use Restart to retry');
    return 'Settings saved, but the proxy service did not recover: $detail';
  }

  if (source.contains('代理服务')) {
    final legacy = _dynamicEnglish(source.replaceAll('代理服务', 'OpenClash'));
    if (legacy != null) return legacy.replaceAll('OpenClash', 'proxy service');
  }

  Match? match;
  if ((match = RegExp(r'^插入 (.+)$').firstMatch(source)) != null) {
    return 'Insert ${match![1]}';
  }
  if ((match = RegExp(r'^应用失败，已恢复原设置：(.+)$').firstMatch(source)) != null) {
    return 'Change failed and the previous setting was restored: ${_english[match![1]] ?? match[1]}';
  }
  if ((match = RegExp(r'^应用失败且未能完整回滚：(.+)$').firstMatch(source)) != null) {
    return 'The change and rollback both failed: ${_english[match![1]] ?? match[1]}';
  }
  if ((match = RegExp(r'^应用失败：(.+)$').firstMatch(source)) != null) {
    return 'Change failed: ${_english[match![1]] ?? match[1]}';
  }
  if ((match = RegExp(r'^(\d+) 分钟$').firstMatch(source)) != null) {
    return '${match![1]} min';
  }
  if ((match = RegExp(r'^(\d+)(秒|分钟|小时|天)前$').firstMatch(source)) != null) {
    final count = match![1]!;
    final unit = switch (match[2]) {
      '秒' => 'second',
      '分钟' => 'minute',
      '小时' => 'hour',
      _ => 'day',
    };
    return '$count $unit${count == '1' ? '' : 's'} ago';
  }
  if ((match = RegExp(r'^所在目录：(.+)$').firstMatch(source)) != null) {
    return 'Directory: ${match![1]}';
  }
  if ((match = RegExp(r'^总行数：(\d+)$').firstMatch(source)) != null) {
    return 'Lines: ${match![1]}';
  }
  if ((match = RegExp(r'^行 (\d+)，列 (\d+)$').firstMatch(source)) != null) {
    return 'Line ${match![1]}, column ${match[2]}';
  }
  if (source == '编码：UTF-8') return 'Encoding: UTF-8';
  if ((match = RegExp(r'^设置已保存但重启失败：(.+)$').firstMatch(source)) != null) {
    return 'Settings were saved, but OpenClash failed to restart: ${match![1]}';
  }
  if ((match = RegExp(r'^配置已切换，但 OpenClash 重启失败：(.+)$').firstMatch(source)) !=
      null) {
    return 'The configuration was switched, but OpenClash failed to restart: ${match![1]}';
  }
  if ((match = RegExp(r'^(.+)失败：(.+)$').firstMatch(source)) != null) {
    final failureMatch = match!;
    return '${_english[failureMatch[1]] ?? failureMatch[1]} failed: ${failureMatch[2]}';
  }
  if ((match = RegExp(r'^错误：(.+)$').firstMatch(source)) != null) {
    return 'Error: ${match![1]}';
  }
  if ((match = RegExp(r'^无法连接：(.+)$').firstMatch(source)) != null) {
    return 'Unable to connect: ${match![1]}';
  }
  if ((match = RegExp(r'^连接(?:正常|成功) · Clash (.+)$').firstMatch(source)) !=
      null) {
    return 'Connected · Clash ${match![1]}';
  }
  if ((match = RegExp(r'^连接失败 · (?:HTTP|状态码) (.+)$').firstMatch(source)) !=
      null) {
    return 'Connection failed · HTTP ${match![1]}';
  }
  if ((match = RegExp(r'^请求失败 (.+)$').firstMatch(source)) != null) {
    return 'Request failed: ${match![1]}';
  }
  if ((match =
          RegExp(r'^下载失败(?: HTTP|:|：| \()?(.+?)(?:\))?$').firstMatch(source)) !=
      null) {
    return 'Download failed: ${match![1]!.trim()}';
  }
  if ((match = RegExp(r'^(.+) 行$').firstMatch(source)) != null) {
    return '${match![1]} lines';
  }
  if ((match = RegExp(r'^行 (.+), 列 (.+)$').firstMatch(source)) != null) {
    final positionMatch = match!;
    return 'Line ${positionMatch[1]}, column ${positionMatch[2]}';
  }
  if ((match = RegExp(r'^版本 (.+)$').firstMatch(source)) != null) {
    return 'Version ${match![1]}';
  }
  if ((match = RegExp(r'^发现新版本 (.+)$').firstMatch(source)) != null) {
    return 'New version ${match![1]} available';
  }
  if ((match = RegExp(r'^当前已是最新版本 (.+)$').firstMatch(source)) != null) {
    return 'You already have the latest version (${match![1]})';
  }
  if ((match =
          RegExp(r'^(?:正在)?下载 (.+?)(?:… (\d+)%|…)?$').firstMatch(source)) !=
      null) {
    final progress = match![2];
    return progress == null
        ? 'Downloading ${match[1]}…'
        : 'Downloading ${match[1]}… $progress%';
  }
  if ((match = RegExp(r'^已保存 (.+)，修改会在重启 OpenClash 后生效$').firstMatch(source)) !=
      null) {
    return 'Saved ${match![1]}. Changes take effect after OpenClash restarts';
  }
  if ((match = RegExp(r'^已保存 (.+)$').firstMatch(source)) != null) {
    return 'Saved ${match![1]}';
  }
  if ((match = RegExp(r'^已上传 (.+)$').firstMatch(source)) != null) {
    return 'Uploaded ${match![1]}';
  }
  if ((match = RegExp(r'^已重命名为 (.+)$').firstMatch(source)) != null) {
    return 'Renamed to ${match![1]}';
  }
  if ((match = RegExp(r'^已导出 (.+)$').firstMatch(source)) != null) {
    return 'Exported ${match![1]}';
  }
  if ((match = RegExp(r'^已删除 (.+)$').firstMatch(source)) != null) {
    return 'Deleted ${match!.group(1)}';
  }
  if ((match = RegExp(r'^已发现 (\d+) 个 YAML 文件$').firstMatch(source)) != null) {
    return 'Found ${match![1]} YAML files';
  }
  if ((match = RegExp(r'^正在切换到 (.+)$').firstMatch(source)) != null) {
    return 'Switching to ${match![1]}';
  }
  if ((match = RegExp(r'^已切换到 (.+)，OpenClash 正在重启$').firstMatch(source)) !=
      null) {
    return 'Switched to ${match![1]}; OpenClash is restarting';
  }
  if ((match = RegExp(r'^已切换到 (.+)$').firstMatch(source)) != null) {
    return 'Switched to ${match![1]}';
  }
  if ((match = RegExp(r'^将切换到 (.+) 并重启 OpenClash。重启期间代理会短暂断开。$')
          .firstMatch(source)) !=
      null) {
    return 'Switch to ${match![1]} and restart OpenClash? The proxy will be briefly unavailable.';
  }
  if ((match = RegExp(r'^已导入 (\d+) 项配置，跳过 (\d+) 项冲突数据$').firstMatch(source)) !=
      null) {
    return 'Imported ${match![1]} settings and skipped ${match[2]} conflicting entries';
  }
  if ((match = RegExp(r'^已信任 (\d+) 台 SSH 设备$').firstMatch(source)) != null) {
    return '${match![1]} trusted SSH devices';
  }
  if ((match = RegExp(r'^配置已导入，但有 (\d+) 个页面未能立即刷新$').firstMatch(source)) !=
      null) {
    return 'Settings imported, but ${match![1]} pages could not refresh immediately';
  }
  if ((match = RegExp(r'^发布包包含不支持的符号链接: (.+)$').firstMatch(source)) != null) {
    return 'The release package contains an unsupported symbolic link: ${match![1]}';
  }
  if ((match = RegExp(r'^发布包中的单个文件超过 20 MB: (.+)$').firstMatch(source)) !=
      null) {
    return 'A file in the release package exceeds 20 MB: ${match![1]}';
  }
  if ((match = RegExp(r'^发布包包含异常压缩文件: (.+)$').firstMatch(source)) != null) {
    return 'The release package contains a suspiciously compressed file: ${match![1]}';
  }
  if ((match = RegExp(r'^发布包包含重复路径: (.+)$').firstMatch(source)) != null) {
    return 'The release package contains a duplicate path: ${match![1]}';
  }
  if ((match = RegExp(r'^发布包包含冲突路径: (.+)$').firstMatch(source)) != null) {
    return 'The release package contains a conflicting path: ${match![1]}';
  }
  if ((match = RegExp(r'^配置项 (.+) 超过 1 MB，无法导入$').firstMatch(source)) != null) {
    return 'Setting ${match![1]} exceeds 1 MB and cannot be imported';
  }
  if ((match = RegExp(r'^GitHub API 请求失败 \((.+)\)$').firstMatch(source)) !=
      null) {
    return 'GitHub API request failed (${match![1]})';
  }
  if ((match = RegExp(r'^发布包包含不安全路径: (.+)$').firstMatch(source)) != null) {
    return 'The release package contains an unsafe path: ${match![1]}';
  }
  if ((match = RegExp(r'^下载内容类型异常: (.+)$').firstMatch(source)) != null) {
    return 'Unexpected download content type: ${match![1]}';
  }
  if ((match = RegExp(r'^安装失败\((.+)\): (.+)$').firstMatch(source)) != null) {
    return 'Installation failed (${match![1]}): ${match[2]}';
  }
  if ((match = RegExp(r'^已发送切换命令，但当前仍显示为订阅模式，请检查 OpenClash 配置$')
          .firstMatch(source)) !=
      null) {
    return 'The switch command was sent, but the active source is still shown as subscription mode. Check the OpenClash configuration.';
  }
  if (source == '已发送切换命令，但未能确认当前配置已变更') {
    return 'The switch command was sent, but the active configuration change could not be confirmed.';
  }
  if ((match = RegExp(r'^新版本 (.+)$').firstMatch(source)) != null) {
    return 'New version ${match![1]}';
  }
  return null;
}
