part of '../../services/web_panel_service.dart';

class WebPanelControllerBridge {
  static const maxRequestBytes = 8 * 1024 * 1024;
  static const _pathRoot = '/__proxly_clash';

  final String hostname;
  final int port;
  final String _token;
  final HttpClient _client;
  final String _session;
  final ControllerConnectionState? connectionState;
  final int? _connectionGeneration;
  final int? deviceGeneration;
  final Set<WebSocket> _webSockets = <WebSocket>{};
  bool _closed = false;

  WebPanelControllerBridge({
    required this.hostname,
    required this.port,
    required String token,
    HttpClient? client,
    String? session,
    this.connectionState,
    this.deviceGeneration,
  })  : _token = token,
        _connectionGeneration = connectionState?.generation,
        _client = client ?? HttpClient(),
        _session = session ?? _randomSession() {
    // Forward the original bytes with Content-Encoding. HttpClient otherwise
    // decodes gzip while keeping that header, so WebKit tries to decode twice.
    _client.autoUncompress = false;
    _client.connectionTimeout = const Duration(seconds: 8);
  }

  String get secondaryPath => '$_pathRoot/$_session';

  bool get isCurrentConnection =>
      connectionState == null ||
      connectionState!.generation == _connectionGeneration;

  bool matches(Uri uri) =>
      uri.path == secondaryPath || uri.path.startsWith('$secondaryPath/');

  Future<bool> handle(HttpRequest request) async {
    if (!matches(request.uri)) return false;
    final store = ConnectionSettingsStore.instance;
    final generation = deviceGeneration;
    if (_closed ||
        (generation != null && generation != store.deviceGeneration)) {
      request.response.statusCode = HttpStatus.gone;
      await request.response.close();
      return true;
    }
    if (request.method == 'OPTIONS') {
      _setCorsHeaders(request.response);
      request.response.statusCode = HttpStatus.noContent;
      await request.response.close();
      return true;
    }
    if (!const {'GET', 'POST', 'PUT', 'PATCH', 'DELETE'}
        .contains(request.method)) {
      request.response.statusCode = HttpStatus.methodNotAllowed;
      await request.response.close();
      return true;
    }

    final relativePath = request.uri.path.substring(secondaryPath.length);
    const geo = '/__proxly_geoip/';
    if (relativePath.startsWith(geo)) {
      await GeoIpCache.instance
          .serve(request, relativePath.substring(geo.length));
      return true;
    }
    final upstreamPath = relativePath.isEmpty ? '/' : relativePath;
    final observation = _observation();
    try {
      if (generation != null) store.requireDeviceGeneration(generation);
      if (WebSocketTransformer.isUpgradeRequest(request)) {
        await _proxyWebSocket(request, upstreamPath, observation);
      } else if (generation != null && request.method != 'GET') {
        await store.runRemoteOperation(
          () => _proxyHttp(request, upstreamPath, observation),
          expectedGeneration: generation,
        );
      } else {
        await _proxyHttp(request, upstreamPath, observation);
      }
    } catch (error) {
      if (!_closed && observation != null) {
        if (error is SocketException || error is TimeoutException) {
          connectionState!.reportOffline(observation);
        } else if (error is WebSocketException &&
            error.httpStatusCode != null) {
          connectionState!.reportStatus(observation, error.httpStatusCode!);
        }
      }
      try {
        request.response.statusCode = HttpStatus.badGateway;
        await request.response.close();
      } catch (_) {
        // The downstream socket may already be upgraded or closed.
      }
    }
    return true;
  }

  (int, int)? _observation() {
    final current = connectionState?.observe();
    return current == null ? null : (_connectionGeneration!, current.$2);
  }

  Future<void> _proxyHttp(
      HttpRequest request, String upstreamPath, (int, int)? observation) async {
    final upstreamUri = Uri(
      scheme: 'http',
      host: hostname,
      port: port,
      path: upstreamPath,
      query: request.uri.hasQuery ? request.uri.query : null,
    );
    final upstream = await _client
        .openUrl(request.method, upstreamUri)
        .timeout(const Duration(seconds: 10));
    upstream
      ..followRedirects = false
      ..maxRedirects = 0;
    _copyRequestHeaders(request.headers, upstream.headers);
    if (_token.isNotEmpty) {
      upstream.headers.set(HttpHeaders.authorizationHeader, 'Bearer $_token');
    }

    var received = 0;
    await for (final chunk in request) {
      received += chunk.length;
      if (received > maxRequestBytes) {
        upstream.abort();
        request.response.statusCode = HttpStatus.requestEntityTooLarge;
        await request.response.close();
        return;
      }
      upstream.add(chunk);
    }

    final response = await upstream.close().timeout(
      const Duration(seconds: 30),
      onTimeout: () {
        upstream.abort();
        throw TimeoutException('Controller response timed out');
      },
    );
    if (!_closed && observation != null) {
      connectionState!.reportStatus(observation, response.statusCode);
    }
    request.response.statusCode = response.statusCode;
    _copyResponseHeaders(response.headers, request.response.headers);
    _setCorsHeaders(request.response);
    await request.response.addStream(response);
    await request.response.close();
  }

