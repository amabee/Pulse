// Light theme, large text, no internet, and scrolling speed.
// flutter drive --profile --driver test_driver/integration_test.dart --target integration_test/looks_test.dart
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:pulse/core/widgets.dart';
import 'package:pulse/main.dart';

class _Offline extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _NoInternet();
}

class _NoInternet implements HttpClient {
  @override
  dynamic noSuchMethod(Invocation i) => i.isSetter || i.memberName == #close
      ? null
      : throw const SocketException('No internet in this test');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  Future<void> until(WidgetTester tester, Finder f) async {
    for (var i = 0; i < 200 && f.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(f, findsWidgets);
  }

  Future<void> hold(WidgetTester tester, String name) async {
    await tester.pump(const Duration(milliseconds: 1500));
    debugPrint('LOOK $name');
    await tester.pump(const Duration(milliseconds: 2500));
  }

  testWidgets('looks', (tester) async {
    final dir = await Directory.systemTemp.createTemp('pulse_looks');
    final dispatcher = tester.platformDispatcher;
    addTearDown(dispatcher.clearAllTestValues);

    dispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpWidget(await buildApp(dir.path));
    await until(tester, find.text('See episodes'));
    await tester.pump(const Duration(seconds: 3));

    final frames = <FrameTiming>[];
    SchedulerBinding.instance.addTimingsCallback(frames.addAll);
    for (final dy in [-900.0, -900.0, 900.0, 900.0]) {
      await tester.fling(find.byType(ListView).first, Offset(0, dy), 2500);
      await tester.pump(const Duration(seconds: 2));
    }
    SchedulerBinding.instance.removeTimingsCallback(frames.addAll);
    int at(List<int> v, double q) => (v..sort())[((v.length - 1) * q).round()];
    final build = [for (final f in frames) f.buildDuration.inMicroseconds];
    final raster = [for (final f in frames) f.rasterDuration.inMicroseconds];
    final late = frames.where((f) => f.buildDuration.inMicroseconds > 16600 || f.rasterDuration.inMicroseconds > 16600);
    debugPrint('LOOK frames ${frames.length}, late ${late.length}, '
        'build p50 ${at(build, .5)} p95 ${at(build, .95)}, raster p50 ${at(raster, .5)} p95 ${at(raster, .95)} us');

    dispatcher.platformBrightnessTestValue = Brightness.light;
    await hold(tester, 'light-home');
    await tester.tap(find.text('See episodes'));
    await until(tester, find.text('Episodes'));
    await hold(tester, 'light-title');
    dispatcher.textScaleFactorTestValue = 1.6;
    await hold(tester, 'large-title');
    await tester.drag(find.byType(ListView).last, const Offset(0, -420));
    await hold(tester, 'scrolled-title');
    expect(tester.takeException(), isNull);
    await tester.tap(find.byType(RoundButton).last);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Library'));
    await hold(tester, 'large-library');
    await tester.tap(find.text('Sources'));
    await until(tester, find.text('Add'));
    await hold(tester, 'large-sources');
    expect(tester.takeException(), isNull);
    dispatcher.clearTextScaleFactorTestValue();

    HttpOverrides.global = _Offline();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(await buildApp(dir.path));
    await until(tester, find.text('See episodes'));
    debugPrint('LOOK saved home shown without internet');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(await buildApp('${dir.path}/empty'));
    await until(tester, find.text('No internet connection.'));
    await hold(tester, 'offline');
    HttpOverrides.global = null;
  });
}
