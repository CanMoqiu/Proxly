import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../services/clash_host_validator.dart';
import '../../services/connection_settings_store.dart';
import '../../services/router_tool.dart';

typedef ProxyGroup = ({String name, String selected, List<String> choices});
typedef ProxyStatus = ({
  List<ProxyGroup> groups,
  String mode,
  List<String> modes,
});

abstract class NativeProxyAdapter {
  const NativeProxyAdapter({this.clientFactory});

  final http.Client Function()? clientFactory;

  RouterTool get tool;

  Future<ProxyStatus> load(int generation) => _session(generation, _read);

  Future<void> select(int generation, String group, String outbound) =>
      _change(generation, (request) async {
        final groups = await _groups(request);
        final current = groups.where((item) => item.name == group).firstOrNull;
        if (current == null || !current.choices.contains(outbound)) {
          throw StateError('Proxy group changed');
        }
        if (current.selected == outbound) return;
        await request('PUT', ['proxies', group], {'name': outbound});
        final verified = await _groups(request);
        if (!verified
            .any((item) => item.name == group && item.selected == outbound)) {
          throw StateError('Proxy selection was not confirmed');
        }
      });

  Future<ProxyStatus> _read(_Request request) async => (
        groups: await _groups(request),
        mode: '',
        modes: const <String>[],
      );

  Future<List<ProxyGroup>> _groups(_Request request) async =>
      parseGroups(await request('GET', ['proxies'], null));

  static List<ProxyGroup> parseGroups(Map<String, dynamic> body) {
    final proxies = body['proxies'];
    if (proxies is! Map<String, dynamic>) {
      throw const FormatException('Invalid proxy list');
    }
    return [
      for (final entry in proxies.entries)
        if (entry.value
            case {
              'type': 'Selector',
              'now': final String selected,
              'all': final List choices,
            })
          (
            name: entry.key,
            selected: selected,
            choices: _uniqueStrings(choices),
          ),
    ];
  }

  static List<String> _uniqueStrings(List values) => {
        for (final item in values.whereType<String>())
          if (item.isNotEmpty) item
      }.toList(growable: false);

  Future<T> _change<T>(int generation, Future<T> Function(_Request) action) =>
      ConnectionSettingsStore.instance.runRemoteOperation(
        () => _session(generation, action),
        expectedGeneration: generation,
      );

  Future<T> _session<T>(
      int generation, Future<T> Function(_Request) action) async {
    final store = ConnectionSettingsStore.instance;
    store.requireDeviceGeneration(generation);
    final settings = await store.load();
    store.requireDeviceGeneration(generation);
    if (settings.routerTool != tool ||
        ClashHostValidator.validationError(settings.host) != null) {
      throw StateError('Proxy backend changed');
    }
    final client = clientFactory?.call() ?? http.Client();
    Future<Map<String, dynamic>> send(
        String method, List<String> path, Map<String, String>? body) async {
      store.requireDeviceGeneration(generation);
      final request = http.Request(
        method,
        Uri.http(settings.host).replace(pathSegments: path),
      )..followRedirects = false;
      if (settings.token.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer ${settings.token}';
      }
      if (body != null) {
        request.headers['Content-Type'] = 'application/json';
        request.body = jsonEncode(body);
      }
      final response =
          await client.send(request).timeout(const Duration(seconds: 5));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError('Proxy API response ${response.statusCode}');
      }
      final bytes = <int>[];
      await for (final chunk
          in response.stream.timeout(const Duration(seconds: 5))) {
        if (bytes.length + chunk.length > 4 * 1024 * 1024) {
          throw const FormatException('Proxy API response too large');
        }
        bytes.addAll(chunk);
      }
      store.requireDeviceGeneration(generation);
      if (bytes.isEmpty && method != 'GET') return const {};
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Invalid proxy API response');
      }
      return decoded;
    }

    try {
      await _checkController(send);
      final result = await action(send);
      store.requireDeviceGeneration(generation);
      return result;
    } finally {
      client.close();
    }
  }

  Future<void> _checkController(_Request request);
}

typedef _Request = Future<Map<String, dynamic>> Function(
    String method, List<String> path, Map<String, String>? body);

class SingBoxProxyAdapter extends NativeProxyAdapter {
  const SingBoxProxyAdapter({super.clientFactory});

  @override
  RouterTool get tool => RouterTool.singBox;

  Future<void> flushDns(int generation) => _change(generation, (request) async {
        await request('POST', ['cache', 'dns', 'flush'], null);
      });

  Future<void> flushFakeIp(int generation) =>
      _change(generation, (request) async {
        await request('POST', ['cache', 'fakeip', 'flush'], null);
      });

  Future<void> closeConnections(int generation) =>
      _change(generation, (request) async {
        await request('DELETE', ['connections'], null);
      });

  @override
  Future<void> _checkController(_Request request) async {
    final version = (await request('GET', ['version'], null))['version'];
    if (version is! String ||
        ProxyCore.fromClashVersion(version, meta: false) != ProxyCore.singBox) {
      throw const FormatException('Expected a sing-box controller');
    }
  }

  @override
  Future<ProxyStatus> _read(_Request request) async {
    final modes = await _readModes(request);
    return (
      groups: await _groups(request),
      mode: modes.mode,
      modes: modes.modes
    );
  }

  Future<void> setMode(int generation, String mode) =>
      _change(generation, (request) async {
        final before = await _readModes(request);
        if (!before.modes.contains(mode)) {
          throw StateError('Mode is unavailable');
        }
        if (before.mode == mode) return;
        await request('PATCH', ['configs'], {'mode': mode});
        if ((await _readModes(request)).mode != mode) {
          throw StateError('Mode change was not confirmed');
        }
      });

  static ({String mode, List<String> modes}) parseModes(
      Map<String, dynamic> data) {
    final advertised = data['mode-list'];
    return (
      mode: data['mode'] is String ? data['mode'] as String : '',
      modes: advertised is List
          ? NativeProxyAdapter._uniqueStrings(advertised)
          : const [],
    );
  }

  Future<({String mode, List<String> modes})> _readModes(
          _Request request) async =>
      parseModes(await request('GET', ['configs'], null));
}

class NikkiProxyAdapter extends NativeProxyAdapter {
  const NikkiProxyAdapter({super.clientFactory});

  @override
  RouterTool get tool => RouterTool.nikki;

  @override
  Future<ProxyStatus> _read(_Request request) async {
    final status = await super._read(request);
    if (status.groups.length < 2) return status;

    try {
      // Mihomo's reserved provider preserves the proxy-groups declaration order.
      final provider =
          await request('GET', ['providers', 'proxies', 'default'], null);
      if (provider['proxies'] case final List proxies) {
        final remaining = {
          for (final group in status.groups) group.name: group
        };
        final groups = [
          for (final proxy in proxies)
            if (proxy case {'name': final String name})
              if (remaining.remove(name) case final group?) group,
          ...remaining.values,
        ];
        return (groups: groups, mode: status.mode, modes: status.modes);
      }
    } catch (_) {
      // Older controllers may not expose the reserved provider.
    }
    return status;
  }

  @override
  Future<void> _checkController(_Request request) async {
    final data = await request('GET', ['version'], null);
    final version = data['version'];
    if (version is! String ||
        version.isEmpty ||
        ProxyCore.fromClashVersion(version, meta: data['meta'] == true) !=
            ProxyCore.mihomo) {
      throw const FormatException('Expected a Nikki Mihomo controller');
    }
  }
}
