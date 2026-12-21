import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:proxly/features/demo/demo_loader.dart';

void main() {
  late File pack;
  setUp(() async {
    final dir = await Directory('build').createTemp('demo-test');
    pack = File('${dir.path}/demo');
    addTearDown(() => dir.delete(recursive: true));
  });
  test('reject corrupt or oversized downloads without installing', () async {
    for (final n in [12440, 12440 + 1]) {
      await http.runWithClient(() async {
        await expectLater(
            DemoLoader.install(destination: pack), throwsFormatException);
        expect(pack.parent.listSync(), isEmpty);
      },
          () => MockClient(
              (_) async => http.Response.bytes(List.filled(n, 0), 200)));
    }
  });
  test('uses only the pinned official package and reopens it offline',
      () async {
    final file = File('demo/openclash.proxlydemo');
    final bytes = await (file.existsSync() ? file : File('build/demo-v2.gz'))
        .readAsBytes();
    var requests = 0;
    await http.runWithClient(() async {
      await DemoLoader.install(destination: pack);
      expect(requests, 2);
      await DemoLoader.install(
          destination: pack, progress: (_) => fail('download repeated'));
      expect(DemoLoader.verify(await pack.readAsBytes()), isNotEmpty);
      expect(DemoLoader.instance.running, isFalse);
    },
        () => MockClient((req) async {
              if (++requests == 1) {
                expect(req.url.toString(), DemoLoader.url);
                return http.Response('', 404);
              }
              expect(req.url.toString(),
                  'https://raw.githubusercontent.com/CanMoqiu/Proxly/main/demo/openclash.proxlydemo');
              return http.Response.bytes(bytes, 200);
            }));
  },
      skip: !File('demo/openclash.proxlydemo').existsSync() &&
          !File('build/demo-v2.gz').existsSync());
}
