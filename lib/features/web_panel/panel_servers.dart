part of '../../services/web_panel_service.dart';

/// Persist only the loopback port. The bridge capability is new every session.
enum PanelOrigin {
  proxy,
  connections,
  console;

  Future<HttpServer> bind() async {
    final SharedPreferences prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {
      return HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    }
    final key = 'panel_port_$name';
    final previous = prefs.getInt(key);
    final reserved = {
      for (final origin in values)
        if (origin != this) prefs.getInt('panel_port_${origin.name}')
    };
    final address = InternetAddress.loopbackIPv4;
    if (previous != null &&
        previous >= 1024 &&
        previous <= 65535 &&
        !reserved.contains(previous)) {
      try {
        return await HttpServer.bind(address, previous);
      } on SocketException {
        // Another listener owns this port. Never send requests to it.
      }
    }
    final skipped = <HttpServer>[];
    late HttpServer server;
    try {
      server = await HttpServer.bind(address, 0);
      while (reserved.contains(server.port)) {
        skipped.add(server);
        server = await HttpServer.bind(address, 0);
      }
    } finally {
      for (final socket in skipped) {
        await socket.close(force: true);
      }
    }
    try {
      if (await prefs.setInt(key, server.port) &&
          previous != null &&
          previous >= 1024 &&
          previous <= 65535 &&
          !reserved.contains(previous) &&
          previous != server.port) {
        // History alone cannot prove a WebView has released its storage.
        final historyKey = 'panel_previous_ports_$name';
        final history = prefs.getStringList(historyKey) ?? const <String>[];
        final ports = {previous.toString(), ...history}
          ..remove(server.port.toString());
        await prefs.setStringList(historyKey, ports.take(16).toList());
      }
    } catch (_) {
      // Persistence is optional when storage is unavailable.
    }
    return server;
  }
}

/// Serves installed panel files to the local WebView.
class FileHttpServer {
  HttpServer? _server;
  final String rootPath;
  final WebPanelControllerBridge? controllerBridge;
  int _port = 0;

  String? _servingKey;
  FileHttpServer(this.rootPath, {this.controllerBridge});

  int get port => _port;

