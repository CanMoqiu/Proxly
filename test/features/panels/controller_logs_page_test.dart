import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proxly/features/panels/controller_logs_page.dart';
import 'package:proxly/l10n/app_locale.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _LogSocket extends Fake implements WebSocket {
  final frames = StreamController<dynamic>(sync: true);
  bool closed = false;

  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      frames.stream.listen(onData,
          onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  Future<void> close([int? code, String? reason]) async {
    closed = true;
    await frames.close();
  }
}

void main() {
  testWidgets('log pause drops incoming frames and clear keeps the live stream',
      (tester) async {
    SharedPreferences.setMockInitialValues({'app_language': 'zh_CN'});
    await AppLocaleController.instance.load();
    final socket = _LogSocket();
    await tester.pumpWidget(MaterialApp(
      home: ControllerLogsPage(openLogs: () async => socket),
    ));
    await tester.pumpAndSettle();

    Future<void> receive(String type, String message) async {
      socket.frames.add('{"type":"$type","payload":"$message"}');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    socket.frames.add('{"type":"warning","payload":"first warning"}');
    await tester.pump();
    expect(find.text('first warning'), findsOneWidget);
    await receive('error', 'second error');
    final warning = tester.widget<Text>(find.text('警告'));
    final error = tester.widget<Text>(find.text('错误'));
    expect(warning.style?.color, isNot(error.style?.color));
    expect(find.byType(Divider), findsOneWidget);
    await tester.tap(find.byTooltip('日志级别'));
    await tester.pumpAndSettle();
    expect(find.text('调试'), findsOneWidget);
    expect(find.text('跟踪'), findsNothing);
    expect(find.text('严重'), findsNothing);
    await tester.tap(find.byTooltip('暂停接收日志'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('暂停接收日志'), findsOneWidget);
    expect(find.byType(MenuItemButton), findsNothing);

    await tester.tap(find.byTooltip('暂停接收日志'));
    await tester.pumpAndSettle();
    await receive('debug', 'paused message');
    expect(find.text('paused message'), findsNothing);
    expect(find.text('first warning'), findsOneWidget);

    await tester.tap(find.byTooltip('清空当前日志'));
    await tester.pumpAndSettle();
    expect(find.text('first warning'), findsNothing);
    expect(find.text('已暂停接收日志'), findsOneWidget);
    expect(socket.closed, isFalse);

    await tester.tap(find.byTooltip('继续接收日志'));
    await tester.pumpAndSettle();
    await receive('info', 'fresh message');
    expect(find.text('信息'), findsOneWidget);
    expect(find.text('fresh message'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    expect(socket.closed, isTrue);
  });
}
