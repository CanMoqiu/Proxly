import '../../core/files/cache_guard.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// The package is data and a dedicated worker. Only this trusted wrapper
/// can reach the WebView controller. No native callbacks are exposed to it.
class DemoLoader {
  static const id = 'proxly-offline-demo';
  static const url =
      'https://raw.githubusercontent.com/CanMoqiu/Proxly/68eeff46605f703a012c9dde90d6e6a3519d3e0e/demo/openclash.proxlydemo';
  static const packageBytes = 12440;
  static const _digest =
      'c26e5f1fa407fb0f0e8d5636ce34b3a4cf9c064b4694655e424e0854a7dcc6fd';
  static final instance = DemoLoader();
  static Future<File> get file async => File(
      '${(await getApplicationSupportDirectory()).path}/openclash.proxlydemo');

  static String verify(List<int> bytes) {
    if (bytes.length != packageBytes ||
        sha256.convert(bytes).toString() != _digest) {
      throw const FormatException('Invalid package');
    }
    final archive = ZipDecoder().decodeBytes(bytes, verify: true);
    final entries = {
      for (final item in archive.files)
        item.name: utf8.decode(item.content as List<int>)
    };
    final manifest = jsonDecode(entries['manifest.json']!);
    if (manifest['version'] != 2) throw const FormatException();
    final data = {
      for (final e in entries.entries)
        if (e.key.startsWith('data/'))
          e.key: e.key.endsWith('.json') ? jsonDecode(e.value) : e.value
    };
    return 'const data=${jsonEncode(data)};\n${(manifest["entry"] as List).map((k) => entries[k]!).join("\n")}';
  }

  static final _files = CacheGuard();

  static Future<int> partialBytes() async {
    if (_files.busy) return 0;
    final part = File('${(await file).path}.part');
    return await FileSystemEntity.type(part.path, followLinks: false) ==
            FileSystemEntityType.file
        ? part.length()
        : 0;
  }

  static Future<void> clearPartial() => _files.clear(() async {
        final part = File('${(await file).path}.part');
        if (await FileSystemEntity.type(part.path, followLinks: false) ==
            FileSystemEntityType.file) {
          await part.delete();
        }
      });

  static Future<void> install(
          {File? destination, void Function(double)? progress}) =>
      _files.use(() async {
        final target = destination ?? await file;
        final part = File('${target.path}.part');
        if (await part.exists()) await part.delete();
        if (await target.exists() && await target.length() == packageBytes) {
          try {
            verify(await target.readAsBytes());
            return;
          } on FormatException {
            /* Replace invalid packages only after verification. */
          }
        }
        final client = http.Client();
        try {
          Future<http.StreamedResponse> fetch(Uri uri) => client
              .send(http.Request('GET', uri)..followRedirects = false)
              .timeout(const Duration(seconds: 15));
          var response = await fetch(Uri.parse(url));
          // The original beta commit can become unreachable after branch removal.
          if (response.statusCode == HttpStatus.notFound) {
            await response.stream.listen(null).cancel();
            response = await fetch(Uri.parse(
                'https://raw.githubusercontent.com/CanMoqiu/Proxly/main/demo/openclash.proxlydemo'));
          }
          if (response.statusCode != 200) {
            throw const HttpException('Download failed');
          }
          final bytes = BytesBuilder(copy: false);
          await for (final chunk
              in response.stream.timeout(const Duration(seconds: 15))) {
            if (bytes.length + chunk.length > packageBytes) {
              throw const FormatException();
            }
            bytes.add(chunk);
            progress?.call(bytes.length / packageBytes);
          }
          final raw = bytes.takeBytes();
          verify(raw);
          await part.writeAsBytes(raw, flush: true);
          await part.rename(target.path);
        } finally {
          client.close();
          if (await part.exists()) await part.delete();
        }
      });

  static Future<void> uninstall() => _files.use(() async {
        await instance.stop();
        final target = await file;
        for (final f in [target, File('${target.path}.part')]) {
          if (await f.exists()) await f.delete();
        }
      });

