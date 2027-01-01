import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../l10n/app_locale.dart';
import 'clash_host_validator.dart';
import 'connection_settings_store.dart';
import 'controller_connection_state.dart';
import 'router_tool.dart';

class ClashConfig {
  final String host;
  final String token;

  const ClashConfig({required this.host, required this.token});

  Map<String, String> get headers => {
        'Content-Type': 'application/json',
        if (token.isNotEmpty) 'Authorization': 'Bearer $token',
      };
}

enum ClashControllerFailureKind {
  notConfigured,
  unauthorized,
  badRequest,
  rejected,
  timeout,
  unreachable,
}

class ClashControllerException implements Exception {
  final ClashControllerFailureKind kind;
  final int? statusCode;
  final String? detail;

  const ClashControllerException(
    this.kind, {
    this.statusCode,
    this.detail,
  });

  @override
  String toString() {
    final status = statusCode == null ? '' : ' HTTP $statusCode';
    final suffix = detail == null ? '' : ': $detail';
    return 'ClashControllerException($kind$status)$suffix';
  }
}

enum ProviderTrafficLevel { healthy, warning, critical }

class ProviderTraffic {
  final String name;
  final int used;
  final int total;
  final int? expire;

  static ProviderTraffic? fromProvider(String name, Object? data) {
    if (data is! Map || data['subscriptionInfo'] is! Map) return null;
    final traffic = data['subscriptionInfo'] as Map;
    return ProviderTraffic(
      name: name,
      used: _readTrafficBytes(traffic['Upload'] ?? traffic['upload']) +
          _readTrafficBytes(traffic['Download'] ?? traffic['download']),
      total: _readTrafficBytes(traffic['Total'] ?? traffic['total']),
      expire: _readOptionalInt(traffic['Expire'] ?? traffic['expire']),
    );
  }

  const ProviderTraffic({
    required this.name,
    required this.used,
    required this.total,
    this.expire,
  });

  static int _readTrafficBytes(dynamic value) {
    if (value is num) {
      return value.isFinite && value > 0 ? value.toInt() : 0;
    }
    if (value is String) {
      final parsed = num.tryParse(value.trim());
      return parsed != null && parsed.isFinite && parsed > 0
          ? parsed.toInt()
          : 0;
    }
    return 0;
  }

  static int? _readOptionalInt(dynamic value) {
    if (value == null) return null;
    if (value is num) {
      return value.isFinite && value >= 0 ? value.toInt() : null;
    }
    if (value is String) {
      final parsed = num.tryParse(value.trim());
      return parsed != null && parsed.isFinite && parsed >= 0
          ? parsed.toInt()
          : null;
    }
    return null;
  }

  bool get isUnlimited => total <= 0 && expire == 0;

  int get remaining => total > 0 ? (total - used).clamp(0, total).toInt() : 0;

  double get remainingPercentage =>
      isUnlimited ? 1 : (total > 0 ? remaining / total : 0);

  ProviderTrafficLevel get remainingLevel {
    if (isUnlimited) return ProviderTrafficLevel.healthy;
    return switch (remainingPercentage) {
      > 0.5 => ProviderTrafficLevel.healthy,
      > 0.2 => ProviderTrafficLevel.warning,
      _ => ProviderTrafficLevel.critical,
    };
  }

  @Deprecated('Use remainingPercentage for the shrinking quota bar')
  double get percentage => total > 0 ? used / total : 0;
}

class ConnectionEntry {
  final String id;
  final String sourceIp;
  final String sourcePort;
  final String host;
  final String sniffHost;
  final String destinationIp;
  final String destinationPort;
  final String geoip;
  final String remoteDestination;
  final String network;
  final String type;
  final String chain;
  final List<String> chainList;
  final List<String> providerChains;
  final String rule;
  final String inboundName;
  final String inboundIp;
  final String inboundPort;
  final String process;
  final String dnsMode;
  final DateTime startTime;
  final int upload;
  final int download;
  final int apiUpSpeed;
  final int apiDownSpeed;
  final Map<String, dynamic> raw;

