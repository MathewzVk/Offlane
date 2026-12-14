import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offlane/entitlement/entitlement_api.dart';
import 'package:offlane/entitlement/entitlement_service.dart';
import 'package:offlane/entitlement/navigation_guard.dart';
import 'package:offlane/entitlement/network_info.dart';
import 'package:offlane/entitlement/ride_controller.dart';
import 'package:offlane/entitlement/token_renewer.dart';
import 'package:offlane/entitlement/trusted_clock.dart';
import 'package:path/path.dart' as p;

class FakeNetwork implements NetworkInfo {
  NetworkKind kind = NetworkKind.wifi;
  @override
  Future<NetworkKind> current() async => kind;
  @override
  Stream<NetworkKind> get changes => const Stream.empty();
}

void main() {
  final fixture = jsonDecode(File('test/fixtures/token.json').readAsStringSync()) as Map<String, dynamic>;
  final token = fixture['token'] as String;
  final renewedToken = fixture['renewedToken'] as String;
  final jwks = Map<String, String>.from(fixture['jwks'] as Map);
  final t0 = DateTime.fromMillisecondsSinceEpoch(fixture['nowMs'] as int, isUtc: true);
  DateTime day(num n) => t0.add(Duration(hours: (n * 24).round()));

  late HttpServer server;
  late int requests;
  late bool failNext;
  late Directory dir;
  late DateTime device;
  late NavigationGuard guard;
  late FakeNetwork network;
  late EntitlementService service;
  late HttpEntitlementApi api;
  late TokenRenewer renewer;
  late RideController ride;

  setUp(() async {
    requests = 0;
    failNext = false;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      requests++;
      if (failNext) {
        failNext = false;
        req.response.statusCode = 500;
      } else if (req.uri.path == '/entitlements/token') {
        req.response.write(jsonEncode({'token': renewedToken}));
      } else if (req.uri.path == '/.well-known/jwks') {
        req.response.write(jsonEncode(jwks));
      } else {
        req.response.statusCode = 404;
      }
      await req.response.close();
    });
    dir = await Directory.systemTemp.createTemp('rg');
    device = day(0);
    guard = NavigationGuard();
    network = FakeNetwork();
    service = EntitlementService(file: File(p.join(dir.path, 'ent.json')), clock: TrustedClock(File(p.join(dir.path, 'clock.json')), deviceNow: () => device));
    api = HttpEntitlementApi(baseUrl: Uri.parse('http://127.0.0.1:${server.port}/'), userId: () => 'u1', guard: guard);
    renewer = TokenRenewer(service: service, api: api, network: network, guard: guard, now: () => device);
    ride = RideController(service: service, renewer: renewer, guard: guard);
  });

  tearDown(() async {
    api.close();
    await server.close(force: true);
    await dir.delete(recursive: true);
  });

  group('MP-4: no entitlement network calls during navigation', () {
    test('the API refuses to send while guidance is active, and the server sees nothing', () async {
      guard.begin();
      await expectLater(api.fetchToken(), throwsA(isA<NavigationActiveError>()));
      await expectLater(api.fetchJwks(), throwsA(isA<NavigationActiveError>()));
      expect(requests, 0);
      expect(api.blockedCount, 2);
      expect(api.callCount, 0);
      guard.end();
      expect(await api.fetchToken(), renewedToken);
      expect(requests, 1);
    });

    test('a ride makes zero entitlement calls, even when renewal is forced', () async {
      await service.install(token, jwks);
      expect(await ride.startRide('malappuram'), StartDecision.allowed);
      expect(guard.active, isTrue);
      expect(await renewer.renew(force: true, allowCellular: true), RenewOutcome.blockedByNavigation);
      expect(await renewer.renew(), RenewOutcome.blockedByNavigation);
      expect(requests, 0);
      ride.endRide();
      expect(guard.active, isFalse);
    });

    test('a token that expires mid-ride does not interrupt it or trigger a network call', () async {
      await service.install(token, jwks);
      expect(await ride.startRide('malappuram'), StartDecision.allowed);
      device = day(61);
      expect(await service.check('malappuram'), Access.expired);
      expect(await renewer.renew(), RenewOutcome.blockedByNavigation);
      expect(ride.isRiding, isTrue);
      expect(requests, 0);
    });

    test('starting a ride while one is running does not stack the guard', () async {
      await service.install(token, jwks);
      await ride.startRide('malappuram');
      await ride.startRide('malappuram');
      ride.endRide();
      expect(guard.active, isFalse);
    });
  });

  group('ride start', () {
    test('an expired token is renewed first, then the ride is allowed', () async {
      await service.install(token, jwks);
      device = day(61);
      expect(await ride.startRide('malappuram'), StartDecision.allowed);
      expect(requests, 2);
    });

    test('expired and offline means the rider must go online, with no network attempt', () async {
      await service.install(token, jwks);
      device = day(61);
      network.kind = NetworkKind.none;
      expect(await ride.startRide('malappuram'), StartDecision.needsOnline);
      expect(requests, 0);
      expect(ride.isRiding, isFalse);
    });

    test('a region the rider does not own needs unlocking', () async {
      await service.install(token, jwks);
      network.kind = NetworkKind.none;
      expect(await ride.startRide('goa'), StartDecision.needsUnlock);
      expect(guard.active, isFalse);
    });

    test('no token at all needs the rider to go online once', () async {
      network.kind = NetworkKind.none;
      expect(await ride.startRide('malappuram'), StartDecision.needsOnline);
    });

    test('a cellular connection is enough to renew at ride start', () async {
      await service.install(token, jwks);
      device = day(61);
      network.kind = NetworkKind.cellular;
      expect(await ride.startRide('malappuram'), StartDecision.allowed);
    });
  });

  group('MP-5: silent renewal', () {
    test('does nothing while the token is fresh', () async {
      await service.install(token, jwks);
      expect(await renewer.renew(), RenewOutcome.notNeeded);
      expect(requests, 0);
    });

    test('renews on Wi-Fi when within 7 days of expiry, and picks up the new token', () async {
      await service.install(token, jwks);
      device = day(54);
      expect(await service.needsRenewal(), isTrue);
      expect(await renewer.renew(), RenewOutcome.renewed);
      expect(requests, 2);
      expect(await service.needsRenewal(), isFalse);
      expect(await service.check('malappuram'), Access.granted);
    });

    test('waits for Wi-Fi on cellular and does nothing offline', () async {
      await service.install(token, jwks);
      device = day(54);
      network.kind = NetworkKind.cellular;
      expect(await renewer.renew(), RenewOutcome.waitingForWifi);
      network.kind = NetworkKind.none;
      expect(await renewer.renew(), RenewOutcome.offline);
      expect(requests, 0);
      network.kind = NetworkKind.wifi;
      expect(await renewer.renew(), RenewOutcome.renewed);
    });

    test('backs off after a failure and retries later', () async {
      await service.install(token, jwks);
      device = day(54);
      failNext = true;
      expect(await renewer.renew(), RenewOutcome.failed);
      final after = requests;
      expect(await renewer.renew(), RenewOutcome.throttled);
      expect(requests, after);
      device = device.add(const Duration(hours: 7));
      expect(await renewer.renew(), RenewOutcome.renewed);
    });

    test('concurrent renewals share a single request pair', () async {
      await service.install(token, jwks);
      device = day(54);
      final results = await Future.wait([renewer.renew(), renewer.renew(), renewer.renew()]);
      expect(results.every((r) => r == RenewOutcome.renewed), isTrue);
      expect(requests, 2);
    });

    test('a token that fails verification is not installed and counts as a failure', () async {
      await service.install(token, jwks);
      device = day(54);
      final bad = TokenRenewer(service: service, api: _BadApi(), network: network, guard: guard, now: () => device);
      expect(await bad.renew(), RenewOutcome.failed);
      expect(await service.check('malappuram'), Access.granted);
    });
  });
}

class _BadApi implements EntitlementApi {
  @override
  Future<String> fetchToken() async => 'not.a.token';

  @override
  Future<Map<String, String>> fetchJwks() async => {};
}
