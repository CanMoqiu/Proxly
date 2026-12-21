import '../../services/clash_host_validator.dart';
import '../../services/connection_settings_store.dart';
import '../../services/router_tool.dart';
import '../../services/ssh_service.dart';

/// Restart only the standalone OpenWrt package, never a PassWall child.
abstract final class SingBoxService {
  static Future<void> restart(String? password) async {
    final store = ConnectionSettingsStore.instance;
    final generation = store.deviceGeneration;
    final settings = await store.load();
    store.requireDeviceGeneration(generation);
    final secret = password ?? settings.sshPassword;
    if (settings.routerTool != RouterTool.singBox ||
        secret.isEmpty ||
        ClashHostValidator.validationError(settings.host) != null) {
      throw StateError('Invalid sing-box SSH settings');
    }
    final endpoint = ClashHostValidator.parseEndpoint(settings.host);
    if (endpoint == null) throw StateError('Invalid controller endpoint');
    final result = await SshService.runText(
      ClashHostValidator.hostOnly(settings.host),
      secret,
      restartCommand(endpoint.port),
      requireSuccess: true,
      port: settings.sshPort,
      deviceId: settings.deviceId,
      expectedGeneration: generation,
      operationTimeout: const Duration(seconds: 45),
    );
    if (result.trim() != 'restarted') {
      throw StateError('OpenWrt sing-box restart unconfirmed');
    }
  }

  // Only a unique procd instance owning the selected TCP port can be restarted.
  static String restartCommand(int port) {
    RangeError.checkValueInInterval(port, 1, 65535);
    return 'port=$port\n'
        r'''
[ -x /etc/init.d/sing-box ] || exit 1
case "$(uci -q get sing-box.main.enabled)" in
  1|true|on|yes) ;;
  *) exit 1 ;;
esac
controller_pid() {
  service="$(ubus call service list '{"name":"sing-box"}')" || return 1
  pid="$(printf '%s\n' "$service" | jsonfilter -e '@["sing-box"].instances.*.pid')" || return 1
  case "$pid" in ''|0|*[!0-9]*) return 1 ;; esac
  sockets="$(busybox netstat -lntp)" || return 1
  printf '%s\n' "$sockets" | awk -v port="$port" -v pid="$pid" '
    $1 ~ /^tcp/ && $4 ~ (":" port "$") && $6 == "LISTEN" {
      if (index($7, pid "/") != 1) bad=1
      found=1
    }
    END { exit (!found || bad) }
  ' || return 1
  echo "$pid"
}
before="$(controller_pid)" || exit 1
/etc/init.d/sing-box restart >/dev/null || exit 1
for i in 1 2 3 4 5 6 7 8 9 10; do
  if after="$(controller_pid)" && [ "$after" != "$before" ]; then
    echo restarted
    exit 0
  fi
  sleep 1
done
exit 1
''';
  }
}