  HeadlessInAppWebView? _view;
  InAppWebViewController? _controller;
  HttpServer? _server;
  final _sockets = <WebSocket>{};
  String get host => '127.0.0.1:${_server!.port}';
  String token = '';
  bool get running => _server != null;
  Future<void> start() async {
    if (running) return;
    final target = await file;
    String source;
    try {
      if (!await target.exists() || await target.length() != packageBytes) {
        throw const FormatException();
      }
      source = verify(await target.readAsBytes());
    } on FormatException {
      await install();
      source = verify(await target.readAsBytes());
    }
    final ready = Completer<InAppWebViewController>();
    final view = HeadlessInAppWebView(
        initialSettings: InAppWebViewSettings(
            allowFileAccess: false,
            allowContentAccess: false,
            allowFileAccessFromFileURLs: false,
            allowUniversalAccessFromFileURLs: false,
            blockNetworkLoads: true,
            javaScriptCanOpenWindowsAutomatically: false),
        initialData: InAppWebViewInitialData(
            data:
                '''<!doctype html><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' blob:; worker-src blob:; connect-src 'none'; child-src blob:"><script>
      const pending=new Map();let seq=0;
      const script=Uint8Array.from(atob("${base64Encode(utf8.encode(source))}"),c=>c.charCodeAt(0));
      const worker=new Worker(URL.createObjectURL(new Blob([script],{type:'text/javascript'})));
      worker.onmessage=({data})=>{const cb=pending.get(data.id);if(cb){pending.delete(data.id);cb(data)}};
      window.rpc=(op,p)=>new Promise(resolve=>{const id=++seq;
      const timeout=setTimeout(()=>{pending.delete(id);resolve({error:true})},7000);
      pending.set(id,r=>{clearTimeout(timeout);resolve(r)});worker.postMessage({id,op,p})});
      </script>'''),
        onLoadStop: (c, u) {
          if (!ready.isCompleted) ready.complete(c);
        });
    _view = view;
    try {
      await view.run().timeout(const Duration(seconds: 10));
      _controller = await ready.future.timeout(const Duration(seconds: 10));
      await call('http', {
        'method': 'GET',
        'path': ['version']
      });
      final random = Random.secure();
      token = base64UrlEncode(List.generate(24, (_) => random.nextInt(256)));
      _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _server!.listen(_serve);
    } catch (_) {
      await stop();
      rethrow;
    }
  }

  Future<dynamic> call(String op,
      [Map<String, dynamic> payload = const {}]) async {
    final c = _controller;
    if (c == null) throw StateError('Inactive session');
    final result = await c.callAsyncJavaScript(
        functionBody:
            'return JSON.stringify(await window.rpc(operation,payload));',
        arguments: {
          'operation': op,
          'payload': payload
        }).timeout(const Duration(seconds: 8));
    if (c != _controller || result?.value is! String) {
      throw StateError('Unavailable session');
    }
    final reply = jsonDecode(result!.value as String);
    if (reply['error'] == true) throw StateError('Request rejected');
    return reply['value'];
  }

  Future<void> _serve(HttpRequest req) async {
    final res = req.response;
    final session = _controller;
    WebSocket? socket;
    try {
      if (session == null ||
          req.headers.value('Authorization') != 'Bearer $token') {
        res.statusCode = 403;
        return;
      }
      final params = <String, dynamic>{
        'method': req.method,
        'path': req.uri.pathSegments,
        'query': req.uri.queryParameters
      };
      if (WebSocketTransformer.isUpgradeRequest(req)) {
        final ws = socket = await WebSocketTransformer.upgrade(req);
        _sockets.add(ws);
        ws.listen((_) {},
            onDone: () => _sockets.remove(ws),
            onError: (Object _) => _sockets.remove(ws));
        while (session == _controller && _sockets.contains(ws)) {
          ws.add(jsonEncode(await call('http', params)));
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        return;
      }
      final body = BytesBuilder();
      await for (final chunk in req.timeout(const Duration(seconds: 5))) {
        if (body.length + chunk.length > 65536) throw const FormatException();
        body.add(chunk);
      }
      if (body.isNotEmpty) {
        params['body'] = jsonDecode(utf8.decode(body.takeBytes()));
      }
      if (session != _controller) throw StateError('Expired session');
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode(await call('http', params)));
    } catch (_) {
      if (socket == null) res.statusCode = 503;
    } finally {
      if (socket != null) {
        _sockets.remove(socket);
        await socket.close();
      } else {
        await res.close();
      }
    }
  }

  Future<void> stop() async {
    final server = _server, view = _view;
    _server = null;
    _controller = null;
    _view = null;
    token = '';
    for (final s in _sockets.toList()) {
      unawaited(s.close());
    }
    _sockets.clear();
    await server?.close(force: true);
    await view?.dispose();
  }
}
