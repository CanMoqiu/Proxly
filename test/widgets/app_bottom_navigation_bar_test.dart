import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show AdaptiveGlass, GlassBodyMode;
import 'package:proxly/theme/app_theme.dart';
import 'package:proxly/theme/appearance.dart';
import 'package:proxly/widgets/tab_transition.dart';
import 'package:proxly/widgets/app_bottom_navigation_bar.dart';

void main() {
  testWidgets('shell shows a tab with its own toolbar without overlap',
      (tester) async {
    Widget shell(int index) => MaterialApp(
          home: TabTransition(
            index: index,
            motion: TabMotion.slide,
            stationaryTab: 1,
            children: const [
              Text('Home'),
              Text('Proxy'),
              Text('Connections'),
            ],
          ),
        );
    await tester.pumpWidget(shell(0));
    await tester.pumpWidget(shell(1));
    expect(find.text('Home'), findsNothing);
    expect(tester.getTopLeft(find.text('Proxy')), Offset.zero);
    await tester.pumpWidget(shell(2));
    expect(find.text('Proxy'), findsNothing);
    expect(tester.getTopLeft(find.text('Connections')), Offset.zero);
  });
  testWidgets('floating selector tracks drags and commits only on release',
      (tester) async {
    addTearDown(() => Appearance.current.value = const Appearance());
    for (final glass in GlassLevel.values) {
      for (final full in [true, false]) {
        Appearance.current.value = Appearance(floating: true, glass: glass);
        final changes = <int>[];
        var selected = 0;
        await tester.pumpWidget(MaterialApp(
            theme: full ? AppTheme.light() : AppTheme.dark(),
            home: StatefulBuilder(
                builder: (context, update) => Scaffold(
                    bottomNavigationBar: AppBottomNavigationBar(
                        currentIndex: selected,
                        showProxyTabs: full,
                        onTap: (i) {
                          changes.add(i);
                          update(() => selected = i);
                        })))));
        await tester.pumpAndSettle();
        final selector = find.byKey(const ValueKey('floating_tab_selector'));
        final home = tester.getCenter(find.byIcon(Icons.home_rounded));
        final settings = tester.getCenter(find.byIcon(Icons.settings_rounded));
        expect(tester.getCenter(selector).dx, closeTo(home.dx, 1));
        final originalSize = tester.getRect(selector).size;
        final drag = await tester.startGesture(home);
        await drag.moveBy(const Offset(24, 0));
        await drag.moveTo(Offset.lerp(home, settings, .65)!);
        await tester.pumpAndSettle();
        expect(tester.getCenter(selector).dx,
            closeTo(Offset.lerp(home, settings, .65)!.dx, 1));
        expect(changes, isEmpty);
        await drag.moveTo(settings);
        await tester.pumpAndSettle();
        expect(
            tester.getSize(selector).height, greaterThan(originalSize.height));
        await drag.up();
        await tester.pumpAndSettle();
        expect(changes, [3]);
        expect(tester.getCenter(selector).dx, closeTo(settings.dx, 1));
        final reverse = await tester.startGesture(settings);
        await reverse.moveBy(const Offset(-25, 0));
        await reverse.moveTo(home);
        await tester.pump();
        await reverse.cancel();
        await tester.pumpAndSettle();
        expect(changes, [3]);
        expect(tester.getCenter(selector).dx, closeTo(settings.dx, 1));
        await tester.dragFrom(settings, home - settings);
        await tester.pumpAndSettle();
        expect(changes, [3, 0]);
      }
    }
  });

  testWidgets('dock follows continuous motion and returns after overdrag',
      (tester) async {
    addTearDown(() => Appearance.current.value = const Appearance());
    Appearance.current.value = const Appearance(floating: true);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            bottomNavigationBar:
                AppBottomNavigationBar(currentIndex: 0, onTap: (_) {}))));
    await tester.pumpAndSettle();
    final lens = find.byKey(const ValueKey('floating_tab_selector'));
    final icon = find.byIcon(Icons.home_rounded).first;
    final home = tester.getCenter(icon);
    final drag = await tester.startGesture(home);
    await drag.moveBy(const Offset(22, 0));
    for (var i = 0; i < 12; i++) {
      await drag.moveBy(const Offset(9, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(tester.getCenter(lens).dx, greaterThan(home.dx + 65));
    expect(tester.getCenter(icon).dx, lessThan(home.dx));
    await drag.moveTo(home - const Offset(110, 0));
    await tester.pumpAndSettle();
    expect(tester.getCenter(icon).dx, lessThan(home.dx - 6));
    await drag.cancel();
    await tester.pumpAndSettle();
    expect(tester.getCenter(icon).dx, closeTo(home.dx, .1));
    expect(tester.getCenter(lens).dx, closeTo(home.dx, .1));
  });

  testWidgets('floating and glass bars retain safe areas and logical tabs',
      (tester) async {
    addTearDown(() => Appearance.current.value = const Appearance());
    for (final floating in [false, true]) {
      for (final glass in GlassLevel.values) {
        Appearance.current.value = Appearance(floating: floating, glass: glass);
        int? selected;
        await tester.pumpWidget(MaterialApp(
            theme: AppTheme.dark(),
            home: MediaQuery(
                data: const MediaQueryData(
                    padding: EdgeInsets.only(bottom: 34),
                    viewPadding: EdgeInsets.only(bottom: 34)),
                child: Scaffold(
                    bottomNavigationBar: AppBottomNavigationBar(
                        currentIndex: 0,
                        showProxyTabs: false,
                        onTap: (i) => selected = i)))));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('floating_tab_selector')),
            floating ? findsOneWidget : findsNothing);
        final enhanced = floating && glass == GlassLevel.strong;
        expect(find.byType(AdaptiveGlass),
            enhanced ? findsOneWidget : findsNothing);
        if (enhanced) {
          final pane = tester.widget<AdaptiveGlass>(find.byType(AdaptiveGlass));
          expect(pane.settings.bodyMode, GlassBodyMode.clear);
        } else {
          expect(
              find.byType(BackdropFilter),
              floating && glass == GlassLevel.gaussian
                  ? findsOneWidget
                  : findsNothing);
        }
        if (floating) {
          final targets = tester.widgetList<InkWell>(find.descendant(
              of: find.byType(AppBottomNavigationBar),
              matching: find.byType(InkWell)));
          expect(targets, hasLength(2));
          for (final target in targets) {
            expect(target.splashFactory, NoSplash.splashFactory);
            expect(target.highlightColor, Colors.transparent);
          }
        }
        expect(tester.getBottomLeft(find.byIcon(Icons.home_rounded)).dy,
            lessThanOrEqualTo(566));
        await tester.tap(find.byIcon(Icons.settings_rounded));
        expect(selected, 3);
        expect(tester.takeException(), isNull);
      }
    }
  });

  testWidgets(
      'motion preserves mounted pages and retires interrupted transitions',
      (tester) async {
    for (final motion in TabMotion.values) {
      Future<void> show(int index) => tester.pumpWidget(MaterialApp(
          home: TabTransition(
              index: index,
              motion: motion,
              children: const [Text('One'), Text('Two'), Text('Three')])));
      await show(0);
      await tester.pumpAndSettle();
      final first = tester.element(find.text('One'));
      await show(1);
      await tester.pump(const Duration(milliseconds: 75));
      expect(find.text('One'),
          motion == TabMotion.none ? findsNothing : findsOneWidget);
      if (motion == TabMotion.fade) {
        double opacity(String text) => tester
            .widget<Opacity>(find
                .ancestor(of: find.text(text), matching: find.byType(Opacity))
                .first)
            .opacity;
        expect(opacity('One'), greaterThan(.75));
        expect(opacity('Two'), lessThan(.1));
        await tester.pump(const Duration(milliseconds: 95));
        expect(opacity('One'), inInclusiveRange(.2, .45));
        expect(opacity('Two'), inInclusiveRange(.2, .45));
      }
      await show(2);
      await tester.pumpAndSettle();
      expect(find.text('Two'), findsNothing);
      expect(find.text('Three'), findsOneWidget);
      await show(0);
      await tester.pumpAndSettle();
      expect(tester.element(find.text('One')), same(first));
    }
  });

  testWidgets('clear dock preserves detail underneath the resting selector',
      (tester) async {
    addTearDown(() => Appearance.current.value = const Appearance());
    for (final level in GlassLevel.values) {
      Appearance.current.value = Appearance(floating: true, glass: level);
      final key = GlobalKey();
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light(),
        home: RepaintBoundary(
          key: key,
          child: Scaffold(
            extendBody: true,
            body: const DecoratedBox(
              decoration: BoxDecoration(
                  gradient: LinearGradient(
                colors: [Colors.black, Colors.white],
                stops: [.5, .5],
              )),
              child: SizedBox.expand(),
            ),
            bottomNavigationBar: Center(
                heightFactor: 1,
                child: SizedBox(
                  width: 220,
                  child: AppBottomNavigationBar(
                      currentIndex: 0, showProxyTabs: false, onTap: (_) {}),
                )),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final center = boundary
          .globalToLocal(tester.getCenter(find.byType(AppBottomNavigationBar)));
      final image = boundary.toImageSync();
      final bytes = await tester
          .runAsync(() => image.toByteData(format: ui.ImageByteFormat.rawRgba));
      int red(int dx) => bytes!.getUint8(
          ((center.dy.floor() - 10) * image.width + center.dx.floor() + dx) *
              4);
      final difference = (red(6) - red(-6)).abs();
      image.dispose();
      if (level == GlassLevel.strong) {
        final pane = tester.widget<AdaptiveGlass>(find.byType(AdaptiveGlass));
        expect(pane.settings.bodyMode, GlassBodyMode.adaptive);
        expect(difference, greaterThan(100));
      } else {
        expect(difference, lessThan(80));
      }
    }
  });

  for (final level in GlassLevel.values) {
    testWidgets('glass lens stretches, rebounds and settles while held: $level',
        (tester) async {
      addTearDown(() => Appearance.current.value = const Appearance());
      Appearance.current.value = Appearance(floating: true, glass: level);
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              bottomNavigationBar:
                  AppBottomNavigationBar(currentIndex: 0, onTap: (_) {}))));
      await tester.pumpAndSettle();
      final lens = find.byKey(const ValueKey('floating_tab_selector'));
      final original = tester.getSize(lens);
      await tester.tap(lens, warnIfMissed: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(tester.getSize(lens).height, greaterThan(62));
      await tester.pumpAndSettle();
      expect(tester.getSize(lens), original);
      final drag = await tester.startGesture(tester.getCenter(lens));
      await drag.moveBy(const Offset(24, 0));
      await tester.pumpAndSettle();
      final held = tester.getSize(lens);
      expect(held.height, greaterThan(62));
      expect(find.byType(AdaptiveGlass),
          findsNWidgets(level == GlassLevel.strong ? 2 : 1));
      await drag.moveBy(const Offset(32, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));
      final stretched = tester.getSize(lens);
      expect(stretched.width, greaterThan(held.width));
      expect(stretched.height, lessThan(held.height));
      await tester.pump(const Duration(milliseconds: 60));
      expect(tester.getSize(lens).width, lessThan(held.width));
      await tester.pumpAndSettle();
      expect(tester.getSize(lens).width, closeTo(held.width, .1));
      await drag.cancel();
      await tester.pumpAndSettle();
      expect(tester.getSize(lens).width, closeTo(original.width, .1));
    });
  }

  for (final level in GlassLevel.values) {
    testWidgets(
        'floating selector colors only the covered part of a label $level',
        (tester) async {
      addTearDown(() => Appearance.current.value = const Appearance());
      Appearance.current.value = Appearance(floating: true, glass: level);
      final key = GlobalKey();
      final theme = AppTheme.light();
      await tester.pumpWidget(MaterialApp(
          theme: theme,
          home: Scaffold(
              bottomNavigationBar: RepaintBoundary(
                  key: key,
                  child: AppBottomNavigationBar(
                      currentIndex: 0, showProxyTabs: false, onTap: (_) {})))));
      await tester.pumpAndSettle();
      final home = tester.getCenter(find.byIcon(Icons.home_rounded));
      final settings = tester.getCenter(find.byIcon(Icons.settings_rounded));
      final drag = await tester.startGesture(home);
      await drag.moveBy(const Offset(24, 0));
      await drag.moveTo(Offset.lerp(home, settings, .5)!);
      await tester.pumpAndSettle();
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = boundary.toImageSync();
      final bytes = await tester
          .runAsync(() => image.toByteData(format: ui.ImageByteFormat.rawRgba));
      final label = tester.getRect(find
          .descendant(
              of: find.byType(AppBottomNavigationBar),
              matching: find.byType(Text))
          .first);
      final center = boundary.globalToLocal(label.center);
      int rgb(int dx) =>
          bytes!.getUint32(
              (center.dy.floor() * image.width + center.dx.round() + dx) * 4) >>
          8;
      expect(rgb(-6), theme.colorScheme.onSurfaceVariant.toARGB32() & 0xffffff);
      expect(rgb(6), theme.colorScheme.primary.toARGB32() & 0xffffff);
      image.dispose();
      await drag.cancel();
      await tester.pumpAndSettle();
    });
  }
  testWidgets('ripples fade with distance and time across navigation items',
      (tester) async {
    final key = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(
          bottomNavigationBar: RepaintBoundary(
              key: key,
              child: AppBottomNavigationBar(currentIndex: 0, onTap: (_) {}))),
    ));
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    Future<List<int>> sample() async {
      final image = boundary.toImageSync();
      final bytes = await tester
          .runAsync(() => image.toByteData(format: ui.ImageByteFormat.rawRgba));
      final red = [
        for (final x in [40, 240, 440])
          bytes!.getUint8((image.width * 5 + x) * 4)
      ];
      image.dispose();
      return red;
    }

    final idle = await sample();
    await tester.tapAt(boundary.localToGlobal(const Offset(40, 5)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    final peak = await sample();
    expect(peak[0], lessThan(peak[1]));
    expect(peak[1], lessThan(peak[2]));
    expect(peak[2], lessThan(idle[2]));
    await tester.pump(const Duration(milliseconds: 150));
    expect((await sample()).first, greaterThan(peak.first));
    await tester.pumpAndSettle();
    expect(await sample(), idle);
  });

  testWidgets('the PassWall bar preserves the settings tab index',
      (tester) async {
    var selected = 0;
    await tester.pumpWidget(MaterialApp(
      home: StatefulBuilder(
        builder: (context, setState) => Scaffold(
          bottomNavigationBar: AppBottomNavigationBar(
            currentIndex: selected,
            showProxyTabs: false,
            onTap: (index) => setState(() => selected = index),
          ),
        ),
      ),
    ));

    final bar = find.byType(BottomNavigationBar);
    expect(
        tester.widget<BottomNavigationBar>(bar).showUnselectedLabels, isFalse);
    expect(tester.widget<BottomNavigationBar>(bar).items, hasLength(2));
    await tester.tap(find.byIcon(Icons.settings_rounded));
    await tester.pumpAndSettle();
    expect(selected, 3);
    expect(tester.widget<BottomNavigationBar>(bar).currentIndex, 1);

    await tester.tap(find.byIcon(Icons.home_rounded));
    await tester.pumpAndSettle();
    expect(selected, 0);
    expect(tester.widget<BottomNavigationBar>(bar).currentIndex, 0);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    for (final dark in [false, true]) {
      testWidgets(
          '$platform dark=$dark keeps tap regions aligned during transitions',
          (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        var selected = 0;
        final taps = <int>[];
        final theme = dark ? AppTheme.dark() : AppTheme.light();
        await tester.pumpWidget(MaterialApp(
          theme: theme,
          home: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                    bottomNavigationBar: AppBottomNavigationBar(
                      currentIndex: selected,
                      onTap: (value) => setState(() {
                        selected = value;
                        taps.add(value);
                      }),
                    ),
                  )),
        ));
        final regions = find.descendant(
            of: find.byType(BottomNavigationBar),
            matching: find.byType(InkResponse));
        expect(regions, findsNWidgets(4));
        for (final index in [1, 2]) {
          expect(
            find.descendant(
                of: regions.at(index), matching: find.byType(SvgPicture)),
            findsOneWidget,
          );
        }
        final initial =
            List.generate(4, (index) => tester.getRect(regions.at(index)));
        for (final rect in initial) {
          expect(rect.width, closeTo(initial.first.width, 0.01));
        }
        final materialTheme = Theme.of(tester.element(regions.first));
        expect(materialTheme.splashFactory, const NavigationInkFactory());
        final context = tester.element(regions.last);
        final tile = tester.renderObject<RenderBox>(regions.last);
        final ink = materialTheme.splashFactory.create(
            controller: Material.of(context),
            referenceBox: tile,
            position: tile.size.center(Offset.zero),
            color: theme.splashColor,
            textDirection: TextDirection.ltr);
        expect(ink.referenceBox.size.width,
            tester.getSize(find.byType(BottomNavigationBar)).width);
        ink.dispose();
        expect(materialTheme.highlightColor, Colors.transparent);
        expect(materialTheme.splashColor,
            theme.colorScheme.primary.withValues(alpha: .14));
        expect(
            tester
                .widget<BottomNavigationBar>(find.byType(BottomNavigationBar))
                .selectedItemColor,
            theme.colorScheme.primary);

        // Retap before the previous ink and selection animations have finished.
        for (final index in [1, 3, 0, 2, 2]) {
          await tester.tapAt(initial[index].center);
          for (var frame = 0; frame < 3; frame++) {
            await tester.pump(const Duration(milliseconds: 30));
            for (var item = 0; item < 4; item++) {
              expect(tester.getRect(regions.at(item)), initial[item]);
              final icons = find.descendant(
                  of: regions.at(item),
                  matching: find.byWidgetPredicate(
                      (widget) => widget is Icon || widget is SvgPicture));
              for (final icon in icons.evaluate()) {
                expect(tester.getCenter(find.byWidget(icon.widget)).dx,
                    closeTo(initial[item].center.dx, 0.01));
              }
            }
          }
        }
        expect(taps, [1, 3, 0, 2, 2]);
        expect(selected, 2);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }

  testWidgets('the shared bar keeps the iOS home indicator area clear',
      (tester) async {
    const safeArea = 34.0;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = const FakeViewPadding(bottom: safeArea);
    tester.view.viewPadding = const FakeViewPadding(bottom: safeArea);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    var selected = 0;
    await tester.pumpWidget(MaterialApp(
      home: StatefulBuilder(
        builder: (context, setState) => Scaffold(
          bottomNavigationBar: AppBottomNavigationBar(
            currentIndex: selected,
            onTap: (index) => setState(() => selected = index),
          ),
        ),
      ),
    ));

    final bar = find.byType(BottomNavigationBar);
    expect(bar, findsOneWidget);
    final settings = find.byIcon(Icons.settings_rounded);
    expect(tester.getRect(settings).bottom,
        lessThan(tester.getRect(bar).bottom - safeArea));
    await tester.tap(settings);
    await tester.pumpAndSettle();
    expect(tester.widget<BottomNavigationBar>(bar).currentIndex, 3);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
