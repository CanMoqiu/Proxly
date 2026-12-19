import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proxly/widgets/app_popup.dart';

void main() {
  testWidgets('enabled settings sorting uses digits, letters and full pinyin',
      (tester) async {
    late BuildContext owner;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      owner = context;
      return const Scaffold();
    })));
    final result = AppPopup.sheet<int>(
      context: owner,
      builder: (_) => const AppOptionsSheet<int>(
        title: 'Options',
        sortByLabel: true,
        selectedValue: 5,
        options: [
          AppSheetOption(value: 1, label: '廣州B'),
          AppSheetOption(value: 2, label: 'A12'),
          AppSheetOption(value: 3, label: '２'),
          AppSheetOption(value: 4, label: '🇨🇳 广州'),
          AppSheetOption(value: 5, label: 'a1'),
          AppSheetOption(value: 6, label: '10'),
          AppSheetOption(value: 7, label: '廣州'),
        ],
      ),
    );
    await tester.pumpAndSettle();
    final rows = tester.widgetList<ListTile>(find.byType(ListTile)).toList();
    expect(rows.map((row) => (row.title! as Text).data),
        ['10', '２', 'a1', 'A12', '🇨🇳 广州', '廣州', '廣州B']);
    expect(rows.singleWhere((row) => row.selected).title,
        isA<Text>().having((text) => text.data, 'label', 'a1'));
    await tester.tap(find.text('廣州'));
    await tester.pumpAndSettle();
    expect(await result, 7);
  });

  testWidgets('node choices keep the controller order by default',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: AppOptionsSheet<String>(
          title: '节点组',
          selectedValue: 'A1',
          options: [
            AppSheetOption(value: 'Z10', label: 'Z10'),
            AppSheetOption(value: 'A1', label: 'A1'),
            AppSheetOption(value: '广州', label: '广州'),
            AppSheetOption(value: '北京', label: '北京'),
          ],
        ),
      ),
    ));
    final rows = tester.widgetList<ListTile>(find.byType(ListTile));
    expect(rows.map((row) => (row.title! as Text).data),
        ['Z10', 'A1', '广州', '北京']);
    expect((rows.singleWhere((row) => row.selected).title! as Text).data, 'A1');
  });

  testWidgets('short download content keeps a usable dialog width',
      (tester) async {
    tester.view.physicalSize = const Size(390, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: AppDialog(
                title: Text('26.9'),
                content: Column(mainAxisSize: MainAxisSize.min, children: [
                  LinearProgressIndicator(value: .5),
                  Text('50%')
                ]),
                actions: []))));
    expect(tester.getSize(find.byType(LinearProgressIndicator)).width,
        greaterThan(280));
    expect(tester.takeException(), isNull);
  });
  Widget options() => const AppOptionsSheet<int>(
        title: 'Choose an action',
        selectedValue: 1,
        options: [
          AppSheetOption(value: 1, label: 'Current'),
          AppSheetOption(value: 2, label: 'Next'),
          AppSheetOption(value: 3, label: 'Unavailable', enabled: false),
        ],
      );

  testWidgets(
      'duplicate opens return cancellation and selection waits for exit',
      (tester) async {
    late BuildContext owner;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      owner = context;
      return const Scaffold();
    })));
    final first =
        AppPopup.sheet<int>(context: owner, builder: (_) => options());
    expect(await AppPopup.sheet<int>(context: owner, builder: (_) => options()),
        isNull);
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, 'Current'))
            .selected,
        isTrue);
    await tester.tap(find.text('Unavailable'));
    await tester.pumpAndSettle();
    expect(find.byType(AppOptionsSheet<int>), findsOneWidget);
    bool finished = false;
    first.then((_) => finished = true);
    final choose =
        tester.widget<ListTile>(find.widgetWithText(ListTile, 'Next')).onTap!;
    choose();
    choose();
    await tester.pump(const Duration(milliseconds: 30));
    expect(finished, isFalse);
    await tester.pumpAndSettle();
    expect(await first, 2);
    expect(find.byType(Scaffold), findsOneWidget);
    expect(
        find.byType(AppOptionsSheet<int>, skipOffstage: false), findsNothing);

    final confirmation = AppPopup.dialog<bool>(
        context: owner,
        builder: (context) => AppDialog(
                title: const Text('Confirm action'),
                content: const Text('Continue?'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Continue')),
                ]));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(await confirmation, isTrue);
  });

  for (final dismissal in ['barrier', 'back', 'drag']) {
    testWidgets('$dismissal cancels selection without applying a value',
        (tester) async {
      int? result;
      bool finished = false;
      await tester.pumpWidget(MaterialApp(
          home: Builder(
              builder: (context) => Scaffold(
                  body: TextButton(
                      onPressed: () async {
                        result = await AppPopup.sheet<int>(
                            context: context, builder: (_) => options());
                        finished = true;
                      },
                      child: const Text('Open'))))));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      switch (dismissal) {
        case 'barrier':
          await tester.tapAt(const Offset(10, 10));
        case 'back':
          await tester.binding.handlePopRoute();
        case 'drag':
          await tester.fling(
              find.text('Choose an action'), const Offset(0, 500), 1500);
      }
      await tester.pumpAndSettle();
      expect(finished, isTrue);
      expect(result, isNull);
    });
  }

  testWidgets('root security prompt is not blocked by an owning page popup',
      (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    late BuildContext owner;
    await tester.pumpWidget(MaterialApp(
        navigatorKey: navigator,
        home: Builder(builder: (context) {
          owner = context;
          return const Scaffold();
        })));
    final outer = AppPopup.dialog<void>(
        context: owner,
        builder: (_) => const AppDialog(
            title: Text('Operation'), content: Text('Waiting'), actions: []));
    await tester.pumpAndSettle();
    final security = AppPopup.dialog<bool>(
        context: navigator.currentContext!,
        barrierDismissible: false,
        builder: (context) => AppDialog(
                title: const Text('Identity'),
                content: const Text('Fingerprint'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Trust'))
                ]));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Identity'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(await security, isNull);
    expect(find.text('Operation'), findsOneWidget);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    await outer;
  });

  testWidgets(
      'long content and three actions fit a small screen with large text',
      (tester) async {
    tester.view.physicalSize = const Size(320, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.8)),
            child: child!),
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () => AppPopup.dialog<void>(
                        context: context,
                        builder: (context) => AppDialog(
                                title: const Text('Save changes?'),
                                content: Text(List.filled(
                                        30, 'Unsaved configuration content.')
                                    .join('\n')),
                                actions: [
                                  for (final label in [
                                    'Keep editing',
                                    'Discard changes',
                                    'Save and continue'
                                  ])
                                    TextButton(
                                        onPressed: () => Navigator.pop(context),
                                        child: Text(label))
                                ])),
                    child: const Text('Open'))))));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.text('Save changes?'), findsNothing);
  },
      variant:
          TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}));
}