  String get inboundUser {
    final metadata = raw['metadata'];
    final value = metadata is Map ? metadata['inboundUser'] : null;
    if (value is String && value.isNotEmpty) return value;
    return inboundName.isNotEmpty ? inboundName : inboundPort;
  }

  const ConnectionEntry({
    required this.id,
    required this.sourceIp,
    required this.sourcePort,
    required this.host,
    required this.sniffHost,
    required this.destinationIp,
    required this.destinationPort,
    this.geoip = '',
    required this.remoteDestination,
    required this.network,
    required this.type,
    required this.chain,
    required this.chainList,
    required this.providerChains,
    required this.rule,
    required this.inboundName,
    required this.inboundIp,
    required this.inboundPort,
    required this.process,
    required this.dnsMode,
    required this.startTime,
    required this.upload,
    required this.download,
    required this.apiUpSpeed,
    required this.apiDownSpeed,
    this.raw = const {},
  });
}

typedef ClashRule = ({
  int position,
  String type,
  String payload,
  String policy,
  int? size,
  bool disabled
});

typedef ClashRuleProvider = ({
  String name,
  String behavior,
  String vehicle,
  int? count,
  DateTime? updatedAt,
});

class ClashService {
  static ClashService? _instance;
  static ClashService get instance => _instance ??= ClashService._();
  ClashService._()
      : _client = http.Client(),
        _settingsLoader = ConnectionSettingsStore.instance.load,
        _preserveInjectedConfig = false;

  ClashService.forTesting({
    required ClashConfig config,
    required http.Client client,
    Future<ConnectionSettings> Function()? settingsLoader,
    bool preserveInjectedConfig = true,
  })  : _config = config,
        _client = client,
        _settingsLoader =
            settingsLoader ?? ConnectionSettingsStore.instance.load,
        _preserveInjectedConfig = preserveInjectedConfig;

  ClashConfig? _config;
  final http.Client _client;
  final Future<ConnectionSettings> Function() _settingsLoader;
  final bool _preserveInjectedConfig;

  Future<void> loadConfig() async {
    final store = ConnectionSettingsStore.instance;
    final generation = store.deviceGeneration;
    final settings = await _settingsLoader();
    if (identical(this, _instance)) store.requireDeviceGeneration(generation);
    final host = ClashHostValidator.normalizeAddress(
      settings.host,
    );
    final token = settings.token;
    _config = settings.routerTool.supportsClashApi &&
            host.isNotEmpty &&
            ClashHostValidator.validationError(host) == null
        ? ClashConfig(host: host, token: token)
        : null;
  }

  Future<void> ensureConfigLoaded() async {
    if (_preserveInjectedConfig) return;
    await loadConfig();
  }

  bool get isConfigured =>
      _config != null ||
      (identical(this, _instance) &&
          (ConnectionSettingsStore
                  .instance.activeDevice?.routerTool.supportsClashApi ??
              false));

  Future<T> _remote<T>(Future<T> Function() action) =>
      identical(this, _instance)
          ? ConnectionSettingsStore.instance.runRemoteOperation(action)
          : action();

  Future<WebSocket> openLogs() async {
    final store = ConnectionSettingsStore.instance;
    final generation = store.deviceGeneration;
    await ensureConfigLoaded();
    final config = _config;
    if (config == null || store.isDemo) {
      throw StateError('Controller logs unavailable');
    }
    final socket = await WebSocket.connect(
      Uri.parse('ws://${config.host}/logs')
          .replace(queryParameters: {'level': 'debug'}).toString(),
      headers: config.headers,
    );
    if (generation != store.deviceGeneration) {
      await socket.close();
      throw StateError('Controller changed');
    }
    return socket;
  }

  Future<void> flushDnsCache() =>
      _flushCache('/cache/dns/flush', '当前 Clash 内核不支持清理 DNS 缓存');

  Future<void> flushFakeIpCache() =>
      _flushCache('/cache/fakeip/flush', '当前内核不支持清空 Fake IP 缓存');

