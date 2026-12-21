import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proxly/widgets/app_bottom_navigation_bar.dart';
import 'package:proxly/widgets/app_buttons.dart';
import 'package:proxly/widgets/app_popup.dart';

void main() {
  testWidgets(
    'shared Android and iOS controls have silent visual feedback',
    verifyButtonFeedback,
    variant:
        TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS}),
  );

  testWidgets('loading blocks action, icon and row callbacks', (tester) async {
    var activations = 0;
    void activate() => activations++;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            AppActionButton(
              loading: true,
              loadingLabel: 'Saving',
              onPressed: activate,
              child: const Text('Save'),
            ),
            AppIconButton(
              loading: true,
              onPressed: activate,
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh),
            ),
            AppSheetOptionTile(
              label: 'Import',
              selected: true,
              loading: true,
              onTap: activate,
            ),
          ],
        ),
      ),
    ));

    final action = find.byType(FilledButton);
    final icon = find.byType(IconButton);
    final row = find.byType(ListTile);
    expect(tester.widget<FilledButton>(action).onPressed, isNull);
    expect(tester.widget<IconButton>(icon).onPressed, isNull);
    expect(tester.widget<ListTile>(row).selected, isTrue);
    expect(tester.widget<ListTile>(row).enabled, isFalse);
    expect(find.byType(CircularProgressIndicator), findsNWidgets(3));
    for (final target in [action, icon, row, action]) {
      await tester.tap(target);
    }
    expect(activations, 0);
  });

  testWidgets('icon action keeps its target and label position while busy',
      (tester) async {
    Future<void> show({required bool loading}) => tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: Center(
              child: AppActionButton(
                onPressed: () {},
                loading: loading,
                icon: const Icon(Icons.refresh),
                child: const Text('Refresh'),
              ),
            ),
          ),
        ));

    await show(loading: false);
    final action = find.byType(FilledButton);
    final label = find.text('Refresh');
    final hitArea = tester.getRect(action);
    final labelPosition = tester.getCenter(label);
    expect(hitArea.height, greaterThanOrEqualTo(48));
    await show(loading: true);
    await tester.pump();
    expect(tester.getRect(action), hitArea);
    expect(tester.getCenter(label), labelPosition);
    expect(tester.widget<FilledButton>(action).onPressed, isNull);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });
}

Future<void> verifyButtonFeedback(WidgetTester tester) async {
  final feedback = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'SystemSound.play' ||
        call.method == 'HapticFeedback.vibrate') {
      feedback.add(call.method);
    }
    return null;
  });
  addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

  // Positive control verifies that the platform feedback recorder is live.
  await SystemSound.play(SystemSoundType.click);
  expect(feedback, ['SystemSound.play']);
  feedback.clear();

  var activations = 0;
  var tab = 0;
  void activate() => activations++;
  await tester.pumpWidget(MaterialApp(
    home: StatefulBuilder(
      builder: (context, setState) => Scaffold(
        body: Column(
          children: [
            AppActionButton(onPressed: activate, child: const Text('Primary')),
            AppActionButton(
              variant: AppButtonVariant.secondary,
              onPressed: activate,
              child: const Text('Secondary'),
            ),
            AppActionButton(
              variant: AppButtonVariant.danger,
              onPressed: activate,
              child: const Text('Remove'),
            ),
            AppIconButton(
              onPressed: activate,
              tooltip: 'Refresh',
              icon: const Icon(Icons.refresh),
            ),
            AppSheetOptionTile(
              label: 'Selected option',
              selected: true,
              onTap: activate,
            ),
          ],
        ),
        bottomNavigationBar: AppBottomNavigationBar(
          currentIndex: tab,
          onTap: (next) => setState(() => tab = next),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();

  final primary = find.widgetWithText(FilledButton, 'Primary');
  final ink = tester.widget<InkWell>(
    find.descendant(of: primary, matching: find.byType(InkWell)),
  );
  final press = await tester.startGesture(tester.getCenter(primary));
  await tester.pump();
  expect(ink.statesController!.value, contains(WidgetState.pressed));
  await press.up();
  await tester.pumpAndSettle();

  for (final target in [
    find.text('Secondary'),
    find.text('Remove'),
    find.byTooltip('Refresh'),
    find.text('Selected option'),
    find.byIcon(Icons.settings_rounded),
  ]) {
    await tester.tap(target);
    await tester.pumpAndSettle();
  }
  expect(activations, 5);
  expect(tester.widget<ListTile>(find.byType(ListTile)).selected, isTrue);
  expect(
      tester
          .widget<BottomNavigationBar>(find.byType(BottomNavigationBar))
          .currentIndex,
      3);
  expect(feedback, isEmpty);
}
