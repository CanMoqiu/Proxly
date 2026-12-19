import '../../services/clash_host_validator.dart';
import '../../services/connection_settings_store.dart';
import '../../services/router_tool.dart';
import '../../services/ssh_service.dart';

class PassWallStatus {
  const PassWallStatus({
    required this.enabled,
    required this.running,
    required this.node,
    required this.core,
  });

  final bool enabled, running;
  final String? node, core;

  factory PassWallStatus.parse(String output) {
    if (output.length > 4096) throw const FormatException('PassWall status');
    final fields = <String, String>{};
    for (final line in output.split('\n')) {
      final separator = line.indexOf('=');
      if (separator > 0) {
        fields[line.substring(0, separator)] =
            line.substring(separator + 1).trim();
      }
    }
    final enabled = fields['enabled'];
    final running = fields['running'];
    if (!const {'0', '1'}.contains(enabled) ||
        !const {'0', '1'}.contains(running)) {
      throw const FormatException('Invalid PassWall status');
    }
    return PassWallStatus(
      enabled: enabled == '1',
      running: running == '1',
      node: _optional(fields['node']),
      core: _optional(fields['core']),
    );
  }

  static String? _optional(String? value) =>
      value == null || value.isEmpty ? null : value;
}

class PassWallAdapter {
  const PassWallAdapter();

  static const missingPassword = '请输入 SSH 密钥';
  static const unavailable = '无法读取 PassWall，请检查 SSH 和 OpenWrt 上的 PassWall。';

  static String failureMessage(Object error) =>
      error is StateError && error.message == missingPassword
          ? missingPassword
          : unavailable;

  Future<PassWallStatus> inspect(ConnectionSettings settings) async {
    final host = ClashHostValidator.hostOnly(settings.host);
    if (ClashHostValidator.validationError(settings.host) != null) {
      throw const FormatException('Invalid PassWall host');
    }
    if (settings.sshPassword.isEmpty) throw StateError(missingPassword);
    return PassWallStatus.parse(await SshService.runText(
      host,
      settings.sshPassword,
      _inspectCommand,
      port: settings.sshPort,
      deviceId: settings.deviceId,
      operationTimeout: const Duration(seconds: 10),
    ));
  }

  Future<ConnectionSettings> _active(int generation) async {
    final store = ConnectionSettingsStore.instance;
    final settings = await store.load();
    store.requireDeviceGeneration(generation);
    if (settings.routerTool != RouterTool.passWall) {
      throw StateError('PassWall device changed');
    }
    return settings;
  }

  Future<PassWallStatus> inspectActive(int generation) async =>
      inspect(await _active(generation));

  Future<PassWallStatus> restart(int generation) {
    final store = ConnectionSettingsStore.instance;
    return store.runRemoteOperation(() async {
      final settings = await _active(generation);
      if (settings.sshPassword.isEmpty) throw StateError(missingPassword);
      await SshService.runText(
        ClashHostValidator.hostOnly(settings.host),
        settings.sshPassword,
        _restartCommand,
        port: settings.sshPort,
        deviceId: settings.deviceId,
        expectedGeneration: generation,
        operationTimeout: const Duration(seconds: 45),
      );
      // PassWall's init script may return before the proxy process is ready.
      var status = await inspect(settings);
      for (var i = 0; i < 4 && status.enabled && !status.running; i++) {
        await Future<void>.delayed(const Duration(seconds: 1));
        status = await inspect(settings);
      }
      return status;
    }, expectedGeneration: generation);
  }

  static const _restartCommand = r'''
[ -x /etc/init.d/passwall ] &&
[ "$(uci -q get 'passwall.@global[0].enabled')" = 1 ] &&
/etc/init.d/passwall restart
''';

  static const _inspectCommand = r'''
[ -x /etc/init.d/passwall ] || exit 1
[ "$(uci -q get 'passwall.@global[0]')" = global ] || exit 1
enabled=0
[ "$(uci -q get 'passwall.@global[0].enabled')" = 1 ] && enabled=1
processes="$(busybox ps w)" || exit 1
running=0
if printf '%s\n' "$processes" | awk '
  /\/tmp\/etc\/passwall\/bin\// &&
  /\/acl\/default\/(global|TCP|UDP)[.( _-]/ { found = 1 }
  END { exit !found }
'; then
  running=1
fi
node="$(uci -q get 'passwall.@global[0].node')"
if [ -z "$node" ]; then
  node="$(uci -q get 'passwall.@global[0].tcp_node')"
fi
case "$node" in
  ''|nil|*[!a-zA-Z0-9_]*) node='' ;;
esac
if [ -n "$node" ]; then
  name="$(uci -q get "passwall.$node.remarks" | tr '\r\n' ' ' | cut -c1-150)"
  core="$(uci -q get "passwall.$node.type" | tr '\r\n' ' ' | cut -c1-40)"
fi
printf 'enabled=%s\nrunning=%s\nnode=%s\ncore=%s\n' "$enabled" "$running" "${name:-$node}" "$core"
''';
}