  Future<void> start({PanelOrigin? origin}) async {
    final key =
        WebPanelService._key(await Directory(rootPath).resolveSymbolicLinks());
    _servingKey = key;
    WebPanelService._serving
        .update(key, (count) => count + 1, ifAbsent: () => 1);
    try {
      _server = await (origin?.bind() ??
          HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    } catch (_) {
      await close();
      rethrow;
    }
    _port = _server!.port;
    _server!.listen(_handle);
  }

  Future<void> close() async {
    await _server?.close(force: true);
    _server = null;
    final key = _servingKey;
    _servingKey = null;
    if (key != null &&
        WebPanelService._serving.update(key, (count) => count - 1) == 0) {
      WebPanelService._serving.remove(key);
    }
    controllerBridge?.close();
  }

  Future<void> _handle(HttpRequest request) async {
    if (await controllerBridge?.handle(request) == true) return;
    // Local resources already exist on disk; do not duplicate them in HTTP caches.
    request.response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    if (await WebPanelFlagFont.handle(request)) return;
    final root = await Directory(rootPath).resolveSymbolicLinks();
    final requestedSegments = request.uri.pathSegments.isEmpty
        ? const ['index.html']
        : request.uri.pathSegments.where((segment) => segment.isNotEmpty);
    final safeSegments = <String>[];
    for (final segment in requestedSegments) {
      if (segment == '.' ||
          segment == '..' ||
          segment.contains('/') ||
          segment.contains('\\') ||
          segment.contains('\u0000')) {
        request.response.statusCode = HttpStatus.forbidden;
        await request.response.close();
        return;
      }
      safeSegments.add(segment);
    }
    if (safeSegments.isEmpty) safeSegments.add('index.html');

    final relativePath = safeSegments.join('/');
    final filePath = [root, ...safeSegments].join(Platform.pathSeparator);
    final file = File(filePath);
    if (file.existsSync()) {
      final resolvedFile = await file.resolveSymbolicLinks();
      if (!_isInsideRoot(resolvedFile, root)) {
        request.response.statusCode = HttpStatus.forbidden;
        await request.response.close();
        return;
      }
      request.response.headers
          .set(HttpHeaders.contentTypeHeader, _contentType(relativePath));
      request.response.headers.set('Access-Control-Allow-Origin', '*');
      final resource = File(resolvedFile);
      if (GeoIpCache.isModule(relativePath) &&
          await resource.length() == GeoIpCache.moduleSize) {
        request.response.add(GeoIpCache.adapt(await resource.readAsBytes()));
      } else {
        await request.response.addStream(resource.openRead());
      }
    } else {
      // Return index.html for SPA routes without a matching static file.
      final index = File('$root${Platform.pathSeparator}index.html');
      if (index.existsSync()) {
        request.response.headers
            .set(HttpHeaders.contentTypeHeader, 'text/html; charset=utf-8');
        await request.response.addStream(index.openRead());
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
    }
    await request.response.close();
  }

  bool _isInsideRoot(String path, String root) {
    final normalizedRoot = root.endsWith(Platform.pathSeparator)
        ? root
        : '$root${Platform.pathSeparator}';
    if (Platform.isWindows) {
      return path.toLowerCase().startsWith(normalizedRoot.toLowerCase());
    }
    return path.startsWith(normalizedRoot);
  }

  String _contentType(String path) {
    if (path.endsWith('.html')) return 'text/html; charset=utf-8';
    if (path.endsWith('.js') || path.endsWith('.mjs')) {
      return 'application/javascript';
    }
    if (path.endsWith('.css')) return 'text/css';
    if (path.endsWith('.json')) return 'application/json';
    if (path.endsWith('.png')) return 'image/png';
    if (path.endsWith('.jpg') || path.endsWith('.jpeg')) return 'image/jpeg';
    if (path.endsWith('.webp')) return 'image/webp';
    if (path.endsWith('.svg')) return 'image/svg+xml';
    if (path.endsWith('.ico')) return 'image/x-icon';
    if (path.endsWith('.ttf')) return 'font/ttf';
    if (path.endsWith('.woff2')) return 'font/woff2';
    if (path.endsWith('.woff')) return 'font/woff';
    if (path.endsWith('.webmanifest')) return 'application/manifest+json';
    return 'application/octet-stream';
  }
}

/// Serves bundled Flutter assets from an isolated localhost port.
class AssetHttpServer {
  static const _entryAssetBudget = 4 * 1024 * 1024;
  static final _entryAssetLink = RegExp(
    r'''(?:src|href)\s*=\s*["'](?:\./)?(assets/[\w.-]+\.(?:m?js|css))["']''',
  );
  static Map<String, ByteData>? _bundledEntryAssets;
  static Future<void>? _entryPreload;

  Map<String, ByteData> _entryAssets = const {};
  HttpServer? _server;
  final String rootPath;
  final WebPanelControllerBridge? controllerBridge;
  int _port = 0;

  AssetHttpServer(this.rootPath, {this.controllerBridge});

  int get port => _port;

  Future<void> start({PanelOrigin? origin}) async {
    if (rootPath == WebPanelService.builtinAssetPath) {
      if (_bundledEntryAssets == null) {
        await (_entryPreload ??= _preloadBundledAssets().then((assets) {
          _bundledEntryAssets = assets;
          _entryPreload = null;
        }));
      }
      _entryAssets = _bundledEntryAssets!;
    }
    _server = await (origin?.bind() ??
        HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    _port = _server!.port;
    _server!.listen(_handle);
  }

  static Future<Map<String, ByteData>> _preloadBundledAssets() async {
    final assets = <String, ByteData>{};
    const root = WebPanelService.builtinAssetPath;
    const indexPath = '$root/index.html';
    final String html;
    try {
      final index = await rootBundle.load(indexPath);
      if (index.lengthInBytes > _entryAssetBudget) return assets;
      html = utf8.decode(index.buffer.asUint8List(
        index.offsetInBytes,
        index.lengthInBytes,
      ));
      assets[indexPath] = index;
    } catch (_) {
      // The normal asset handler can retry a failed preload.
      return assets;
    }
    var remaining = _entryAssetBudget - assets[indexPath]!.lengthInBytes;
    final paths = _entryAssetLink.allMatches(html).map((m) => m[1]!).toSet();
    for (final relativePath in paths.take(8)) {
      final path = '$root/$relativePath';
      try {
        final data = await rootBundle.load(path);
        if (data.lengthInBytes > remaining) continue;
        assets[path] = data;
        remaining -= data.lengthInBytes;
      } catch (_) {
        // Resources outside the preload are served normally when requested.
      }
    }
    return assets;
  }

  Future<void> close() async {
    await _server?.close(force: true);
    _server = null;
    controllerBridge?.close();
  }

  Future<void> _handle(HttpRequest request) async {
    if (await controllerBridge?.handle(request) == true) return;
    request.response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    if (await WebPanelFlagFont.handle(request)) return;
    final requestedSegments = request.uri.pathSegments.isEmpty
        ? const ['index.html']
        : request.uri.pathSegments.where((segment) => segment.isNotEmpty);
    final safeSegments = <String>[];
    for (final segment in requestedSegments) {
      if (segment == '.' ||
          segment == '..' ||
          segment.contains('/') ||
          segment.contains('\\') ||
          segment.contains('\u0000')) {
        request.response.statusCode = HttpStatus.forbidden;
        await request.response.close();
        return;
      }
      safeSegments.add(segment);
    }
    if (safeSegments.isEmpty) safeSegments.add('index.html');

    final relativePath = safeSegments.join('/');
    final assetPath = '$rootPath/$relativePath';
    final served = await _tryServeAsset(request, assetPath, relativePath);
    if (!served) {
      final fallbackServed =
          await _tryServeAsset(request, '$rootPath/index.html', 'index.html');
      if (!fallbackServed) {
        request.response.statusCode = HttpStatus.notFound;
      }
    }
    await request.response.close();
  }

  Future<bool> _tryServeAsset(
    HttpRequest request,
    String assetPath,
    String relativePath,
  ) async {
    try {
      final data = _entryAssets[assetPath] ?? await rootBundle.load(assetPath);
      request.response.headers
          .set(HttpHeaders.contentTypeHeader, _contentType(relativePath));
      request.response.headers.set('Access-Control-Allow-Origin', '*');
      final bytes =
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      request.response.add(
          GeoIpCache.isModule(relativePath) ? GeoIpCache.adapt(bytes) : bytes);
      return true;
    } catch (_) {
      return false;
    }
  }

  String _contentType(String path) {
    if (path.endsWith('.html')) return 'text/html; charset=utf-8';
    if (path.endsWith('.js') || path.endsWith('.mjs')) {
      return 'application/javascript';
    }
    if (path.endsWith('.css')) return 'text/css';
    if (path.endsWith('.json')) return 'application/json';
    if (path.endsWith('.png')) return 'image/png';
    if (path.endsWith('.jpg') || path.endsWith('.jpeg')) return 'image/jpeg';
    if (path.endsWith('.webp')) return 'image/webp';
    if (path.endsWith('.svg')) return 'image/svg+xml';
    if (path.endsWith('.ico')) return 'image/x-icon';
    if (path.endsWith('.ttf')) return 'font/ttf';
    if (path.endsWith('.woff2')) return 'font/woff2';
    if (path.endsWith('.woff')) return 'font/woff';
    if (path.endsWith('.webmanifest')) return 'application/manifest+json';
    return 'application/octet-stream';
  }
}
