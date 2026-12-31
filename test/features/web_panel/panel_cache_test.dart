import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:proxly/features/web_panel/geoip_cache.dart';
import 'package:proxly/features/web_panel/retired_panel_cache.dart';
import 'package:proxly/services/web_panel_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

bool hasNode() {
  try {
    return Process.runSync('node', ['--version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final overrides = HttpOverrides.current;
  setUp(() => HttpOverrides.global = null);
  tearDown(() => HttpOverrides.global = overrides);

  test('renamed database modules still require a known digest', () {
    expect(GeoIpCache.isModule('assets/connection-geoip-database-New_2.js'),
        isTrue);
    expect(GeoIpCache.isModule('assets/unrelated.js'), isFalse);
    final unknown = [1, 2, 3];
    expect(GeoIpCache.adapt(unknown), same(unknown));
  });

  test('retired origins skip active, busy and unconfirmed ports, retry later',
      () async {
    final sockets = [
      for (var i = 0; i < 4; i++)
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0)
    ];
    final ports = sockets.map((s) => s.port).toList();
    for (final server in sockets.skip(1)) {
      await server.close(force: true);
    }
    addTearDown(() => sockets.first.close(force: true));
    final ids = ports.map((p) => p.toString()).toList();
    SharedPreferences.setMockInitialValues({
      'panel_port_console': ports[1],
      'panel_previous_ports_connections': [...ids, '80', '70000', 'unknown'],
      'panel_previous_ports_proxy': [ids.last],
    });
    final checked = <int>[];
    await RetiredPanelCache.clear(inspect: (server) async {
      checked.add(server.port);
      return server.port == ports.last;
    });
    expect(checked, unorderedEquals(ports.skip(2)));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('panel_previous_ports_connections'),
        [...ids.take(3), '80', '70000', 'unknown']);
    expect(prefs.getStringList('panel_previous_ports_proxy'), isEmpty);
    await RetiredPanelCache.clear(inspect: (server) async => true);
    expect(prefs.getStringList('panel_previous_ports_connections'),
        isNot(contains(ids[2])));
  });

  test(
      'panel scripts route default databases, preserve preferences and reject unknown origins',
      () async {
    final asset =
        await rootBundle.load('assets/web_panel/${GeoIpCache.module}');
    final script = utf8.decode(GeoIpCache.adapt(
        asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes)));
    final adapter = script.substring(0, script.indexOf('import{'));
    final js = '''
      import assert from 'node:assert/strict';
      $adapter
      const expected='http://127.0.0.1:55000/proof', proof='proof';
      const location=new URL(expected),document={title:proof};
      const api={uuid:'proxly-current',host:location.hostname,port:location.port,
                 secondaryPath:'/__proxly_clash/abcdefghijklmnopqrstuv'};
      const localStorage={'setup/api-list':JSON.stringify([api]),'cache/node':'old',
        'config/theme':'dark',getItem(k){return this[k]},removeItem(k){delete this[k]}};
      const U=url=>'custom:'+url;
      const H=(url,manifest)=>manifest.proxly;
      const fetch=async path=>({ok:true,json:async()=>({size:128})});
      assert.equal(await proxlyLoad('${GeoIpCache.sources['asn']}'),api.secondaryPath+'/__proxly_geoip/asn');
      assert.equal(await proxlyLoad('custom'),'custom:custom');
      const cleared=[];
      const indexedDB={open(name){
        assert.equal(name,'zashboard-geoip');
        const req={result:{version:2,objectStoreNames:{contains:()=>true},close(){},
          transaction(){const tx={objectStore:key=>({clear:()=>cleared.push(key)})};
          queueMicrotask(()=>tx.oncomplete());return tx;}}};
        queueMicrotask(()=>req.onsuccess());return req;
      }};
      async function cleanup() { ${RetiredPanelCache.cleanupScript} }
      location.port='55001';
      assert.equal(await cleanup(),false);
      assert.deepEqual(cleared,[]);
      location.port='55000';
      assert.equal(await cleanup(),true);
      assert.deepEqual(cleared,['chunks','manifests']);
      assert.equal(localStorage['config/theme'],'dark');
      assert.equal(localStorage['cache/node'],undefined);
      assert.equal(await cleanup(),false);
    ''';
    for (final check in [true, false]) {
      final node = await Process.start(
          'node', ['--input-type=module', if (check) '--check']);
      final errors = node.stderr.transform(utf8.decoder).join();
      node.stdin.write(check ? script : js);
      await node.stdin.close();
      final status = await node.exitCode;
      expect(status, 0, reason: await errors);
    }
  }, skip: !hasNode());

  test('only the exact bundled database module gets the shared chunk reader',
      () async {
    final asset =
        await rootBundle.load('assets/web_panel/${GeoIpCache.module}');
    final bytes =
        asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes);
    final script = utf8.decode(GeoIpCache.adapt(bytes));
    expect(script, contains('let n=proxlyLoad(e).catch'));
    expect(script, contains('this.manifest.proxly?proxlyChunk'));
    expect(script, contains('if (!key) return U(url)'));
    expect(GeoIpCache.adapt([1, 2, 3]), [1, 2, 3]);
    final server = AssetHttpServer(WebPanelService.builtinAssetPath);
    await server.start();
    addTearDown(server.close);
    final url =
        Uri.parse('http://127.0.0.1:${server.port}/${GeoIpCache.module}');
    expect(utf8.decode((await http.get(url)).bodyBytes), script);
  });

  test(
      'concurrent GeoIP reads share one download, preserve active data and reject invalid paths',
      () async {
    final directory = await Directory.systemTemp.createTemp('proxly-geo-');
    addTearDown(() => directory.delete(recursive: true));
    final ready = Completer<void>();
    final release = Completer<void>();
    final data = [
      ...List.filled(262144, 0),
      ...latin1.encode('\xab\xcd\xefMaxMind.com')
    ];
    var count = 0;
    final cache = GeoIpCache(
        directory: () async => directory,
        client: () => MockClient((req) async {
              expect(req.url.toString(), GeoIpCache.sources['country']);
              expect(req.headers.containsKey('authorization'), isFalse);
              count++;
              if (!ready.isCompleted) ready.complete();
              await release.future;
              if (count > 1) return http.Response('invalid', 200);
              return http.Response.bytes(data, 200);
            }));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) => cache.serve(r, r.uri.path.substring(1)));
    addTearDown(() => server.close(force: true));
    Future<http.Response> get(String path) =>
        http.get(Uri.parse('http://127.0.0.1:${server.port}/$path'));
    final first = get('country');
    await ready.future;
    final second = get('country');
    await cache.clear();
    release.complete();
    final manifest = jsonDecode((await first).body);
    expect(jsonDecode((await second).body), manifest);
    expect(count, 1);
    expect(await cache.size(), data.length);
    final generation = manifest['generation'];
    expect((await get('country/$generation/1')).bodyBytes,
        data.skip(262144).toList());
    expect((await get('country/$generation/2')).statusCode, 410);
    expect((await get('country/other/0')).statusCode, 410);
    expect((await get('untrusted')).statusCode, 404);
    final file = (await directory.list().toList()).single as File;
    await file
        .setLastModified(DateTime.now().subtract(const Duration(days: 31)));
    expect((await get('country')).statusCode, 200);
    expect(count, 2);
    expect(await file.length(), data.length);
    expect((await get('country')).statusCode, 200);
    expect(count, 2);
    await cache.clear();
    expect(await cache.size(), 0);
    expect((await get('country')).statusCode, 502);
    expect(await directory.list().toList(), isEmpty);
  });
}
