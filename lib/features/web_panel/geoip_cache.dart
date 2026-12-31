import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../core/files/cache_guard.dart';

/// One disk copy per public connection database, independent of WebView ports.
/// User-specified URLs and the globe's separate city database stay in Zashboard.
class GeoIpCache {
  GeoIpCache(
      {this.directory = getTemporaryDirectory, this.client = http.Client.new});

  static final instance = GeoIpCache();
  static const base =
      'https://testingcf.jsdelivr.net/gh/P3TERX/GeoLite.mmdb@download/';
  static const sources = {
    'country': '${base}GeoLite2-Country.mmdb',
    'asn': '${base}GeoLite2-ASN.mmdb'
  };
  static const _chunk = 256 * 1024;
  static const _limit = 64 * 1024 * 1024;
  final Future<Directory> Function() directory;
  final http.Client Function() client;
  final _guard = CacheGuard();
  final _validated = <String, String>{};
  final _pending = <String, Future<File>>{};
  final _retryAfter = <String, DateTime>{};

  Future<File> _target(String key) async {
    if (!sources.containsKey(key)) throw ArgumentError.value(key);
    return File('${(await directory()).path}/proxly-geoip-$key.mmdb');
  }

  Future<int> size() async {
    if (_guard.busy) return 0;
    var bytes = 0;
    await for (final file in _files()) {
      bytes += await file.length();
    }
    return bytes;
  }

  Stream<File> _files() async* {
    for (final key in sources.keys) {
      final file = await _target(key);
      for (final candidate in [file, File('${file.path}.part')]) {
        if (await FileSystemEntity.type(candidate.path, followLinks: false) ==
            FileSystemEntityType.file) {
          yield candidate;
        }
      }
    }
  }

  Future<void> clear() => _guard.clear(() async {
        _retryAfter.clear();
        _validated.clear();
        await for (final file in _files()) {
          await file.delete();
        }
      });

  Future<File> _obtain(String key) =>
      _pending[key] ??= _refresh(key).whenComplete(() {
        _pending.remove(key);
      });