  Future<void> _proxyWebSocket(
    HttpRequest request,
    String upstreamPath,
    (int, int)? observation,
  ) async {
    final upstreamUri = Uri(
      scheme: 'ws',
      host: hostname,
      port: port,
      path: upstreamPath,
      query: request.uri.hasQuery ? request.uri.query : null,
    );
    final headers = _token.isEmpty
        ? null
        : <String, dynamic>{
            HttpHeaders.authorizationHeader: 'Bearer $_token',
          };
    final handshake = _NoRedirectWebSocketClient(_client);
    var expired = false;
    final upstream = await WebSocket.connect(
      upstreamUri.toString(),
      headers: headers,
      customClient: handshake,
    ).then((socket) {
      if (expired || _closed) {
        unawaited(_closeSocket(socket));
        throw StateError('Controller bridge is closed');
      }
      return socket;
    }).timeout(const Duration(seconds: 10), onTimeout: () {
      expired = true;
      handshake.abort();
      throw TimeoutException('Controller WebSocket handshake timed out');
    });
    if (_closed) {
      await _closeSocket(upstream);
      throw StateError('Controller bridge is closed');
    }
    late final WebSocket downstream;
    try {
      downstream = await WebSocketTransformer.upgrade(request);
    } catch (_) {
      await _closeSocket(upstream);
      rethrow;
    }
    if (_closed) {
      await Future.wait([_closeSocket(upstream), _closeSocket(downstream)]);
      return;
    }

    _webSockets
      ..add(upstream)
      ..add(downstream);
    void upstreamEnded() => _upstreamEnded(upstream, downstream);
    void downstreamEnded() => _closeSocketPair(downstream, upstream);
    downstream.listen(
      (message) => _forwardSocketMessage(upstream, message, upstreamEnded),
      onError: (_) => downstreamEnded(),
      onDone: downstreamEnded,
      cancelOnError: true,
    );
    upstream.listen(
      (message) {
        if (!_webSockets.contains(downstream)) return;
        final current = _observation();
        if (current != null) {
          connectionState!.reportStatus(current, HttpStatus.ok);
        }
        _forwardSocketMessage(downstream, message, downstreamEnded);
      },
      onError: (_) => upstreamEnded(),
      onDone: upstreamEnded,
      cancelOnError: true,
    );
    if (observation != null) {
      connectionState!.reportStatus(observation, HttpStatus.ok);
    }
  }

  void _forwardSocketMessage(
    WebSocket target,
    Object? message,
    void Function() onTargetClosed,
  ) {
    // A status listener can retire the bridge while handling a frame.
    if (!_webSockets.contains(target)) return;
    if (target.readyState == WebSocket.open) {
      try {
        target.add(message);
        return;
      } on StateError catch (error) {
        // The write sink can close before readyState reflects the closure.
        if (error.message != 'StreamSink is closed') rethrow;
      }
    }
    onTargetClosed();
  }

  void _upstreamEnded(WebSocket upstream, WebSocket downstream) {
    final observation = _observation();
    if (_webSockets.contains(downstream) &&
        downstream.readyState == WebSocket.open &&
        observation != null) {
      connectionState!.reportOffline(observation);
    }
    _closeSocketPair(upstream, downstream);
  }

  void _closeSocketPair(WebSocket source, WebSocket target) {
    if (!_webSockets.remove(source)) return;
    _webSockets.remove(target);
    unawaited(_closeSocket(source));
    unawaited(_closeSocket(target));
  }

  Future<void> _closeSocket(WebSocket socket) async {
    try {
      await socket.close();
    } on IOException {
      // A disconnected peer may no longer accept the close frame.
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    final sockets = List<WebSocket>.of(_webSockets);
    _webSockets.clear();
    _client.close(force: true);
    for (final socket in sockets) {
      unawaited(_closeSocket(socket));
    }
  }

  static void _copyRequestHeaders(
    HttpHeaders source,
    HttpHeaders target,
  ) {
    source.forEach((name, values) {
      final lower = name.toLowerCase();
      if (lower == HttpHeaders.hostHeader ||
          lower == HttpHeaders.authorizationHeader ||
          lower == HttpHeaders.contentLengthHeader ||
          lower == HttpHeaders.connectionHeader) {
        return;
      }
      target.set(name, values);
    });
  }

  static void _copyResponseHeaders(
    HttpHeaders source,
    HttpHeaders target,
  ) {
    source.forEach((name, values) {
      final lower = name.toLowerCase();
      if (lower == HttpHeaders.contentLengthHeader ||
          lower == HttpHeaders.transferEncodingHeader ||
          lower == HttpHeaders.connectionHeader ||
          lower == 'access-control-allow-origin') {
        return;
      }
      target.set(name, values);
    });
  }

  static void _setCorsHeaders(HttpResponse response) {
    response.headers.set('Access-Control-Allow-Origin', '*');
    response.headers.set(
      'Access-Control-Allow-Headers',
      'Content-Type, Authorization',
    );
    response.headers.set(
      'Access-Control-Allow-Methods',
      'GET, POST, PUT, PATCH, DELETE, OPTIONS',
    );
  }

  static String _randomSession() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }
}

/// WebSocket.connect only uses openUrl; keep its handshake on the fixed endpoint.
class _NoRedirectWebSocketClient implements HttpClient {
  _NoRedirectWebSocketClient(this.client);
  final HttpClient client;
  HttpClientRequest? _request;
  bool _aborted = false;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final request = await client.openUrl(method, url);
    if (_aborted) {
      request.abort();
      throw TimeoutException('WebSocket handshake expired');
    }
    _request = request;
    return request
      ..followRedirects = false
      ..maxRedirects = 0;
  }

  void abort() {
    _aborted = true;
    _request?.abort();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
