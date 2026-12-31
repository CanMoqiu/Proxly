import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../services/clash_host_validator.dart';
import '../../services/connection_settings_store.dart';
import '../../services/router_tool.dart';

typedef _Request = Future<Map<String, dynamic>> Function(
    String method, List<String> path);

class SingBoxProxyAdapter {
  const SingBoxProxyAdapter({this.clientFactory});
  final http.Client Function()? clientFactory;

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
    if (settings.routerTool != RouterTool.singBox ||
        ClashHostValidator.validationError(settings.host) != null) {
      throw StateError('Proxy backend changed');
    }
    final client = clientFactory?.call() ?? http.Client();
    Future<Map<String, dynamic>> send(String method, List<String> path) async {
      store.requireDeviceGeneration(generation);
      final request = http.Request(
        method,
        Uri.http(settings.host).replace(pathSegments: path),
      )..followRedirects = false;
      if (settings.token.isNotEmpty) {
        request.headers['Authorization'] = 'Bearer ${settings.token}';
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

  Future<void> flushDns(int generation) => _change(generation, (request) async {
        await request('POST', ['cache', 'dns', 'flush']);
      });

  Future<void> flushFakeIp(int generation) =>
      _change(generation, (request) async {
        await request('POST', ['cache', 'fakeip', 'flush']);
      });

  Future<void> closeConnections(int generation) =>
      _change(generation, (request) async {
        await request('DELETE', ['connections']);
      });

  Future<void> _checkController(_Request request) async {
    final version = (await request('GET', ['version']))['version'];
    if (version is! String ||
        ProxyCore.fromClashVersion(version, meta: false) != ProxyCore.singBox) {
      throw const FormatException('Expected a sing-box controller');
    }
  }
}
