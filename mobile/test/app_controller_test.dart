import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offlane/app/app_controller.dart';
import 'package:offlane/app/backend_api.dart';
import 'package:offlane/app/trip.dart';
import 'package:offlane/entitlement/network_info.dart';
import 'package:offlane/entitlement/ride_controller.dart';
import 'package:offlane/packs/pack_state.dart';
import 'package:path/path.dart' as p;

import 'support/fake_backend.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  final fixture = jsonDecode(File('test/fixtures/token.json').readAsStringSync()) as Map<String, dynamic>;
  final t0 = DateTime.fromMillisecondsSinceEpoch(fixture['nowMs'] as int, isUtc: true);

  late FakeBackend backend;
  late FakeNetwork network;
  late Directory dir;
  late AppController app;

  Future<AppController> make() => AppController.create(
        dir: dir,
        baseUrl: backend.base,
        network: network,
        now: () => t0.add(const Duration(days: 1)),
      );

  setUp(() async {
    backend = await FakeBackend(fixture).start();
    network = FakeNetwork();
    dir = await Directory.systemTemp.createTemp('app');
    app = await make();
  });

  tearDown(() async {
    await app.idle;
    app.dispose();
    await backend.stop();
    await dir.delete(recursive: true);
  });

  test('sign-up sends the location, keeps only the home area, and fetches an entitlement token', () async {
    expect(app.session.signedUp, isFalse);
    final home = await app.signUp(lng: 76.2262, lat: 11.2745);
    expect(backend.signups.single, {'lng': 76.2262, 'lat': 11.2745});
    expect(home.name, 'Malappuram area');
    expect(app.session.homeRegionId, 'malappuram');
    expect(app.session.homeName, 'Malappuram area');
    expect(await app.entitlements.ownedRegions(), {'malappuram'});
  });

  test('the suggested sample trip is the one nearest the home area of the rider', () async {
    await app.signUp(lng: 11.575, lat: 48.137);
    expect(app.suggestedTrip.id, 'munich-garmisch');
    await app.signUp(lng: 76.2262, lat: 11.2745);
    expect(app.suggestedTrip.id, 'nilambur-gudalur');
  });

  test('planning teaches the app readable names for the areas a route crosses', () async {
    await app.signUp(lng: 76.2262, lat: 11.2745);
    expect(app.areaName('nilgiris'), 'this area');
    await app.plan(sampleTrip);
    expect(app.areaName('nilgiris'), 'Nilgiris area');
  });

  test('a pack that is not unlocked is refused by the server and the app reports it', () async {
    await app.signUp(lng: 76.2262, lat: 11.2745);
    await expectLater(app.prepare(sampleTrip), throwsA(isA<BackendError>().having((e) => e.status, 'status', 403)));
  });

  test('the identity and sign-up survive a restart', () async {
    await app.signUp(lng: 76.2262, lat: 11.2745);
    final id = app.session.userId;
    await app.idle;
    app.dispose();
    app = await make();
    expect(app.session.userId, id);
    expect(app.session.homeRegionId, 'malappuram');
    expect(app.session.homeLat, 11.2745);
    expect(await app.entitlements.ownedRegions(), {'malappuram'});
  });

  test('planning shows the size estimate and which crossed regions still need unlocking', () async {
    await app.signUp(lng: 76.2262, lat: 11.2745);
    final plan = await app.plan(sampleTrip);
    expect(plan.estimateBytes, 1234567);
    expect(plan.crossings.map((c) => c.id), ['malappuram', 'nilgiris']);
    expect(plan.needsUnlock.map((c) => c.id), ['nilgiris']);
  });

  test('a ride needs every crossed region: unlock first, then it starts', () async {
    await app.signUp(lng: 76.2262, lat: 11.2745);
    await app.plan(sampleTrip);
    var start = await app.startRide(sampleTrip);
    expect(start.decision, StartDecision.needsUnlock);
    expect(start.regionId, 'nilgiris');
    expect(app.isRiding, isFalse);

    await app.purchase('nilgiris', 'region');
    start = await app.startRide(sampleTrip);
    expect(start.decision, StartDecision.allowed);
    expect(app.isRiding, isTrue);
    expect(app.guard.active, isTrue);
    app.endRide();
    expect(app.guard.active, isFalse);
  });

  test('prepare downloads the route pack to READY and the map style points at it', () async {
    await app.signUp(lng: 76.2262, lat: 11.2745);
    await app.purchase('nilgiris', 'region');
    await app.prepare(sampleTrip);
    final r = await app.manager.whenIdle(sampleTrip.id);
    expect(r.status, PackStatus.ready);
    expect(app.boundsFor(sampleTrip.id), [76.1, 11.2, 76.5, 11.6]);
    expect(app.recordFor(sampleTrip.id).status, PackStatus.ready);
    expect(File(p.join(app.manager.packDir(sampleTrip.id).path, 'map.pmtiles')).lengthSync(), backend.mapBytes.length);
    final style = jsonDecode((await app.mapStyleFor(sampleTrip.id)).json) as Map<String, dynamic>;
    expect((style['sources'] as Map).keys, ['pack-map']);
    expect(jsonEncode(style), isNot(contains('http')));
  });

  test('a prepared, unlocked route can be ridden with no network at all', () async {
    await app.signUp(lng: 76.2262, lat: 11.2745);
    await app.plan(sampleTrip);
    await app.purchase('nilgiris', 'region');
    await app.prepare(sampleTrip);
    await app.manager.whenIdle(sampleTrip.id);

    final before = backend.paths.length;
    network.kind = NetworkKind.none;
    final start = await app.startRide(sampleTrip);
    expect(start.decision, StartDecision.allowed);
    expect(backend.paths.length, before, reason: 'starting a ride must not call the backend');
    expect(app.entitlementApi.callCount, greaterThan(0));
    final calls = app.entitlementApi.callCount;
    await app.renewer.renew(force: true, allowCellular: true);
    expect(app.entitlementApi.callCount, calls, reason: 'no entitlement calls during navigation');
  });

  test('storage: clearing completed packs frees them and keeps unfinished ones', () async {
    await app.signUp(lng: 76.2262, lat: 11.2745);
    await app.purchase('nilgiris', 'region');
    await app.prepare(sampleTrip);
    await app.manager.whenIdle(sampleTrip.id);
    expect(app.storageBytes, backend.mapBytes.length);
    final freed = await app.clearCompleted();
    expect(freed, backend.mapBytes.length);
    expect(app.storageBytes, 0);
    expect(app.recordFor(sampleTrip.id).status, PackStatus.notDownloaded);
    expect(Directory(app.manager.packDir(sampleTrip.id).path).existsSync(), isFalse);
  });

  test('on mobile data a pack above the threshold waits and offers the choice', () async {
    app.dispose();
    app = await AppController.create(dir: dir, baseUrl: backend.base, network: network, cellularAutoBytes: 1000, now: () => t0.add(const Duration(days: 1)));
    network.kind = NetworkKind.cellular;
    await app.signUp(lng: 76.2262, lat: 11.2745);
    await app.purchase('nilgiris', 'region');
    final r = await app.prepare(sampleTrip);
    expect(r.status, PackStatus.paused);
    expect(r.error!.kind, PackErrorKind.needsWifi);
    await app.prepare(sampleTrip, allowCellular: true);
    expect((await app.manager.whenIdle(sampleTrip.id)).status, PackStatus.ready);
  });

  group('road routes', () {
    test('a trip gets a road-following route with its real distance and time', () async {
      backend.roadsAvailable = true;
      final t = await app.withRoad(sampleTrip);
      expect(t.approximate, isFalse);
      expect(t.distanceKm, 42.5);
      expect(t.durationMin, 75);
      expect(t.coordinates.length, 4);
      expect(t.packId, 'nilambur-gudalur-road');
      expect(sampleTrip.packId, 'nilambur-gudalur');
    });

    test('the road route is remembered, so it still works with the server unreachable', () async {
      backend.roadsAvailable = true;
      await app.withRoad(sampleTrip);
      backend.roadsAvailable = false;
      final again = await app.withRoad(sampleTrip);
      expect(again.approximate, isFalse);
      expect(again.distanceKm, 42.5);
    });

    test('and it survives a restart', () async {
      backend.roadsAvailable = true;
      await app.withRoad(sampleTrip);
      await app.idle;
      app.dispose();
      backend.roadsAvailable = false;
      app = await make();
      expect((await app.withRoad(sampleTrip)).approximate, isFalse);
    });

    test('without roads the trip stays an approximate straight line', () async {
      final t = await app.withRoad(sampleTrip);
      expect(t.approximate, isTrue);
      expect(t.packId, sampleTrip.id);
    });

    test('a pack for the road route is separate from one for the rough line, and uses the road geometry', () async {
      backend.roadsAvailable = true;
      await app.signUp(lng: 76.2262, lat: 11.2745);
      await app.purchase('nilgiris', 'region');
      final road = await app.withRoad(sampleTrip);
      await app.prepare(road);
      expect((await app.manager.whenIdle(road.packId)).status, PackStatus.ready);
      expect(app.recordFor(sampleTrip.id).status, PackStatus.notDownloaded);
    });
  });
}
