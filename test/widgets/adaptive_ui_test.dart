import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proxly/theme/appearance.dart';
import 'package:proxly/widgets/adaptive_ui.dart';
import 'package:proxly/widgets/navigation_glass.dart';
import 'package:proxly/widgets/sliding_selector.dart';

Widget _option(Key key, String label) {
  return Container(
    key: key,
    height: 40,
    alignment: Alignment.center,
    child: AdaptiveSingleLineText(label),
  );
}

Widget _testApp(Widget child) {
  return MaterialApp(
    home: Scaffold(
      body: Center(child: child),
    ),
  );
}

void main() {
  testWidgets('select aligns with the near edge and keeps the longest width',
      (tester) async {
    final original = Appearance.current.value;
    addTearDown(() => Appearance.current.value = original);
    Appearance.current.value =
        const Appearance(floating: true, glass: GlassLevel.strong);
    var outsideTaps = 0;
    var selected = 'a';
    await tester
        .pumpWidget(_testApp(StatefulBuilder(builder: (context, update) {
      AppSelect<String> select(String tooltip) => AppSelect<String>(
            value: selected,
            tooltip: tooltip,
            options: const {'a': 'A', 'b': 'Longest choice'},
            fitLongestOption: true,
            onChanged: (value) => update(() => selected = value),
          );
      return Column(mainAxisSize: MainAxisSize.min, children: [
        TextButton(
            onPressed: () => outsideTaps++, child: const Text('Outside')),
        SizedBox(
            width: 550,
            child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  select('Choose left'),
                  select('Choose right'),
                ])),
      ]);
    })));

    final left = find.byTooltip('Choose left');
    final right = find.byTooltip('Choose right');
    final menuItem = find.byType(MenuItemButton).first;
    final originalRight = tester.getRect(right);
    await tester.tap(left);
    await tester.pumpAndSettle();
    expect(tester.getRect(menuItem).left,
        closeTo(tester.getRect(left).left + 4, 1));
    final check = find.byIcon(Icons.check_rounded);
    expect(tester.widget<Icon>(check).color,
        Theme.of(tester.element(menuItem)).colorScheme.primary);
    expect(find.byType(NavigationGlass), findsNothing);
    await tester.tap(find.text('Outside'));
    await tester.pumpAndSettle();
    expect(outsideTaps, 0);
    expect(find.byType(MenuItemButton), findsNothing);

    await tester.tap(right);
    await tester.pumpAndSettle();
    expect(tester.getRect(menuItem).right, closeTo(originalRight.right - 4, 1));
    await tester.tap(find.text('Longest choice').last);
    await tester.pumpAndSettle();
    expect(selected, 'b');
    expect(tester.getRect(right), originalRight);
  });

  testWidgets('sliding selector only drags from its selected segment',
      (tester) async {
    var selected = 0;
    const marker = Key('selected-slider');
    await tester
        .pumpWidget(_testApp(StatefulBuilder(builder: (context, update) {
      return SizedBox(
          width: 270,
          height: 48,
          child: SlidingSelector(
            count: 3,
            selected: selected,
            onSelect: (index) => update(() => selected = index),
            activeColor: Colors.white,
            inactiveColor: Colors.black,
            indicatorBuilder: (_) =>
                const ColoredBox(key: marker, color: Colors.blue),
            itemBuilder: (index, color, _) =>
                Center(child: Text('Option $index')),
          ));
    })));
    final bounds = tester.getRect(find.byType(SlidingSelector));
    final first = Offset(bounds.left + 45, bounds.center.dy);
    final second = first + const Offset(90, 0);
    final third = second + const Offset(90, 0);
    final inactive = await tester.startGesture(second);
    await tester.pump(const Duration(milliseconds: 200));
    await inactive.moveTo(third);
    await tester.pump();
    expect(tester.getCenter(find.byKey(marker)), first);
    await inactive.up();
    await tester.pumpAndSettle();
    expect(selected, 0);

    final active = await tester.startGesture(first);
    await active.moveBy(const Offset(24, 0));
    await active.moveTo(second);
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.getCenter(find.byKey(marker)).dx, greaterThan(first.dx));
    expect(selected, 0);
    await active.up();
    await tester.pumpAndSettle();
    expect(selected, 1);
    await tester.tapAt(third);
    await tester.pumpAndSettle();
    expect(selected, 2);
  });

  testWidgets('adaptive content stretches only on wide landscape tablets',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.display.devicePixelRatio = 1;
    tester.view.display.size = const Size(1366, 900);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.display.resetSize();
      tester.view.display.resetDevicePixelRatio();
    });

    const contentKey = Key('adaptive-content');
    const app = AdaptiveContent(child: SizedBox.expand(key: contentKey));
    final content = find.byKey(contentKey);

    tester.view.physicalSize = const Size(1366, 900);
    await tester.pumpWidget(_testApp(app));
    expect(tester.getSize(content).width, 1366);

    tester.view.physicalSize = const Size(900, 1366);
    await tester.pumpAndSettle();
    expect(tester.getSize(content).width, 640);
    expect(tester.getTopLeft(content).dx, 130);

    tester.view.physicalSize = const Size(840, 720);
    await tester.pumpAndSettle();
    expect(tester.getSize(content).width, 640);
    expect(tester.getTopLeft(content).dx, 100);
  });

  testWidgets('option group stacks labels when horizontal space is too small',
      (tester) async {
    const firstKey = Key('first-option');
    const secondKey = Key('second-option');

    await tester.pumpWidget(
      _testApp(
        SizedBox(
          width: 220,
          child: AdaptiveOptionGroup(
            labels: const ['Follow system', 'Zashboard panel'],
            children: [
              _option(firstKey, 'Follow system'),
              _option(secondKey, 'Zashboard panel'),
            ],
          ),
        ),
      ),
    );

    expect(tester.getTopLeft(find.byKey(secondKey)).dy,
        greaterThan(tester.getTopLeft(find.byKey(firstKey)).dy));
  });

  testWidgets('option group remains horizontal when translated labels fit',
      (tester) async {
    const firstKey = Key('first-option');
    const secondKey = Key('second-option');

    await tester.pumpWidget(
      _testApp(
        SizedBox(
          width: 520,
          child: AdaptiveOptionGroup(
            labels: const ['Follow system', 'Zashboard panel'],
            children: [
              _option(firstKey, 'Follow system'),
              _option(secondKey, 'Zashboard panel'),
            ],
          ),
        ),
      ),
    );

    expect(tester.getTopLeft(find.byKey(secondKey)).dy,
        tester.getTopLeft(find.byKey(firstKey)).dy);
  });

  testWidgets('labeled input keeps title and description above the field',
      (tester) async {
    await tester.pumpWidget(
      _testApp(
        const SizedBox(
          width: 280,
          child: LabeledInputField(
            title: 'Controller address',
            description: 'Enter the address in IP:port format',
            titleColor: Colors.black,
            descriptionColor: Colors.grey,
            child: TextField(
              decoration: InputDecoration(hintText: 'IP:port'),
            ),
          ),
        ),
      ),
    );

    final titleY = tester.getTopLeft(find.text('Controller address')).dy;
    final descriptionY =
        tester.getTopLeft(find.text('Enter the address in IP:port format')).dy;
    final fieldY = tester.getTopLeft(find.byType(TextField)).dy;
    expect(titleY, lessThan(descriptionY));
    expect(descriptionY, lessThan(fieldY));

    expect(find.text('IP:port'), findsOneWidget);
  });

  testWidgets('adaptive labels remain complete single-line text',
      (tester) async {
    await tester.pumpWidget(
      _testApp(
        const SizedBox(
          width: 90,
          child: AdaptiveSingleLineText('Zashboard panel'),
        ),
      ),
    );

    final label = tester.widget<Text>(find.text('Zashboard panel'));
    expect(label.maxLines, 1);
    expect(label.softWrap, isFalse);
    expect(label.overflow, TextOverflow.visible);
  });

  testWidgets('marquee text stays plain when the label fits', (tester) async {
    await tester.pumpWidget(
      _testApp(
        const SizedBox(
          width: 240,
          child: AdaptiveMarqueeText('Provider A'),
        ),
      ),
    );

    expect(find.text('Provider A'), findsOneWidget);
    expect(find.byType(ClipRect), findsNothing);
  });

  testWidgets('marquee text scrolls only after the label overflows',
      (tester) async {
    await tester.pumpWidget(
      _testApp(
        const TickerMode(
          enabled: false,
          child: SizedBox(
            width: 40,
            child: AdaptiveMarqueeText(
              'Very long subscription provider name',
              gap: 16,
            ),
          ),
        ),
      ),
    );

    expect(find.byType(ClipRect), findsOneWidget);
    expect(find.text('Very long subscription provider name'), findsNWidgets(2));

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('marquee keeps the leading text visible during start delay',
      (tester) async {
    await tester.pumpWidget(
      _testApp(
        const SizedBox(
          width: 40,
          child: AdaptiveMarqueeText(
            'Very long subscription provider name',
            startDelay: Duration(seconds: 3),
          ),
        ),
      ),
    );
    await tester.pump();

    Finder marqueePosition() => find.descendant(
          of: find.byType(AdaptiveMarqueeText),
          matching: find.byType(Positioned),
        );

    expect(tester.widget<Positioned>(marqueePosition()).left, 0);
    await tester.pump(const Duration(milliseconds: 2900));
    expect(tester.widget<Positioned>(marqueePosition()).left, 0);
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.widget<Positioned>(marqueePosition()).left, lessThan(0));

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('theme selector matches settings switch behavior',
      (tester) async {
    var selectedMode = ThemeMode.system;

    await tester.pumpWidget(
      _testApp(
        StatefulBuilder(
          builder: (context, setState) => SizedBox(
            width: 300,
            child: ThemeModeSelector(
              mode: selectedMode,
              isDark: false,
              lightLabel: 'Light',
              darkLabel: 'Dark',
              followSystemLabel: 'Follow system',
              onChanged: (mode) => setState(() => selectedMode = mode),
            ),
          ),
        ),
      ),
    );

    final systemSwitch = find.byKey(const ValueKey('theme_mode_system_switch'));
    expect(tester.widget<Switch>(systemSwitch).value, isTrue);

    await tester.tap(find.byKey(const ValueKey('theme_mode_dark')));
    await tester.pumpAndSettle();
    expect(selectedMode, ThemeMode.system);

    await tester.tap(systemSwitch);
    await tester.pumpAndSettle();
    expect(selectedMode, ThemeMode.light);
    expect(tester.widget<Switch>(systemSwitch).value, isFalse);

    await tester.tap(find.byKey(const ValueKey('theme_mode_dark')));
    await tester.pumpAndSettle();
    expect(selectedMode, ThemeMode.dark);
  });
}
