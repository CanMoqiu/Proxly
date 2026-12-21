import '../../services/clash_host_validator.dart';
import '../../services/connection_settings_store.dart';
import '../../services/router_tool.dart';
import '../../services/ssh_service.dart';
import 'runtime_log.dart';

class PassWallStatus {
  const PassWallStatus({
    required this.enabled,
    required this.running,
    this.known = true,
    required this.node,
    required this.core,
  });

  final bool enabled, running, known;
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
        !const {'0', '1', 'unknown'}.contains(running)) {
      throw const FormatException('Invalid PassWall status');
    }
    return PassWallStatus(
      enabled: enabled == '1',
      running: running == '1',
      known: running != 'unknown',
      node: _optional(fields['node']),
      core: _optional(fields['core']),
    );
  }

  static String? _optional(String? value) =>
      value == null || value.isEmpty ? null : value;
}

enum PassWallAction { start, stop, restart }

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

  Future<PassWallStatus> operate(int generation, PassWallAction action,
      {bool clearRuntimeLog = false}) {
    final store = ConnectionSettingsStore.instance;
    return store.runRemoteOperation(() async {
      final settings = await _active(generation);
      if (settings.sshPassword.isEmpty) throw StateError(missingPassword);
      final output = await SshService.runText(
        ClashHostValidator.hostOnly(settings.host),
        settings.sshPassword,
        command(action, clearRuntimeLog: clearRuntimeLog),
        requireSuccess: true,
        port: settings.sshPort,
        deviceId: settings.deviceId,
        expectedGeneration: generation,
        operationTimeout: const Duration(seconds: 60),
      );
      return verify(action, output);
    }, expectedGeneration: generation);
  }

  static PassWallStatus verify(PassWallAction action, String output) {
    final status = PassWallStatus.parse(output);
    if (!status.known ||
        !status.enabled ||
        !output.startsWith('confirmed=1\n') ||
        status.running != (action != PassWallAction.stop)) {
      throw StateError('Unconfirmed PassWall operation');
    }
    return status;
  }

  // The init script may exit successfully on lock contention. Require a new
  // default proxy PID for restart, and never repeat the service command.
  static String command(PassWallAction action,
          {bool clearRuntimeLog = false}) =>
      '''
$_probe
action=${action.name}
'''
      r'''
[ "$enabled" = 1 ] || exit 1
before="$(default_pid)" || exit 1
[ "$before" != unknown ] || exit 1
case "$action" in
  start) [ -z "$before" ] && [ -n "$node" ] || exit 1 ;;
  stop|restart) [ -n "$before" ] || exit 1 ;;
esac
'''
      "${clearRuntimeLog && action == PassWallAction.restart ? RuntimeLog.cleanup(RouterTool.passWall) : ''}"
      r'''
/etc/init.d/passwall "$action" >/dev/null || exit 1
for i in 1 2 3 4 5 6 7 8; do
  after="$(default_pid)" || exit 1
  [ "$after" != unknown ] || exit 1
  if [ "$action" = stop ]; then
    [ -z "$after" ] && break
  elif [ -n "$after" ] && [ "$before" != "$after" ]; then
    break
  fi
  sleep 1
done
if [ "$action" = stop ]; then
  [ -z "$after" ] || exit 1
else
  [ -n "$after" ] && [ "$before" != "$after" ] || exit 1
fi
echo confirmed=1
'''
      '$_inspectCommand';

  static const _probe = r'''
[ -x /etc/init.d/passwall ] || exit 1
[ "$(uci -q get 'passwall.@global[0]')" = global ] || exit 1
enabled=0
[ "$(uci -q get 'passwall.@global[0].enabled')" = 1 ] && enabled=1
node="$(uci -q get 'passwall.@global[0].node')"
if [ -z "$node" ]; then
  node="$(uci -q get 'passwall.@global[0].tcp_node')"
fi
case "$node" in
  ''|nil|*[!a-zA-Z0-9_]*) node='' ;;
esac
default_pid() {
  processes="$(busybox ps ww 2>/dev/null)" || processes="$(busybox ps w)" || return 1
  printf '%s\n' "$processes" | awk '
    $1 ~ /^[0-9]+$/ && /\/tmp\/etc\/passwall\// {
      if (/\/passwall\/bin\// && /\/acl\/default\/(global|TCP|UDP)[.( _-]/) {
        print $1
        found=1
        exit
      }
      other=1
    }
    END { if (!found && other) print "unknown" }
  '
}
''';

  static const _inspectCommand = _probe +
      r'''
pid="$(default_pid)" || exit 1
running=0
[ -n "$pid" ] && running=1
if [ "$pid" = unknown ] || { [ "$enabled" = 1 ] && [ -z "$node" ] && [ "$running" = 0 ]; }; then
  running=unknown
fi
if [ -n "$node" ]; then
  name="$(uci -q get "passwall.$node.remarks" | tr '\r\n' ' ' | cut -c1-150)"
  core="$(uci -q get "passwall.$node.type" | tr '\r\n' ' ' | cut -c1-40)"
fi
printf 'enabled=%s\nrunning=%s\nnode=%s\ncore=%s\n' "$enabled" "$running" "${name:-$node}" "$core"
''';
}