  Future<void> _flushCache(String path, String unsupportedMessage) =>
      _remote(() async {
        if (identical(this, _instance)) await ensureConfigLoaded();
        if (_config == null) throw Exception(tr('未配置 Clash 地址'));
        final uri = Uri.parse('http://${_config!.host}$path');
        final response = await _sendControllerRequest(
          'POST',
          uri,
          _config!.headers,
          timeout: const Duration(seconds: 5),
        );
        if (response.statusCode >= 200 && response.statusCode < 300) return;
        if (response.statusCode == 401 || response.statusCode == 403) {
          throw Exception(tr('Token 错误'));
        }
        if (response.statusCode == 404 || response.statusCode == 405) {
          throw Exception(tr(unsupportedMessage));
        }
        throw Exception(tr('请求失败 ${response.statusCode}'));
      });

  Future<Map<String, dynamic>> proxyCatalog() =>
      _get('/proxies', (data) => data['proxies'] as Map<String, dynamic>);

  Future<Map<String, dynamic>> proxyProviders() => _get('/providers/proxies',
      (data) => data['providers'] as Map<String, dynamic>);

  String _panelSegment(String value) {
    if (value.isEmpty || value == '.' || value == '..') {
      throw const FormatException('Invalid controller resource');
    }
    return Uri.encodeComponent(value);
  }

  Future<Map<String, dynamic>> testProxyDelay(String name,
      {bool group = false,
      bool batch = false,
      String? provider,
      bool direct = false}) {
    final resource = _panelSegment(name);
    final path = provider != null
        ? '/providers/proxies/${_panelSegment(provider)}/$resource/healthcheck'
        : '/${group ? 'group' : 'proxies'}/$resource/delay';
    final url = Uri.encodeQueryComponent(direct
        ? 'https://connectivitycheck.platform.hicloud.com/generate_204'
        : 'https://www.gstatic.com/generate_204');
    final timeout = batch ? 2000 : 5000;
    return _getParsed('$path?timeout=$timeout&url=$url',
        (response) => jsonDecode(response.body) as Map<String, dynamic>,
        timeout: Duration(milliseconds: timeout + 3000));
  }

  Future<void> selectProxy(String group, String node) =>
      _putPanelResource('/proxies/${_panelSegment(group)}', {'name': node});

  Future<void> updateProxyProvider(String name) =>
      _putPanelResource('/providers/proxies/${_panelSegment(name)}', null);

  Future<void> updateRuleProvider(String name) =>
      _putPanelResource('/providers/rules/${_panelSegment(name)}', null);

  Future<void> _putPanelResource(String path, Map<String, String>? data) {
    final store = ConnectionSettingsStore.instance;
    final generation = store.deviceGeneration;
    return _remote(() async {
      await ensureConfigLoaded();
      if (generation != store.deviceGeneration) {
        throw StateError('Controller changed');
      }
      final config = _requireControllerConfig();
      final response = await _sendControllerRequest(
          'PUT', Uri.parse('http://${config.host}$path'), config.headers,
          body: data == null ? null : jsonEncode(data),
          timeout: const Duration(seconds: 20));
      _ensureControllerSuccess(response);
    });
  }

  Future<String> getProxyMode() async {
    final data = await _get('/configs', (value) => value);
    final mode = (data['mode'] as String? ?? '').toLowerCase();
    if (!const {'rule', 'global', 'direct'}.contains(mode)) {
      throw Exception(tr('Clash 返回了不支持的代理模式'));
    }
    return mode;
  }

  Future<void> setProxyMode(String mode) async {
    final normalized = mode.toLowerCase();
    if (!const {'rule', 'global', 'direct'}.contains(normalized)) {
      throw ArgumentError.value(mode, 'mode', 'Unsupported proxy mode');
    }
    await _updateConfig({'mode': normalized});
  }

  Future<void> reloadConfig(String remotePath) async {
    final normalized = remotePath.trim().replaceAll('\\', '/');
    if (!normalized.startsWith('/etc/openclash/') ||
        normalized.contains('\u0000') ||
        normalized.split('/').contains('..')) {
      throw ArgumentError.value(
        remotePath,
        'remotePath',
        'Invalid OpenClash runtime configuration path',
      );
    }
    await _reloadConfig({'path': normalized});
  }