  Future<File> _refresh(String key) async {
    final file = await _target(key);
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type != FileSystemEntityType.file &&
        type != FileSystemEntityType.notFound) {
      throw const FileSystemException('Invalid cache path');
    }
    final existing = type == FileSystemEntityType.file && await _valid(file);
    if (existing &&
        DateTime.now().difference(await file.lastModified()) <
            const Duration(days: 30)) {
      return file;
    }
    final retry = _retryAfter[key];
    if (retry != null && DateTime.now().isBefore(retry)) {
      if (existing) return file;
      throw const HttpException('GeoIP retry deferred');
    }
    final part = File('${file.path}.part');
    if (await FileSystemEntity.isLink(part.path)) {
      throw const FileSystemException('Invalid staging path');
    }
    final transport = client();
    try {
      final request = http.Request('GET', Uri.parse(sources[key]!))
        ..followRedirects = false;
      final response =
          await transport.send(request).timeout(const Duration(seconds: 15));
      if (response.statusCode != 200 ||
          (response.contentLength ?? 0) > _limit) {
        throw const HttpException('GeoIP download unavailable');
      }
      final output = await part.open(mode: FileMode.write);
      var length = 0;
      final elapsed = Stopwatch()..start();
      try {
        await for (final data
            in response.stream.timeout(const Duration(seconds: 15))) {
          length += data.length;
          if (length > _limit || elapsed.elapsed > const Duration(minutes: 2)) {
            throw const HttpException('GeoIP download limit');
          }
          await output.writeFrom(data);
        }
      } finally {
        await output.close();
      }
      if ((response.contentLength != null &&
              length != response.contentLength) ||
          !await _valid(part)) {
        throw const FormatException('Invalid GeoIP data');
      }
      final saved = await part.rename(file.path);
      _retryAfter.remove(key);
      return saved;
    } catch (_) {
      _retryAfter[key] = DateTime.now().add(const Duration(minutes: 1));
      if (existing) return file;
      rethrow;
    } finally {
      transport.close();
      if (await part.exists()) await part.delete();
    }
  }

  Future<bool> _valid(File file) async {
    final stat = await file.stat();
    final length = stat.size;
    final generation = _generation(stat);
    final staging = file.path.endsWith('.part');
    if (!staging && _validated[file.path] == generation) return true;
    if (length < 32 || length > _limit) return false;
    final input = await file.open();
    try {
      final start = length > 131072 ? length - 131072 : 0;
      await input.setPosition(start);
      final tail = await input.read(length - start);
      if (!latin1.decode(tail).contains('\xab\xcd\xefMaxMind.com')) {
        return false;
      }
      if (!staging) _validated[file.path] = generation;
      return true;
    } finally {
      await input.close();
    }
  }

  static String _generation(FileStat stat) =>
      '${stat.modified.microsecondsSinceEpoch}-${stat.size}';

  Future<void> serve(HttpRequest request, String suffix) async {
    final response = request.response;
    response.headers.set('Cache-Control', 'no-store');
    try {
      final parts = suffix.split('/');
      final key = parts.first;
      if (request.method != 'GET' ||
          !sources.containsKey(key) ||
          (parts.length != 1 && parts.length != 3)) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      await _guard.use(() async {
        final file =
            parts.length == 1 ? await _obtain(key) : await _target(key);
        if (await FileSystemEntity.type(file.path, followLinks: false) !=
            FileSystemEntityType.file) {
          response.statusCode = HttpStatus.gone;
          return;
        }
        final stat = await file.stat();
        if (parts.length == 1) {
          response.headers.contentType = ContentType.json;
          response.write(jsonEncode({
            'generation': _generation(stat),
            'size': stat.size,
            'chunkSize': _chunk,
            'chunkCount': (stat.size / _chunk).ceil()
          }));
          return;
        }
        final index = int.tryParse(parts.last);
        if (parts[1] != _generation(stat) ||
            index == null ||
            index < 0 ||
            index >= (stat.size / _chunk).ceil()) {
          response.statusCode = HttpStatus.gone;
          return;
        }
        final start = index * _chunk;
        final end = (start + _chunk).clamp(0, stat.size);
        response.headers.contentType = ContentType.binary;
        response.contentLength = end - start;
        await response.addStream(file.openRead(start, end));
      });
    } catch (_) {
      try {
        response.statusCode = HttpStatus.badGateway;
      } on StateError {/* Disconnected. */}
    } finally {
      try {
        await response.close();
      } on IOException {/* Disconnected. */}
    }
  }

  // Adapt the verified upstream module in transit only. Keep its MMDB parser,
  // bounded chunk LRU, reactive settings and original custom-URL path intact.
  static const moduleSize = 12595;
  static const module = 'assets/connection-geoip-database-C9oSHbGB.js';
  // A rebuilt distribution can rename a byte-identical module. The digest
  // below remains mandatory even when the filename matches.
  static bool isModule(String path) => RegExp(
        r'^assets/connection-geoip-database-[a-zA-Z0-9_-]+\.js$',
      ).hasMatch(path);

  static List<int> adapt(List<int> bytes) {
    if (sha256.convert(bytes).toString() !=
        'd6dc6a5b4696088c6093ba753f76ab9968aad20194e31f58c9572bf9801e41c2') {
      return bytes;
    }
    final script = utf8.decode(bytes);
    const read = 'w(this.key,this.manifest.generation,e)';
    const open = 'let n=U(e).catch';
    if (!script.contains(read) || !script.contains(open)) return bytes;
    final adapter = '''
async function proxlyLoad(url) {
  const sources = ${jsonEncode(sources)};
  const key = Object.keys(sources).find(k => sources[k] === url);
  if (!key) return U(url);
  try {
    const api = JSON.parse(localStorage.getItem('setup/api-list') || '[]')[0];
    if (api?.uuid !== 'proxly-current' || !/^[/]__proxly_clash[/][A-Za-z0-9_-]{22}\$/.test(api.secondaryPath)) return U(url);
    const path = api.secondaryPath + '/__proxly_geoip/' + key;
    const response = await fetch(path);
    if (!response.ok) throw Error('Shared GeoIP cache unavailable');
    const manifest = await response.json();
    manifest.proxly = path;
    return await H(url, manifest);
  } catch (error) {
    // Reuse an offline copy without starting another per-origin download.
    const cached = await O.getManifest(url).catch(() => null);
    if (cached) return H(url, cached);
    throw error;
  }
}
async function proxlyChunk(manifest,index) {
  const response = await fetch(manifest.proxly + '/' + manifest.generation + '/' + index);
  if (!response.ok) throw Error('GeoIP generation unavailable');
  return new Uint8Array(await response.arrayBuffer());
}
''';
    return utf8.encode(adapter +
        script
            .replaceFirst(read,
                '(this.manifest.proxly?proxlyChunk(this.manifest,e):$read)')
            .replaceFirst(open, 'let n=proxlyLoad(e).catch')
            .replaceFirst('return await n.get(t)}catch{return null}',
                'return await n.get(t)}catch{G.delete(e);return null}'));
  }
}
