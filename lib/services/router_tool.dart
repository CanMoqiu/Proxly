enum RouterTool {
  openClash,
  nikki,
  singBox,
  passWall,
  generic;

  String get label => switch (this) {
        openClash => 'OpenClash',
        nikki => 'Nikki',
        singBox => 'sing-box',
        passWall => 'PassWall',
        generic => 'Mihomo 通用配置',
      };
  bool get supportsClashApi => this != passWall;
  // Keep existing profiles usable while these backends are unavailable in pickers.
  bool get allowsManualSelection => this != singBox && this != passWall;
  bool get supportsWebPanels => supportsClashApi && this != singBox;
  bool get supportsSshManagement => this == openClash || this == nikki;
  bool get supportsClashQuickSettings =>
      supportsSshManagement || this == generic;
  bool get supportsProviderTraffic => supportsClashApi && this != singBox;
  String get uciPackage => switch (this) {
        openClash => 'openclash',
        nikki => 'nikki',
        _ => throw UnsupportedError('No Clash UCI adapter selected'),
      };
  String get uploadDirectory => switch (this) {
        openClash => '/etc/openclash/config',
        nikki => '/etc/nikki/profiles',
        _ => throw UnsupportedError('No YAML adapter selected'),
      };
  List<String> get configDirectories => switch (this) {
        openClash => const [
            '/etc/openclash/config',
            '/openclash/config',
            '/etc/clash/config',
            '/root/.config/clash/config'
          ],
        nikki => const ['/etc/nikki/profiles', '/etc/nikki/subscriptions'],
        _ => const [],
      };
  String get restartCommand =>
      '[ -x /etc/init.d/$uciPackage ] && /etc/init.d/$uciPackage restart';

  static RouterTool parse(String? value) => switch (value) {
        'nikki' => nikki,
        'singBox' => singBox,
        'passWall' => passWall,
        'generic' => generic,
        null || 'openClash' => openClash,
        _ => generic,
      };
}

enum ProxyCore {
  unknown,
  clash,
  mihomo,
  singBox;

  String get label => switch (this) {
        unknown => '未识别内核',
        clash => 'Clash',
        mihomo => 'Mihomo',
        singBox => 'sing-box',
      };
  static ProxyCore fromClashVersion(String version, {required bool meta}) {
    if (version.trim().toLowerCase().startsWith('sing-box ')) return singBox;
    return meta ? mihomo : clash;
  }

  static ProxyCore parse(String? value) =>
      values.where((core) => core.name == value).firstOrNull ?? unknown;
}