  Future<void> _updateConfig(Map<String, dynamic> body) => _remote(() async {
        await ensureConfigLoaded();
        final config = _requireControllerConfig();
        final uri = Uri.parse('http://${config.host}/configs');
        final response = await _sendControllerRequest(
          'PATCH',
          uri,
          config.headers,
          body: jsonEncode(body),
        );
        _ensureControllerSuccess(response);
      });

  Future<void> _reloadConfig(Map<String, dynamic> body) => _remote(() async {
        await ensureConfigLoaded();
        final config = _requireControllerConfig();
        final uri = Uri.parse('http://${config.host}/configs').replace(
          queryParameters: const {'force': 'true'},
        );
        final response = await _sendControllerRequest(
          'PUT',
          uri,
          config.headers,
          body: jsonEncode(body),
        );
        _ensureControllerSuccess(response);
      });

  Future<List<ClashRule>> rules() => _getParsed('/rules', (response) {
        final bytes = response.bodyBytes;
        return bytes.length >= 64 * 1024
            ? compute(_parseRules, bytes, debugLabel: 'controller-rules')
            : _parseRules(bytes);
      });

  static List<ClashRule> _parseRules(List<int> bytes) {
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map || decoded['rules'] is! List) {
      throw const FormatException('Invalid rules response');
    }
    return [
      for (final (index, row) in (decoded['rules'] as List).indexed)
        if (row case {'type': final String type})
          (
            position: index + 1,
            type: type,
            payload: _ruleString(row['payload']),
            policy: _rulePolicy(_ruleString(row['proxy'])),
            size: row['size'] is int ? row['size'] as int : null,
            disabled: row['extra'] is Map
                ? row['extra']['disabled'] == true
                : row['disabled'] == true,
          ),
    ];
  }

  Future<List<ClashRuleProvider>> ruleProviders() =>
      _get('/providers/rules', (data) {
        final providers = data['providers'];
        if (providers is! Map) {
          throw const FormatException('Invalid rule providers response');
        }
        return [
          for (final entry in providers.entries)
            if (entry.key is String && entry.value is Map)
              (
                name: entry.key as String,
                behavior: _ruleString(entry.value['behavior']),
                vehicle: _ruleString(entry.value['vehicleType']),
                count: entry.value['ruleCount'] is int
                    ? entry.value['ruleCount'] as int
                    : null,
                updatedAt:
                    DateTime.tryParse(_ruleString(entry.value['updatedAt'])),
              ),
        ];
      });

  static String _ruleString(Object? value) => value is String ? value : '';

  static String _rulePolicy(String value) =>
      value.startsWith('route(') && value.endsWith(')')
          ? value.substring(6, value.length - 1)
          : value;

  Future<T> _get<T>(String path, T Function(Map<String, dynamic>) parser) =>
      _getParsed(path, (response) => parser(jsonDecode(response.body)));

  Future<T> _getParsed<T>(
      String path, FutureOr<T> Function(http.Response) parser,
      {Duration timeout = const Duration(seconds: 5)}) async {
    await ensureConfigLoaded();
    final config = _requireControllerConfig();
    final uri = Uri.parse('http://${config.host}$path');
    final store = ConnectionSettingsStore.instance;
    final generation = store.deviceGeneration;
    final response = await _sendControllerRequest(
      'GET',
      uri,
      config.headers,
      timeout: timeout,
    );
    if (response.statusCode != 200) _throwControllerResponse(response);
    final result = await parser(response);
    if (identical(this, _instance)) store.requireDeviceGeneration(generation);
    return result;
  }

  ClashConfig _requireControllerConfig() {
    final config = _config;
    if (config != null) return config;
    throw const ClashControllerException(
      ClashControllerFailureKind.notConfigured,
    );
  }

  Future<http.Response> _sendControllerRequest(
    String method,
    Uri uri,
    Map<String, String> headers, {
    String? body,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final connection =
        identical(this, _instance) ? ControllerConnectionState.instance : null;
    final observation = connection?.observe();
    final store = ConnectionSettingsStore.instance;
    final generation = store.deviceGeneration;
    try {
      final abort = Completer<void>();
      final request =
          http.AbortableRequest(method, uri, abortTrigger: abort.future)
            ..followRedirects = false
            ..headers.addAll(headers);
      if (body != null) request.body = body;
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout, onTimeout: () {
        abort.complete();
        throw TimeoutException('Controller request timed out');
      });
      if (connection != null) store.requireDeviceGeneration(generation);
      if (observation != null) {
        connection!.reportStatus(observation, response.statusCode);
      }
      return response;
    } on TimeoutException {
      if (observation != null) connection!.reportOffline(observation);
      throw const ClashControllerException(
        ClashControllerFailureKind.timeout,
      );
    } on http.ClientException catch (error) {
      if (observation != null) connection!.reportOffline(observation);
      throw ClashControllerException(
        ClashControllerFailureKind.unreachable,
        detail: _sanitizeControllerDetail(error.message),
      );
    } on SocketException catch (error) {
      if (observation != null) connection!.reportOffline(observation);
      throw ClashControllerException(
        ClashControllerFailureKind.unreachable,
        detail: _sanitizeControllerDetail(error.message),
      );
    }
  }

  void _ensureControllerSuccess(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) return;
    _throwControllerResponse(response);
  }

  Never _throwControllerResponse(http.Response response) {
    final kind = switch (response.statusCode) {
      400 => ClashControllerFailureKind.badRequest,
      401 => ClashControllerFailureKind.unauthorized,
      _ => ClashControllerFailureKind.rejected,
    };
    throw ClashControllerException(
      kind,
      statusCode: response.statusCode,
      detail: _responseDetail(response),
    );
  }

  String? _responseDetail(http.Response response) {
    var detail = response.body.trim();
    if (detail.isNotEmpty) {
      try {
        final decoded = jsonDecode(detail);
        if (decoded is Map && decoded['message'] is String) {
          detail = decoded['message'] as String;
        }
      } catch (_) {
        // Plain-text controller responses are useful as-is.
      }
    }
    return _sanitizeControllerDetail(detail);
  }

  String? _sanitizeControllerDetail(String raw) {
    var detail = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (detail.isEmpty) return null;
    final token = _config?.token ?? '';
    if (token.isNotEmpty) {
      detail = detail.replaceAll(token, '[redacted]');
    }
    detail = detail.replaceAll(
      RegExp(r'Bearer\s+\S+', caseSensitive: false),
      'Bearer [redacted]',
    );
    const maxLength = 240;
    if (detail.length > maxLength) {
      detail = '${detail.substring(0, maxLength)}...';
    }
    return detail;
  }

  Future<Map<String, dynamic>> getTrafficSnapshot(
      {bool includeConnections = true}) {
    return _getParsed('/connections', (response) {
      // Large connection lists can make a single poll miss a rendering frame.
      if (response.bodyBytes.length >= 64 * 1024) {
        return compute(
          _decodeTrafficSnapshot,
          (
            bytes: response.bodyBytes,
            contentType: response.headers['content-type'],
            includeConnections: includeConnections,
          ),
          debugLabel: 'Proxly connection snapshot',
        );
      }
      return _parseTrafficSnapshot(jsonDecode(response.body),
          includeConnections: includeConnections);
    });
  }

  static Map<String, dynamic> _decodeTrafficSnapshot(
      ({Uint8List bytes, String? contentType, bool includeConnections}) data) {
    final response = http.Response.bytes(data.bytes, 200, headers: {
      if (data.contentType case final contentType?) 'content-type': contentType,
    });
    final body = response.body;
    if (!data.includeConnections) {
      final summary = _summaryOnly(body);
      if (summary != null) return summary;
    }
    return _parseTrafficSnapshot(jsonDecode(body),
        includeConnections: data.includeConnections);
  }

  // A standard controller returns a flat envelope with a single details
  // array. Count its objects without allocating a map for every connection.
  // Unknown envelope shapes go through the full decoder.
  static Map<String, dynamic>? _summaryOnly(String body) {
    final match = RegExp(
            r'^\s*\{\s*(?:"[a-zA-Z]+"\s*:\s*\d+\s*,\s*)*"connections"\s*:\s*\[')
        .firstMatch(body);
    if (match == null) return null;
    var depth = 0, count = 0, quoted = false, expectObject = true;
    for (var i = match.end; i < body.length; i++) {
      final c = body.codeUnitAt(i);
      if (quoted) {
        if (c == 92) {
          i++;
        } else if (c == 34) {
          quoted = false;
        }
        continue;
      }
      if (depth > 0) {
        if (c == 34) {
          quoted = true;
        }
        if (c == 123) {
          depth++;
        }
        if (c == 125) {
          depth--;
        }
        continue;
      }
      if (c == 32 || c == 9 || c == 10 || c == 13) continue;
      if (c == 123 && expectObject) {
        depth++;
        count++;
        expectObject = false;
        continue;
      }
      if (c == 44 && !expectObject) {
        expectObject = true;
        continue;
      }
      if (c != 93 || (count > 0 && expectObject)) return null;
      final envelope =
          jsonDecode(body.substring(0, match.end) + body.substring(i));
      return {
        ..._parseTrafficSnapshot(envelope, includeConnections: false),
        'count': count
      };
    }
    return null;
  }

  static String _text(Object? value) => value is String ? value : '';
  static int _bytes(Object? value) =>
      value is int ? value : int.tryParse('$value') ?? 0;

  static Map<String, dynamic> _parseTrafficSnapshot(Map<String, dynamic> data,
      {required bool includeConnections}) {
    final conns = data['connections'] as List? ?? [];
    final totals = {
      'downloadTotal': _bytes(data['downloadTotal']),
      'uploadTotal': _bytes(data['uploadTotal']),
      'count': conns.length,
    };
    if (!includeConnections) return totals;
    return {
      ...totals,
      'connections': conns.whereType<Map<String, dynamic>>().map((c) {
        final meta = c['metadata'] is Map ? c['metadata'] as Map : const {};
        final address = _text(meta['destinationIP']);
        final port = (meta['destinationPort'] ?? '').toString();
        final domain = _text(meta['host']);
        final host = domain.isNotEmpty
            ? domain
            : address.isEmpty
                ? '—'
                : port.isEmpty
                    ? address
                    : address.contains(':') && !address.startsWith('[')
                        ? '[$address]:$port'
                        : '$address:$port';
        final network =
            (meta['network'] is String ? meta['network'] as String : 'tcp')
                .toUpperCase();
        final chains = (c['chains'] is List ? c['chains'] as List : const [])
            .whereType<String>()
            .toList();
        final chainStr = chains.length > 1
            ? chains.reversed.join(' → ')
            : chains.isNotEmpty
                ? chains.first
                : 'DIRECT';
        final rule = _text(c['rule']);
        final rulePayload = _text(c['rulePayload']);
        final ruleDisplay = rule.isNotEmpty && rulePayload.isNotEmpty
            ? '$rule: $rulePayload'
            : rule;
        final id = _text(c['id']);
        final sourceIp = _text(meta['sourceIP']);
        final sourcePort = (meta['sourcePort'] ?? '').toString();
        final destinationIp = _text(meta['destinationIP']);
        final destinationPort = (meta['destinationPort'] ?? '').toString();
        final remoteDestination = _text(meta['remoteDestination']);
        final sniffHost = _text(meta['sniffHost']);
        final type = _text(meta['type']);
        final inboundName = _text(meta['inboundName']);
        final inboundIp = _text(meta['inboundIP']);
        final inboundPort = (meta['inboundPort'] ?? '').toString();
        final process = _text(meta['process']);
        final dnsMode = _text(meta['dnsMode']);
        final chainList = chains.isEmpty
            ? ['DIRECT']
            : chains.length == 1
                ? chains.toList()
                : chains.reversed.toList();
        final providerChains = (c['providerChains'] is List
                ? c['providerChains'] as List
                : const [])
            .map((e) => e?.toString() ?? '')
            .toList();
        final startStr = _text(c['start']);
        final startTime = startStr.isNotEmpty
            ? DateTime.tryParse(startStr) ?? DateTime.now()
            : DateTime.now();
        final upload = _bytes(c['upload']);
        final download = _bytes(c['download']);
        final apiUpSpeed = _bytes(c['uploadSpeed']);
        final apiDownSpeed = _bytes(c['downloadSpeed']);
        return ConnectionEntry(
          id: id,
          sourceIp: sourceIp,
          sourcePort: sourcePort,
          host: host,
          sniffHost: sniffHost,
          destinationIp: destinationIp,
          destinationPort: destinationPort,
          geoip: [
            if (meta['destinationGeoIP'] case final List countries)
              ...countries.whereType<String>()
            else if (meta['destinationGeoIP'] case final String country)
              country,
            if (meta['destinationIPASN'] case final String asn) asn,
          ].where((part) => part.trim().isNotEmpty).join(' · '),
          remoteDestination: remoteDestination,
          network: network,
          type: type,
          chain: chainStr,
          chainList: chainList,
          providerChains: providerChains,
          rule: ruleDisplay,
          inboundName: inboundName,
          inboundIp: inboundIp,
          inboundPort: inboundPort,
          process: process,
          dnsMode: dnsMode,
          startTime: startTime,
          upload: upload,
          download: download,
          apiUpSpeed: apiUpSpeed,
          apiDownSpeed: apiDownSpeed,
          raw: Map<String, dynamic>.unmodifiable(c),
        );
      }).toList(),
    };
  }

  Future<void> closeConnection(String id) => _remote(() async {
        await ensureConfigLoaded();
        final config = _requireControllerConfig();
        final uri =
            Uri.parse('http://${config.host}/connections/${_panelSegment(id)}');
        final response = await _sendControllerRequest(
          'DELETE',
          uri,
          config.headers,
          timeout: const Duration(seconds: 5),
        );
        _ensureControllerSuccess(response);
      });

  Future<void> closeAllConnections() => _remote(() async {
        if (identical(this, _instance)) await ensureConfigLoaded();
        if (_config == null) throw Exception(tr('未配置 Clash 地址'));
        final uri = Uri.parse('http://${_config!.host}/connections');
        final response = await _sendControllerRequest(
          'DELETE',
          uri,
          _config!.headers,
          timeout: const Duration(seconds: 5),
        );
        if (response.statusCode >= 200 && response.statusCode < 300) return;
        if (response.statusCode == 401) {
          throw Exception(tr('Token 错误'));
        }
        if (response.statusCode == 404) {
          throw Exception(tr('当前 Clash 内核不支持关闭所有连接'));
        }
        throw Exception(tr('请求失败 ${response.statusCode}'));
      });

  Future<Map<String, String>> getVersionInfo() async {
    final data = await _get('/version', (d) => d);
    final coreVersion = (data['version'] as String?) ?? '--';
    // Some customized cores expose these OpenClash-specific fields.
    final openclashVersion = data['openclash_version'] as String? ??
        data['clash_version'] as String?;
    final isMeta = data['meta'] as bool? ?? false;
    final isSingBox = ProxyCore.fromClashVersion(coreVersion, meta: isMeta) ==
        ProxyCore.singBox;
    final clashLabel = openclashVersion ??
        (isSingBox
            ? 'sing-box'
            : isMeta
                ? 'Clash.Meta'
                : 'Clash');
    return {'clashVersion': clashLabel, 'coreVersion': coreVersion};
  }

  Future<List<ProviderTraffic>> getProviderTraffic() async {
    try {
      return await _get('/providers/proxies', (data) {
        final providers = data['providers'] as Map<String, dynamic>? ?? {};
        final result = <ProviderTraffic>[];
        providers.forEach((name, value) {
          final traffic = ProviderTraffic.fromProvider(name, value);
          if (traffic != null) result.add(traffic);
        });
        return result;
      });
    } catch (_) {
      return [];
    }
  }
}
