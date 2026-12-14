import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:offlane/app/app_controller.dart';
import 'package:offlane/app/location.dart';
import 'package:offlane/app/trip.dart';
import 'package:offlane/entitlement/network_info.dart';
import 'package:offlane/main.dart';

import 'support/fake_backend.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  final fixture = jsonDecode(File('test/fixtures/token.json').readAsStringSync()) as Map<String, dynamic>;
  final t0 = DateTime.fromMillisecondsSinceEpoch(fixture['nowMs'] as int, isUtc: true);

  late FakeBackend backend;
  late FakeNetwork network;
  late FakeLocation location;
  late Directory dir;
  late AppController app;

  Future<void> settle(WidgetTester t, {int rounds = 10}) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  /// Real file and network IO only advances in real time, so wait for something to appear instead of guessing.
  Future<void> waitFor(WidgetTester t, Finder f, {int maxRounds = 200}) async {
    for (var i = 0; i < maxRounds && f.evaluate().isEmpty; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(f, findsWidgets, reason: 'timed out waiting for ${f.describeMatch(Plurality.zero)}; screen shows ${t.widgetList<Text>(find.byType(Text)).map((w) => w.data).toList()}; backend saw ${backend.paths}');
  }

  Future<void> boot(WidgetTester t, {int autoBytes = 10 * 1000 * 1000}) async {
    t.view.physicalSize = const Size(420, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      backend = await FakeBackend(fixture).start();
      network = FakeNetwork();
      location = FakeLocation();
      dir = await Directory.systemTemp.createTemp('screens');
      app = await AppController.create(dir: dir, baseUrl: backend.base, network: network, location: location, cellularAutoBytes: autoBytes, now: () => t0.add(const Duration(days: 1)));
    });
    addTearDown(() async {
      await t.runAsync(() async {
        app.dispose();
        await backend.stop();
        await dir.delete(recursive: true);
      });
    });
    await t.pumpWidget(RidgelineApp(app: app));
    await settle(t, rounds: 4);
  }

  testWidgets('first launch uses the GPS location to pick a home area, then shows the planned trip', (t) async {
    await boot(t);
    expect(find.text('Start where you are'), findsOneWidget);

    await t.tap(find.text('Use my location'));
    await waitFor(t, find.text('Nilambur to Gudalur Ghat'));
    await waitFor(t, find.textContaining('Crosses into Nilgiris'));
    expect(find.text('Get route ready'), findsOneWidget);
    expect(backend.signups.single['lat'], 11.2745);
  });

  testWidgets('declined location explains why, and trying again works once allowed', (t) async {
    await boot(t);
    location.result = const LocationResult.fail(LocationStatus.denied);
    await t.tap(find.text('Use my location'));
    await waitFor(t, find.textContaining('Ridgeline needs your approximate location'));
    expect(find.text('Try again'), findsOneWidget);
    expect(backend.signups, isEmpty);

    location.result = const LocationResult.ok(11.575, 48.137);
    await t.tap(find.text('Try again'));
    await waitFor(t, find.text('Munich to Garmisch'));
    await waitFor(t, find.textContaining('Crosses into Nilgiris'));
    expect(backend.signups.single['lng'], 11.575);
  });

  testWidgets('with location switched off for good, the app points to Settings', (t) async {
    await boot(t);
    location.result = const LocationResult.fail(LocationStatus.deniedForever);
    await t.tap(find.text('Use my location'));
    await waitFor(t, find.text('Open settings'));
    await t.tap(find.text('Open settings'));
    await t.pump();
    expect(location.settingsOpened, 1);
  });

  testWidgets('a route that crosses a locked region sends the rider to unlock before downloading', (t) async {
    await boot(t);
    await t.runAsync(() => app.signUp(lng: 76.2262, lat: 11.2745));
    await t.pumpWidget(RidgelineApp(app: app));
    await waitFor(t, find.textContaining('Crosses into Nilgiris'));

    await t.tap(find.text('Get route ready'));
    await waitFor(t, find.textContaining('Unlock Nilgiris'));
    expect(find.text('Trip pass'), findsOneWidget);

    await t.tap(find.text('Unlock & download'));
    await waitFor(t, find.text('Offline ready'));
    expect(backend.nilgirisOwned, isTrue);
  });

  testWidgets('on mobile data a big download waits, shows the size, and continues when the rider agrees', (t) async {
    await boot(t, autoBytes: 1000);
    await t.runAsync(() async {
      await app.signUp(lng: 76.2262, lat: 11.2745);
      await app.purchase('nilgiris', 'region');
    });
    network.kind = NetworkKind.cellular;
    await t.pumpWidget(RidgelineApp(app: app));
    await waitFor(t, find.textContaining('Nilgiris area: unlocked'));

    await t.tap(find.text('Get route ready'));
    await waitFor(t, find.textContaining('Waiting for Wi-Fi'));
    expect(find.text('Use mobile data'), findsOneWidget);

    await t.tap(find.text('Use mobile data'));
    await waitFor(t, find.text('Offline ready'));
    expect(find.textContaining('100% of route tiles verified'), findsOneWidget);
  });

  testWidgets('storage shows finished packs and clears them', (t) async {
    await boot(t);
    await t.runAsync(() async {
      await app.signUp(lng: 76.2262, lat: 11.2745);
      await app.purchase('nilgiris', 'region');
      await app.prepare(sampleTrip);
      await app.manager.whenIdle(sampleTrip.id);
    });
    await t.pumpWidget(RidgelineApp(app: app));
    await waitFor(t, find.byTooltip('Storage'));
    await t.tap(find.byTooltip('Storage'));
    await waitFor(t, find.text('nilambur-gudalur'));

    await t.tap(find.text('Clear completed packs'));
    await waitFor(t, find.textContaining('Freed'));
    expect(find.text('nilambur-gudalur'), findsNothing);
  });
}
