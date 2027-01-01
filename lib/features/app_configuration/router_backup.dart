import 'dart:typed_data';

import '../../services/clash_host_validator.dart';
import '../../services/connection_settings_store.dart';
import '../../services/ssh_service.dart';
import '../../services/ssh_host_trust_service.dart';
import 'app_configuration.dart';

class MissingRouterBackup implements Exception {}

class MissingRouterPassword implements Exception {}

class RouterBackup {
  static const path = '/etc/proxly/configuration.json';
  static const _read = '''
set -e
[ ! -L /etc/proxly ] && [ ! -L $path ] || exit 1
[ -f $path ] || exit 44
head -c ${AppConfiguration.maxBytes + 1} $path
''';

  // Keep the old backup until the complete replacement is on the same filesystem.
  static String _write(int size) => '''
set -e
umask 077
[ ! -L /etc/proxly ] && [ ! -L $path ] && [ ! -d $path ] || exit 1
mkdir -p /etc/proxly
tmp=\$(mktemp /etc/proxly/.backup.XXXXXX)
trap 'rm -f "\$tmp"' EXIT
cat > "\$tmp"
[ "\$(wc -c < "\$tmp")" -eq $size ] || exit 1
mv -f "\$tmp" $path
''';

  static Future<Uint8List> readBounded(Stream<List<int>> stream) async {
    final result = BytesBuilder(copy: false);
    await for (final bytes in stream) {
      if (result.length + bytes.length > AppConfiguration.maxBytes) {
        throw const FormatException('Backup too large');
      }
      result.add(bytes);
    }
    return result.takeBytes();
  }

  static Future<ConnectionSettings> _activeRouter(int generation) async {
    final store = ConnectionSettingsStore.instance;
    store.requireDeviceGeneration(generation);
    if (store.activeDevice == null || store.isDemo) {
      throw StateError('No router');
    }
    final device = await store.load();
    if (device.sshPassword.isEmpty) throw MissingRouterPassword();
    store.requireDeviceGeneration(generation);
    return device;
  }

  static Future<void> upload(int generation, Uint8List bytes) async {
    if (bytes.length > AppConfiguration.maxBytes) {
      throw const FormatException('Backup too large');
    }
    await _transfer(generation, await _activeRouter(generation), upload: bytes);
  }

  static Future<AppConfiguration> download(int generation) async {
    final bytes = await _transfer(generation, await _activeRouter(generation));
    ConnectionSettingsStore.instance.requireDeviceGeneration(generation);
    return AppConfiguration.decode(bytes);
  }

  static Future<AppConfiguration?> readDuringSetup(
      ConnectionSettings device) async {
    if (device.sshPassword.isEmpty) return null;
    try {
      final bytes = await _transfer(
          ConnectionSettingsStore.instance.deviceGeneration, device,
          silent: true);
      return AppConfiguration.decode(bytes);
    } on MissingRouterBackup {
      return null;
    }
  }

  static Future<Uint8List> _transfer(
      int generation, ConnectionSettings settings,
      {Uint8List? upload, bool silent = false}) {
    final store = ConnectionSettingsStore.instance;
    return store.runRemoteOperation(() async {
      final host = ClashHostValidator.parseEndpoint(settings.host)!.hostname;
      return SshService.withClient(host, settings.sshPassword, (client) async {
        final session = await client
            .execute(upload == null ? _read : _write(upload.length));
        final output = readBounded(session.stdout);
        if (upload != null) session.write(upload);
        await Future.wait<void>([
          output.then<void>((_) {}),
          session.stderr.drain<void>(),
          session.stdin.close().then<void>((_) {}),
          session.done,
        ], eagerError: true);
        if (upload == null && session.exitCode == 44) {
          throw MissingRouterBackup();
        }
        if (session.exitCode != 0 || session.exitSignal != null) {
          throw StateError('Router backup transfer failed');
        }
        return output;
      },
          onVerifyHostKey: silent
              ? (type, fingerprint) => SshHostTrustService.instance.verify(
                  host, settings.sshPort, type, fingerprint,
                  deviceId: settings.deviceId,
                  expectedGeneration: generation,
                  allowPrompt: false)
              : null,
          port: settings.sshPort,
          deviceId: settings.deviceId,
          expectedGeneration: generation,
          operationTimeout: const Duration(seconds: 30));
    }, expectedGeneration: generation);
  }
}
