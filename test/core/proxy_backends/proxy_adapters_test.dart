import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:proxly/features/passwall/passwall_panel.dart';
import 'package:proxly/l10n/app_locale.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:proxly/core/proxy_backends/native_proxy_adapter.dart';
import 'package:proxly/core/proxy_backends/passwall_adapter.dart';
import 'package:proxly/core/proxy_backends/runtime_log.dart';
import 'package:proxly/core/proxy_backends/sing_box_service.dart';
import 'package:proxly/services/ssh_service.dart';
import 'package:proxly/services/clash_host_validator.dart';
import 'package:proxly/services/connection_settings_store.dart';
import 'package:proxly/services/router_tool.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final store = ConnectionSettingsStore.instance;
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final credentials = <String, String>{};

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    credentials.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      final key = (call.arguments as Map)['key'] as String;
      if (call.method == 'read') return credentials[key];
      if (call.method == 'write') {
        credentials[key] = (call.arguments as Map)['value'] as String;
      }
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<int> connect(RouterTool tool) async {
    await store.saveDevice(
      name: 'Router',
      host: 'router.local:9090',
      token: 'test',
      sshPassword: '',
      sshPort: 22,
      routerTool: tool,
    );
    return store.deviceGeneration;
  }

  test('sing-box maintenance checks identity and sends authenticated requests',
      () async {
    final generation = await connect(RouterTool.singBox);
    final calls = <String>[];
    var version = 'sing-box 1.14.0';
    final adapter = SingBoxProxyAdapter(
        clientFactory: () => MockClient((request) async {
              expect(request.headers['Authorization'], 'Bearer test');
              expect(request.followRedirects, isFalse);
              if (request.url.path == '/version') {
                return _response({'version': version, 'meta': true});
              }
              calls.add('${request.method} ${request.url.path}');
              return http.Response('', 204);
            }));
    await adapter.flushDns(generation);
    await adapter.flushFakeIp(generation);
    await adapter.closeConnections(generation);
    expect(calls, [
      'POST /cache/dns/flush',
      'POST /cache/fakeip/flush',
      'DELETE /connections'
    ]);
    version = 'Mihomo';
    await expectLater(
        adapter.closeConnections(generation), throwsFormatException);
    expect(calls, hasLength(3));
    expect(RouterTool.singBox.supportsServiceRestart, isTrue);
    expect(RouterTool.generic.supportsServiceRestart, isFalse);
  });

  testWidgets('PassWall actions survive a confirmation route covering Home',
      (tester) async {
    SharedPreferences.setMockInitialValues(
        {'app_language': 'en', 'clear_openclash_log_on_restart': true});
    await AppLocaleController.instance.load();
    final adapter = _PanelAdapter();
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                body: PassWallPanel(
                    active: ModalRoute.isCurrentOf(context)!,
                    generation: 1,
                    adapter: adapter)))));
    await tester.pumpAndSettle();
    for (final label in ['Cancel', 'Restart', 'Stop', 'Start']) {
      await tester.tap(find
          .text(label == 'Cancel' ? 'Restart PassWall' : '$label PassWall'));
      await tester.pumpAndSettle();
      expect(
          find.text('The proxy runtime log will be cleared first.'),
          label == 'Cancel' || label == 'Restart'
              ? findsOneWidget
              : findsNothing);
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(adapter.actions,
        [PassWallAction.restart, PassWallAction.stop, PassWallAction.start]);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 7));
  });

  test('manual restart only targets the runtime logs cleared by LuCI', () {
    expect(RuntimeLog.files(RouterTool.openClash), ['/tmp/openclash.log']);
    expect(RuntimeLog.files(RouterTool.nikki),
        ['/var/log/nikki/app.log', '/var/log/nikki/core.log']);
    expect(RuntimeLog.files(RouterTool.passWall), ['/tmp/log/passwall.log']);
    expect(RuntimeLog.cleanup(RouterTool.singBox), isEmpty);
    expect(RuntimeLog.cleanup(RouterTool.generic), isEmpty);
    for (final action in PassWallAction.values) {
      expect(PassWallAdapter.command(action),
          isNot(contains('/tmp/log/passwall.log')));
      final cmd = PassWallAdapter.command(action, clearRuntimeLog: true);
      expect(cmd.contains('/tmp/log/passwall.log'),
          action == PassWallAction.restart);
    }
  });

  test('unconfirmed operations cannot establish a successful restart', () {
    const result = SshCommandResult(
        stdout: '', stderr: '', exitCode: null, exitSignal: null);
    expect(result.confirmed, isFalse);
    const output = 'confirmed=1\nenabled=1\nrunning=unknown\n';
    expect(PassWallStatus.parse(output).known, isFalse);
    for (final action in PassWallAction.values) {
      expect(() => PassWallAdapter.verify(action, output), throwsStateError);
    }
    final script = SingBoxService.restartCommand(9123);
    expect(script, startsWith('port=9123\n'));
    expect(script.indexOf(r'before="$(controller_pid)"'),
        lessThan(script.indexOf('/etc/init.d/sing-box restart')));
    expect(script, contains(r'[ "$after" != "$before" ]'));
    expect(() => SingBoxService.restartCommand(65536), throwsRangeError);
  });

  test('only hidden port errors can fall back to the saved endpoint', () {
    const host = 'router.local';
    expect(
        ClashHostValidator.connectionEndpoint(host, '65536', sshOnly: false)
            .error,
        isNotNull);
    expect(
        ClashHostValidator.connectionEndpoint(host, '65536',
                sshOnly: true, savedPort: '9001')
            .address,
        'router.local:9001');
    expect(
        ClashHostValidator.connectionEndpoint(host, '9002',
                sshOnly: true, savedPort: '9001')
            .address,
        'router.local:9002');
    expect(
        ClashHostValidator.connectionEndpoint('8.8.8.8', '65536', sshOnly: true)
            .error,
        isNotNull);
  });

  test('PassWall verifies service state and never repeats the command', () {
    for (final action in PassWallAction.values) {
      final command = PassWallAdapter.command(action);
      expect(command, contains('action=${action.name}\n'));
      expect('/etc/init.d/passwall "'.allMatches(command), hasLength(1));
      final running = action != PassWallAction.stop;
      final output = 'enabled=1\nrunning=${running ? 1 : 0}\n';
      expect(PassWallAdapter.verify(action, 'confirmed=1\n$output').running,
          running);
      expect(() => PassWallAdapter.verify(action, output), throwsStateError);
      expect(
          () => PassWallAdapter.verify(
              action, 'confirmed=1\nenabled=1\nrunning=${running ? 0 : 1}'),
          throwsStateError);
    }
  });

  test('sing-box switches only modes advertised by this device', () async {
    final generation = await connect(RouterTool.singBox);
    var mode = 'Rule';
    var writes = 0;
    final adapter = SingBoxProxyAdapter(
        clientFactory: () => MockClient(
              (request) async {
                expect(request.followRedirects, isFalse);
                expect(request.headers['Authorization'], 'Bearer test');
                switch ((request.method, request.url.path)) {
                  case ('GET', '/version'):
                    return _response(
                        {'meta': true, 'version': 'sing-box 1.13.0'});
                  case ('GET', '/configs'):
                    return _response({
                      'mode': mode,
                      'mode-list': ['Rule', 'Work']
                    });
                  case ('GET', '/proxies'):
                    return _response({
                      'proxies': {
                        for (final group in ['Zulu', 'Alpha'])
                          group: {
                            'type': 'Selector',
                            'now': 'Z10',
                            'all': ['Z10', 'A1', '广州', '北京'],
                          },
                      },
                    });
                  case ('PATCH', '/configs'):
                    writes++;
                    mode = (jsonDecode(request.body) as Map)['mode'] as String;
                    return http.Response('', 204);
                  default:
                    fail('Unexpected request ${request.url.path}');
                }
              },
            ));
    final status = await adapter.load(generation);
    expect(status.modes, ['Rule', 'Work']);
    expect(status.groups.map((group) => group.name), ['Zulu', 'Alpha']);
    expect(status.groups.first.choices, ['Z10', 'A1', '广州', '北京']);
    await expectLater(adapter.setMode(generation, 'Direct'), throwsStateError);
    expect(writes, 0);
    await adapter.setMode(generation, 'Work');
    expect(writes, 1);
    expect(mode, 'Work');
  });

  test('Nikki switches its selector and checks the reported choice', () async {
    final generation = await connect(RouterTool.nikki);
    var selected = 'A';
    final adapter = NikkiProxyAdapter(
        clientFactory: () => MockClient(
              (request) async {
                if (request.url.path == '/version') {
                  return _response({'meta': true, 'version': 'v1.19.0'});
                }
                if (request.method == 'PUT') {
                  expect(request.url.pathSegments, ['proxies', '代理/测速']);
                  expect(jsonDecode(request.body), {'name': 'B'});
                  selected = 'B';
                  return http.Response('', 204);
                }
                expect(request.url.path, '/proxies');
                return _response({
                  'proxies': {
                    '代理/测速': {
                      'type': 'Selector',
                      'now': selected,
                      'all': ['A', 'B'],
                    },
                    'Automatic': {
                      'type': 'URLTest',
                      'now': 'A',
                      'all': ['A', 'B'],
                    },
                  },
                });
              },
            ));
    expect((await adapter.load(generation)).groups.single.selected, 'A');
    await adapter.select(generation, '代理/测速', 'B');
    expect((await adapter.load(generation)).groups.single.selected, 'B');
  });

  test('PassWall status distinguishes enabled from a running default proxy',
      () {
    final status = PassWallStatus.parse(
        'enabled=1\nrunning=0\nnode=Main = test\ncore=Xray\n');
    expect(status.enabled, isTrue);
    expect(status.running, isFalse);
    expect(status.node, 'Main = test');
    expect(status.core, 'Xray');
    expect(() => PassWallStatus.parse('enabled=1'), throwsFormatException);
    expect(RouterTool.passWall.supportsClashApi, isFalse);
    expect(RouterTool.nikki.supportsSshManagement, isTrue);
    expect(RouterTool.singBox.supportsSshManagement, isFalse);
  });

  test('Nikki uses the declared group order ahead of API map order', () async {
    final generation = await connect(RouterTool.nikki);
    var exposeOrder = true;
    final adapter = NikkiProxyAdapter(
      clientFactory: () => MockClient((request) async {
        switch (request.url.path) {
          case '/version':
            return _response({'meta': true, 'version': 'v1.19.0'});
          case '/proxies':
            return _response({
              'proxies': {
                for (final group in ['Alpha', 'GLOBAL', 'Zulu'])
                  group: {
                    'type': 'Selector',
                    'now': 'Node2',
                    'all': ['Node2', 'Node1'],
                  },
              },
            });
          case '/providers/proxies/default':
            return exposeOrder
                ? _response({
                    'proxies': [
                      {'name': 'DIRECT'},
                      {'name': 'Zulu'},
                      {'name': 'Alpha'},
                    ],
                  })
                : http.Response('', 404);
          default:
            fail('Unexpected request ${request.url.path}');
        }
      }),
    );
    final ordered = await adapter.load(generation);
    expect(
        ordered.groups.map((group) => group.name), ['Zulu', 'Alpha', 'GLOBAL']);
    expect(ordered.groups.first.choices, ['Node2', 'Node1']);
    exposeOrder = false;
    final fallback = await adapter.load(generation);
    expect(fallback.groups.map((group) => group.name),
        ['Alpha', 'GLOBAL', 'Zulu']);
  });
}

http.Response _response(Map<String, Object?> data) => http.Response.bytes(
      utf8.encode(jsonEncode(data)),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

class _PanelAdapter extends PassWallAdapter {
  final actions = <PassWallAction>[];
  @override
  Future<PassWallStatus> inspectActive(int generation) async => PassWallStatus(
      enabled: true,
      running: actions.lastOrNull != PassWallAction.stop,
      node: 'Local',
      core: 'Xray');
  @override
  Future<PassWallStatus> operate(int generation, PassWallAction action,
      {bool clearRuntimeLog = false}) async {
    expect(clearRuntimeLog, action == PassWallAction.restart);
    actions.add(action);
    return inspectActive(generation);
  }
}
