import '../../core/files/cache_guard.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/web_panel_service.dart';

/// Reclaim only retired origins whose exact port we can bind exclusively.
abstract final class RetiredPanelCache {
  static Future<void> clear(
      {Future<bool> Function(HttpServer)? inspect}) async {
    final prefs = await SharedPreferences.getInstance();
    final keys = [
      for (final origin in PanelOrigin.values)
        'panel_previous_ports_${origin.name}'
    ];
    final candidates = {
      for (final key in keys)
        for (final raw in prefs.getStringList(key) ?? const <String>[])
          if (int.tryParse(raw) case final int port
              when port >= 1024 && port <= 65535)
            port,
    };
    if (candidates.isEmpty) return;

    final watch = Stopwatch()..start();
    final reader = _OriginReader();
    try {
      for (final port in candidates) {
        if (watch.elapsed > const Duration(seconds: 12)) {
          PartialCleanup.skipped();
          break;
        }
        if (PanelOrigin.values.any(
            (origin) => prefs.getInt('panel_port_${origin.name}') == port)) {
          continue;
        }
        HttpServer server;
        try {
          server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
        } on SocketException {
          // Never navigate to an address owned by another listener.
          PartialCleanup.skipped();
          continue;
        }
        try {
          final cleaned = await (inspect ?? reader.inspect)(server);
          if (!cleaned) {
            PartialCleanup.skipped();
            continue;
          }
          for (final key in keys) {
            final history = prefs.getStringList(key);
            if (history != null && history.remove(port.toString())) {
              await prefs.setStringList(key, history);
            }
          }
        } on TimeoutException {
          // Stop the reader before relinquishing ownership of the port.
          PartialCleanup.skipped();
          await reader.dispose();
          break;
        } finally {
          await server.close(force: true);
        }
      }
    } finally {
      await reader.dispose();
    }
  }

  static const cleanupScript = r'''
    if (location.href !== expected || document.title !== proof) return false;
    const list = JSON.parse(localStorage.getItem('setup/api-list') || '[]');
    const api = list?.[0];
    if (!Array.isArray(list) || list.length !== 1 || api?.uuid !== 'proxly-current' ||
        api.host !== '127.0.0.1' || String(api.port) !== location.port ||
        !/^[/]__proxly_clash[/][A-Za-z0-9_-]{22}$/.test(api.secondaryPath)) return false;

    // Do not clear the entire origin. Custom settings and cookies survive.
    const cleared = await new Promise(resolve => {
      const req = indexedDB.open('zashboard-geoip');
      let missing = false, blocked = false;
      req.onupgradeneeded = () => {
        missing = true;
        req.transaction.abort();
      };
      req.onblocked = () => { blocked = true; resolve(false); };
      req.onerror = () => resolve(missing);
      req.onsuccess = () => {
        const db = req.result;
        try {
          const names = ['chunks','manifests'];
          if (blocked || db.version !== 2 ||
              !names.every(name => db.objectStoreNames.contains(name))) {
            resolve(false);
            return;
          }
          const tx = db.transaction(names, 'readwrite');
          tx.oncomplete = () => resolve(true);
          tx.onabort = tx.onerror = () => resolve(false);
          for (const name of names) tx.objectStore(name).clear();
        } catch (_) { resolve(false); } finally { db.close(); }
      };
    });
    if (!cleared) return false;
    for (const key of Object.keys(localStorage)) {
      if (key.startsWith('cache/')) localStorage.removeItem(key);
    }
    localStorage.removeItem('setup/api-list');
    localStorage.removeItem('setup/active-uuid');
    return true;
  ''';
}

class _OriginReader {
  HeadlessInAppWebView? _view;
  InAppWebViewController? _controller;
  String? _expected;
  Completer<void>? _loaded;

  Future<bool> inspect(HttpServer server) async {
    final random = Random.secure();
    final proof = List.generate(4, (_) => random.nextInt(1 << 30)).join('-');
    final url = 'http://127.0.0.1:${server.port}/$proof';
    server.listen((request) async {
      try {
        final response = request.response;
        response.headers
          ..contentType = ContentType.html
          ..set('Cache-Control', 'no-store')
          ..set('Content-Security-Policy',
              "default-src 'none'; frame-ancestors 'none'");
        if (request.uri.path == '/$proof') {
          response.write('<title>$proof</title>');
        }
        await response.close();
      } on IOException {
        // Navigation may have been cancelled.
      }
    });
    const limit = Duration(seconds: 2);
    final loaded = _loaded = Completer<void>();
    _expected = url;
    final request = URLRequest(url: WebUri(url));
    if (_view == null) {
      final view = _view = HeadlessInAppWebView(
          initialUrlRequest: request,
          initialSettings: InAppWebViewSettings(
              domStorageEnabled: true,
              allowFileAccess: false,
              allowContentAccess: false,
              javaScriptCanOpenWindowsAutomatically: false,
              useShouldOverrideUrlLoading: true),
          shouldOverrideUrlLoading: (_, action) async =>
              action.request.url.toString() == _expected
                  ? NavigationActionPolicy.ALLOW
                  : NavigationActionPolicy.CANCEL,
          onLoadStop: (controller, uri) {
            if (uri.toString() != _expected || _loaded?.isCompleted != false) {
              return;
            }
            _controller = controller;
            _loaded!.complete();
          });
      await view.run().timeout(limit);
    } else {
      await _controller!.loadUrl(urlRequest: request).timeout(limit);
    }
    await loaded.future.timeout(limit);
    final result = await _controller!.callAsyncJavaScript(
        functionBody: RetiredPanelCache.cleanupScript,
        arguments: {'expected': url, 'proof': proof}).timeout(limit);
    return result?.value == true;
  }

  Future<void> dispose() async {
    final view = _view;
    _view = null;
    _expected = null;
    await view?.dispose();
  }
}
