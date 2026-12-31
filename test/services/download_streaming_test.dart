import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:proxly/core/files/transfer_cache.dart';
import 'package:proxly/features/demo/demo_loader.dart';
import 'package:proxly/features/storage_management/storage_usage.dart';
import 'package:proxly/services/update_service.dart';
import 'package:proxly/services/web_panel_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final testHttpOverride = HttpOverrides.current;
  late Directory directory;
  late Directory documents;
  late UpdateService updates;
  late ValueNotifier<bool> cancelled;
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    HttpOverrides.global = null;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    directory = await Directory.systemTemp.createTemp('proxly-download-');
    documents = Directory('${directory.path}/Documents');
    updates = UpdateService.forTesting(
      temporaryDirectory: () async => directory,
      documentsDirectory: () async => documents,
    );
    cancelled = ValueNotifier(false);
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
        appName: 'Proxly',
        packageName: 'top.canmoqiu.proxly',
        version: '26.8.2',
        buildNumber: '37',
        buildSignature: '');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (call) async => directory.path);
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, null);
    HttpOverrides.global = testHttpOverride;
    debugDefaultTargetPlatformOverride = null;
    updates.availableUpdate.dispose();
    cancelled.dispose();
    await directory.delete(recursive: true);
  });

  Future<String> serve(void Function(HttpRequest) handle) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(handle);
    addTearDown(() => server.close(force: true));
    return 'http://127.0.0.1:${server.port}/app.apk';
  }

  final apkBytes = Uint8List(1024 * 1024 + 1)
    ..setRange(0, 4, [0x50, 0x4b, 0x03, 0x04]);

  test('only known import copies, demo partials and HTTP files count',
      () async {
    final copy = File('${directory.path}/file_picker/1760000000000/file.json');
    final keep = File('${directory.path}/file_picker/other/settings.json');
    final http = File('${directory.path}/WebView/Default/HTTP Cache/data');
    final storage =
        File('${directory.path}/WebView/Default/Local Storage/data');
    final demo = await DemoLoader.file;
    final partial = File('${demo.path}.part');
    for (final file in [copy, keep, http, storage, demo, partial]) {
      await file.parent.create(recursive: true);
      await file.writeAsString('abc');
    }
    expect(await CacheUsage.read(), 9);
    await TransferCache.guard.use(() async {
      await TransferCache.clear();
      expect(await copy.exists(), isTrue);
    });
    await TransferCache.clear();
    await DemoLoader.clearPartial();
    expect(await CacheUsage.read(), 3);
    expect(await copy.exists(), isFalse);
    expect(await partial.exists(), isFalse);
    for (final file in [keep, http, storage, demo]) {
      expect(await file.readAsString(), 'abc');
    }
  });

  test('manual cleanup protects live panel roots and arbitrary preferences',
      () async {
    final dir = await Directory('${directory.path}/zashboard/v3.20.0')
        .create(recursive: true);
    final file = await File('${dir.path}/index.html').writeAsString('index');
    final server = FileHttpServer(dir.path);
    await server.start();
    addTearDown(server.close);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('webpanel_path', directory.path);
    await WebPanelService.getInstalledPath();
    await WebPanelService.cleanupTemporaryFiles();
    expect(await file.exists(), isTrue);
    await server.close();
    await WebPanelService.cleanupTemporaryFiles();
    expect(await file.exists(), isFalse);
    expect(await directory.exists(), isTrue);
  });

  test('manual cleanup removes idle retryable APK and both markers', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('cached_apk_tag', 'v99.9.9');
    await prefs.setString('cached_apk_url', 'url');
    final file =
        await File('${directory.path}/proxly_update.apk').writeAsString('apk');
    await updates.clearCachedApk();
    expect(await file.exists(), isFalse);
    expect(prefs.containsKey('cached_apk_tag'), isFalse);
    expect(prefs.containsKey('cached_apk_url'), isFalse);
  });

  test('cache estimate includes panel staging and the idle installer',
      () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final cache = Directory('${directory.path}/cache');
    await cache.create();
    messenger.setMockMethodCallHandler(
        pathChannel,
        (call) async => call.method == 'getTemporaryDirectory'
            ? cache.path
            : directory.path);
    final archive = File('${directory.path}/zashboard/download.zip');
    await archive.parent.create();
    await archive.writeAsString('data');
    await File('${cache.path}/proxly_update.apk').writeAsString('cache');
    await File('${cache.path}/web-cache').writeAsString('web');
    expect(await CacheUsage.read(), 9);
    await WebPanelService.cleanupTemporaryFiles();
    expect(await CacheUsage.read(), 5);
    expect(await File('${cache.path}/web-cache').exists(), isTrue);
  });

  test('APK streams to disk, verifies its digest and reuses the cache',
      () async {
    var requests = 0;
    final url = await serve((request) {
      requests++;
      request.response
        ..headers.contentType = ContentType.binary
        ..contentLength = apkBytes.length
        ..add(apkBytes);
      unawaited(request.response.close());
    });
    final progress = <double>[];
    final digest = sha256.convert(apkBytes).toString();
    final file = await updates.downloadApk(
        url, 'v26.8.3', digest, progress.add, cancelled);
    expect(await file.readAsBytes(), orderedEquals(apkBytes));
    expect(await updates.cachedApkBytes(), apkBytes.length);
    expect(progress.last, 1);
    expect(await updates.downloadApk(url, 'v26.8.3', digest, (_) {}, cancelled),
        isA<File>());
    expect(requests, 1);
  });

  for (final sendBody in [false, true]) {
    test('APK cancellation aborts stalled ${sendBody ? 'body' : 'headers'}',
        () async {
      final ready = Completer<void>();
      var requests = 0;
      final url = await serve((request) {
        requests++;
        if (sendBody) {
          request.response
            ..bufferOutput = false
            ..headers.contentType = ContentType.binary
            ..add(apkBytes.sublist(0, 1024));
          unawaited(request.response.flush().catchError((_) {}));
        } else {
          ready.complete();
        }
      });
      final operation = updates.downloadApk(url, 'v26.8.3', '0' * 64, (_) {
        if (!ready.isCompleted) ready.complete();
      }, cancelled);
      final failure = expectLater(operation.timeout(const Duration(seconds: 3)),
          throwsA(allOf(isException, isNot(isA<TimeoutException>()))));
      await ready.future.timeout(const Duration(seconds: 2));
      final active = File('${directory.path}/proxly_update.apk');
      final existed = await active.exists();
      expect(await updates.cachedApkBytes(), 0);
      await updates.clearCachedApk();
      expect(await active.exists(), existed);
      cancelled.value = true;
      await failure;
      expect(requests, 1);
      expect(
          await File('${directory.path}/proxly_update.apk').exists(), isFalse);
      expect(
          (await SharedPreferences.getInstance()).getString('cached_apk_tag'),
          isNull);
    });
  }

  test('APK digest mismatch removes partial installer and keeps user files',
      () async {
    final keep =
        await File('${directory.path}/keep.yaml').writeAsString('keep');
    final url = await serve((request) {
      request.response.add(apkBytes);
      unawaited(request.response.close());
    });
    await expectLater(
        updates.downloadApk(url, 'v26.8.3', '0' * 64, (_) {}, cancelled),
        throwsException);
    expect(await File('${directory.path}/proxly_update.apk').exists(), isFalse);
    expect(await keep.readAsString(), 'keep');
  });

  test('missing or malformed digests fail before starting either download',
      () async {
    for (final value in [null, 'bad']) {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await expectLater(
          updates.downloadApk('invalid', 'v26.11.0', value, (_) {}, cancelled),
          throwsFormatException);
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await expectLater(
          updates.downloadIpa('invalid', 'v26.11.0', value, (_) {}, cancelled),
          throwsFormatException);
    }
  });

  test('already cancelled download does not return or delete a cached APK',
      () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('cached_apk_tag', 'v26.8.3');
    final apk = await File('${directory.path}/proxly_update.apk')
        .writeAsBytes(apkBytes);
    cancelled.value = true;
    await expectLater(
        updates.downloadApk('http://127.0.0.1:1/app.apk', 'v26.8.3', '0' * 64,
            (_) => fail('Cancelled download reported progress'), cancelled),
        throwsException);
    expect(await apk.readAsBytes(), orderedEquals(apkBytes));
  });

  final ipaBytes = ZipEncoder().encode(Archive()
    ..addFile(ArchiveFile(
        'Payload/Runner.app/Info.plist', 5, utf8.encode('plist'))))!;

  test('IPA is saved in Documents/Downloads and reused with a matching digest',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    var requests = 0;
    final url = await serve((request) {
      requests++;
      request.response
        ..headers.contentType = ContentType('application', 'x-itunes-ipa')
        ..contentLength = ipaBytes.length
        ..add(ipaBytes);
      unawaited(request.response.close());
    });
    final digest = sha256.convert(ipaBytes).toString();
    final progress = <double>[];
    final file = await updates.downloadIpa(
        url, 'v26.11.0', digest, progress.add, cancelled);
    expect(file.path, '${documents.path}/Downloads/Proxly-iOS-26.11.ipa');
    expect(await file.readAsBytes(), orderedEquals(ipaBytes));
    expect(progress.last, 1);
    expect(
      (await updates.downloadIpa(url, 'v26.11.0', digest, (_) {}, cancelled))
          .path,
      file.path,
    );
    expect(requests, 1);
    expect(await directory.list().toList(), hasLength(1));
  });

  test('failed IPA verification preserves the previous file and cleans staging',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final saved = File('${documents.path}/Downloads/Proxly-iOS-26.11.1.ipa');
    await saved.parent.create(recursive: true);
    await saved.writeAsString('previous file');
    final url = await serve((request) {
      request.response.add(ipaBytes);
      unawaited(request.response.close());
    });
    await expectLater(
      updates.downloadIpa(url, 'v26.11.1', '0' * 64, (_) {}, cancelled),
      throwsException,
    );
    expect(await saved.readAsString(), 'previous file');
    expect(await directory.list().toList(), hasLength(1));
  });

  test('cancelling a stalled IPA download keeps partial files out of Files',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final ready = Completer<void>();
    final url = await serve((request) {
      request.response
        ..bufferOutput = false
        ..headers.contentType = ContentType.binary
        ..add(ipaBytes);
      unawaited(request.response.flush().catchError((_) {}));
    });
    final download = updates.downloadIpa(url, 'v26.11.1', '0' * 64, (_) {
      if (!ready.isCompleted) ready.complete();
    }, cancelled);
    final failure = expectLater(download.timeout(const Duration(seconds: 3)),
        throwsA(allOf(isException, isNot(isA<TimeoutException>()))));
    await ready.future.timeout(const Duration(seconds: 2));
    expect(await documents.exists(), isFalse);
    final activeStages = await directory.list().toList();
    expect(activeStages, hasLength(1));
    await updates.cleanupIpaTemporaryFiles();
    expect(await activeStages.single.exists(), isTrue);
    cancelled.value = true;
    await failure;
    expect(await directory.list().toList(), isEmpty);
  });

  test('IPA cleanup removes abandoned stages and keeps saved installers',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final saved = File('${documents.path}/Downloads/Proxly-iOS-26.13.1.ipa');
    await saved.parent.create(recursive: true);
    await saved.writeAsBytes(ipaBytes);
    final partial =
        File('${directory.path}/proxly-ipa-abandoned/Proxly-iOS-26.13.2.ipa');
    await partial.parent.create();
    await partial.writeAsString('part');
    final other = File('${directory.path}/proxly-ipa-other/notes.txt');
    await other.parent.create();
    await other.writeAsString('keep');

    expect(await updates.abandonedIpaBytes(), 4);
    await updates.cleanupIpaTemporaryFiles();
    expect(await updates.abandonedIpaBytes(), 0);
    expect(await partial.parent.exists(), isFalse);
    expect(await other.readAsString(), 'keep');
    expect(await saved.readAsBytes(), ipaBytes);
  });

  Future<void> installPanel(Stream<List<int>> stream, String digest,
      {int? contentLength}) {
    return http.runWithClient(
      () => WebPanelService.downloadAndInstall(
        WebPanelVersionInfo(
            tag: 'v3.30.0',
            downloadUrl:
                'https://github.com/Zephyruso/zashboard/releases/download/v3.30.0/dist.zip',
            sha256: digest),
        (_) {},
      ),
      () => MockClient.streaming((request, body) async =>
          http.StreamedResponse(stream, 200, contentLength: contentLength)),
    );
  }

  test('panel download pauses its producer while writing and installs intact',
      () async {
    final content = utf8.encode('<html>panel</html>');
    final zip = ZipEncoder().encode(Archive()
      ..addFile(ArchiveFile('index.html', content.length, content)))!;
    var pauses = 0;
    var offset = 0;
    late StreamController<List<int>> source;
    void emit() {
      // The producer resumes only after the previous byte reached the file.
      expect(File('${directory.path}/zashboard/download.zip').lengthSync(),
          offset);
      if (offset == zip.length) {
        unawaited(source.close());
      } else {
        source.add([zip[offset++]]);
      }
    }

    source = StreamController<List<int>>(
      onListen: emit,
      onPause: () => pauses++,
      onResume: emit,
    );
    await installPanel(source.stream, sha256.convert(zip).toString(),
        contentLength: zip.length);
    expect(pauses, greaterThan(1));
    expect(
        await File('${directory.path}/zashboard/v3.30.0/index.html')
            .readAsString(),
        '<html>panel</html>');
    expect(await File('${directory.path}/zashboard/download.zip').exists(),
        isFalse);
    expect(
        (await SharedPreferences.getInstance()).getString('webpanel_version'),
        'v3.30.0');
  });

  test('panel file-open failure preserves unrelated files at the cache path',
      () async {
    final occupied = await Directory('${directory.path}/zashboard/download.zip')
        .create(recursive: true);
    final keep = await File('${occupied.path}/keep.yaml').writeAsString('keep');
    await expectLater(installPanel(Stream.value([1, 2, 3]), '0' * 64),
        throwsA(isA<FileSystemException>()));
    expect(await keep.readAsString(), 'keep');
  });

  for (final failure in ['stream', 'size', 'digest']) {
    test('panel $failure failure cleans download and preserves installed data',
        () async {
      final old = await Directory('${directory.path}/installed').create();
      final index = await File('${old.path}/index.html').writeAsString('old');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('webpanel_path', old.path);
      await prefs.setString('webpanel_version', 'v3.29.2');
      Stream<List<int>> chunks() async* {
        yield [1, 2, 3];
        if (failure == 'stream') throw const HttpException('interrupted');
        if (failure == 'size') {
          final chunk = Uint8List(1024 * 1024);
          for (var i = 0; i < 50; i++) {
            yield chunk;
          }
        }
      }

      await expectLater(installPanel(chunks(), '0' * 64), throwsException);
      expect(await File('${directory.path}/zashboard/download.zip').exists(),
          isFalse);
      expect(await index.readAsString(), 'old');
      expect(prefs.getString('webpanel_path'), old.path);
      expect(prefs.getString('webpanel_version'), 'v3.29.2');
    });
  }

  test('manual cleanup includes obsolete backups and protects active paths',
      () async {
    final base = await Directory('${directory.path}/zashboard').create();
    final stage = await Directory('${base.path}/v3.30.0.staging').create();
    await File('${stage.path}/partial.js').writeAsString('partial');
    final keep = await Directory('${base.path}/v3.29.1.backup').create();
    await File('${keep.path}/index.html').writeAsString('backup');
    final active = await Directory('${base.path}/v3.29.2.staging').create();
    await (await SharedPreferences.getInstance())
        .setString('webpanel_path', active.path);
    final yaml = await File('${base.path}/keep.yaml').writeAsString('keep');
    final zip =
        await File('${base.path}/download.zip').writeAsString('partial');
    expect(await WebPanelService.temporaryFilesSize(), 20);
    await WebPanelService.cleanupTemporaryFiles();
    expect(await WebPanelService.temporaryFilesSize(), 0);
    expect(await stage.exists(), isFalse);
    expect(await zip.exists(), isFalse);
    expect(await keep.exists(), isFalse);
    expect(await active.exists(), isTrue);
    expect(await yaml.readAsString(), 'keep');
  });

  test('background extraction rejects traversal before installing resources',
      () async {
    final data = utf8.encode('unsafe');
    final zip = ZipEncoder().encode(
        Archive()..addFile(ArchiveFile('../escape.html', data.length, data)))!;
    await expectLater(
        installPanel(Stream.value(zip), sha256.convert(zip).toString()),
        throwsA(isA<FormatException>()));
    expect(await File('${directory.path}/zashboard/escape.html').exists(),
        isFalse);
    expect((await SharedPreferences.getInstance()).getString('webpanel_path'),
        isNull);
  });
}
