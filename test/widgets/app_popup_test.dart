import 'dart:async';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:proxly/theme/app_theme.dart';
import 'package:proxly/widgets/app_buttons.dart';
import 'package:proxly/l10n/app_locale.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proxly/widgets/app_popup.dart';

void main() {
  for (final dark in [false, true]) {
    testWidgets('dialog actions follow the control colors, dark=$dark',
        (tester) async {
      final theme = dark ? AppTheme.dark() : AppTheme.light();
      for (final variant in AppButtonVariant.values) {
        await tester.pumpWidget(MaterialApp(
            theme: theme,
            home: Scaffold(
                body: AppDialog(
              title: const Text('Title'),
              content: const Text('Content'),
              actions: [
                AppActionButton(
                    variant: variant, onPressed: () {}, child: const Text('OK'))
              ],
            ))));
        await tester.pumpAndSettle();
        Color? foreground(String label) => (tester
            .renderObject<RenderParagraph>(find.text(label))
            .text
            .style
            ?.color);
        expect(foreground('Title'), theme.colorScheme.onSurface);
        final button = tester.widget<ButtonStyleButton>(
            find.byWidgetPredicate((w) => w is ButtonStyleButton));
        for (final states in [
          <WidgetState>{},
          {WidgetState.disabled}
        ]) {
          expect(button.style!.backgroundColor!.resolve(states),
              Colors.transparent);
          expect(button.style!.shape!.resolve(states),
              AppControlLayout.buttonShape);
          expect(button.style!.side!.resolve(states), BorderSide.none);
        }
        if (variant == AppButtonVariant.caution) {
          expect(foreground('OK'), theme.colorScheme.restartAction.text);
        } else if (variant == AppButtonVariant.danger ||
            variant == AppButtonVariant.dangerText) {
          expect(foreground('OK'), theme.colorScheme.deleteAction.text);
        } else {
          expect(foreground('OK'), theme.colorScheme.primary);
        }
      }
    });
  }

  testWidgets('confirm before starting a single download and report progress',
      (tester) async {
    late BuildContext owner;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      owner = context;
      return const Scaffold();
    })));
    final done = Completer<int>();
    var calls = 0;
    Future<int?> present() => AppPopup.confirmDownload<int>(
          context: owner,
          title: 'Demo',
          packageName: 'OpenClash',
          bytes: 12440,
          download: (progress) {
            calls++;
            progress(.5);
            return done.future;
          },
        );
    final cancelled = present();
    await tester.pumpAndSettle();
    expect(find.text('OpenClash · 12.15 KiB'), findsOneWidget);
    await tester.tap(find.text(tr('取消')));
    await tester.pumpAndSettle();
    expect(await cancelled, isNull);
    expect(calls, 0);
    final result = present();
    await tester.pumpAndSettle();
    await tester.tap(find.text(tr('下载')));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<LinearProgressIndicator>(
                find.byType(LinearProgressIndicator))
            .value,
        .5);
    expect(find.text('50%'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AppDialog), findsOneWidget);
    done.complete(5);
    await tester.pumpAndSettle();
    expect(await result, 5);
    expect(calls, 1);
  });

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
    final divider = tester.getRect(find.byType(Divider));
    final title = tester.getRect(find.text('Options'));
    final handle = tester.getRect(
      find.byKey(const ValueKey('app_sheet_drag_handle')),
    );
    expect(title.left, closeTo(divider.left + 20, 0.01));
    expect(title.right, lessThan(handle.left));
    expect(handle.center.dx, closeTo(divider.center.dx, 0.01));
    expect(title.center.dy, closeTo(handle.center.dy, 0.01));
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
    final dividers = find.byType(Divider);
    expect(dividers, findsOneWidget);
    final header = tester.widget<Divider>(dividers.first);
    expect(header.thickness, 1);
    expect(header.indent ?? 0, 0);
    expect(tester.getTopLeft(find.text('节点组')).dx,
        closeTo(tester.getTopLeft(dividers.first).dx + 20, 0.01));
    expect(tester.getBottomLeft(find.text('节点组')).dy,
        lessThan(tester.getTopLeft(dividers.first).dy));
    final tiles = find.byType(ListTile);
    expect(tester.getBottomLeft(dividers.first).dy,
        lessThanOrEqualTo(tester.getTopLeft(tiles.first).dy));
    for (var index = 1; index < 4; index++) {
      expect(tester.getBottomLeft(tiles.at(index - 1)).dy,
          closeTo(tester.getTopLeft(tiles.at(index)).dy, 0.01));
    }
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
              find.byKey(const ValueKey('app_sheet_drag_handle')),
              const Offset(0, 500),
              1500);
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
