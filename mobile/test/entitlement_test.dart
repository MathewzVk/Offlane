import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offlane/entitlement/entitlement_service.dart';
import 'package:offlane/entitlement/token.dart';
import 'package:offlane/entitlement/trusted_clock.dart';
import 'package:path/path.dart' as p;

void main() {
  final fixture = jsonDecode(File('test/fixtures/token.json').readAsStringSync()) as Map<String, dynamic>;
  final token = fixture['token'] as String;
  final jwks = Map<String, String>.from(fixture['jwks'] as Map);
  final otherJwks = Map<String, String>.from(fixture['otherJwks'] as Map);
  final t0 = DateTime.fromMillisecondsSinceEpoch(fixture['nowMs'] as int, isUtc: true);
  DateTime day(int n) => t0.add(Duration(days: n));

  group('TokenVerifier (token issued by the real backend)', () {
    final v = TokenVerifier();

    test('accepts a valid token and reads its claims', () async {
      final r = await v.verify(token, jwks, day(1));
      expect(r.ok, isTrue);
      expect(r.claims!.sub, 'u1');
      expect(r.claims!.ownedRegions(day(1)), {'malappuram', 'nilgiris'});
      expect(r.claims!.expiresAt, day(60));
    });

    test('a trip pass stops counting after 7 days while the token is still valid', () async {
      final c = (await v.verify(token, jwks, day(1))).claims!;
      expect(c.ownsRegion('nilgiris', day(6)), isTrue);
      expect(c.ownsRegion('nilgiris', day(8)), isFalse);
      expect(c.ownsRegion('malappuram', day(8)), isTrue);
    });

    test('rejects an expired token', () async {
      expect((await v.verify(token, jwks, day(61))).failure, TokenFailure.expired);
    });

    test('rejects a token signed by a different key', () async {
      expect((await v.verify(token, {'k1': otherJwks['k2']!}, day(1))).failure, TokenFailure.badSignature);
    });

    test('reports an unknown key id so the app can refresh the key list', () async {
      expect((await v.verify(token, otherJwks, day(1))).failure, TokenFailure.unknownKey);
    });

    test('rejects a tampered payload', () async {
      final parts = token.split('.');
      final forged = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1])))) as Map<String, dynamic>;
      (forged['regions'] as List).add({'id': 'goa', 'exp': null});
      final bad = '${parts[0]}.${base64Url.encode(utf8.encode(jsonEncode(forged))).replaceAll('=', '')}.${parts[2]}';
      expect((await v.verify(bad, jwks, day(1))).failure, TokenFailure.badSignature);
    });

    test('rejects malformed input without throwing', () async {
      for (final s in ['', 'garbage', 'a.b.c', '${token.split('.')[0]}.%%%.${token.split('.')[2]}']) {
        expect((await v.verify(s, jwks, day(1))).ok, isFalse, reason: s);
      }
    });

    test('rejects keys that are not Ed25519', () {
      expect(() => ed25519KeyFromPem('-----BEGIN PUBLIC KEY-----\nAAAA\n-----END PUBLIC KEY-----'), throwsFormatException);
    });
  });

  group('EntitlementService', () {
    late Directory dir;
    late DateTime device;
    late TrustedClock clock;
    late EntitlementService svc;

    TrustedClock makeClock() => TrustedClock(File(p.join(dir.path, 'clock.json')), deviceNow: () => device);
    EntitlementService makeService(TrustedClock c) => EntitlementService(file: File(p.join(dir.path, 'ent.json')), clock: c);

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('ent');
      device = day(0);
      clock = makeClock();
      svc = makeService(clock);
    });

    tearDown(() => dir.delete(recursive: true));

    test('no token means no access', () async {
      expect(await svc.check('malappuram'), Access.noToken);
      expect(await svc.needsRenewal(), isTrue);
    });

    test('grants owned regions and refuses others, fully offline', () async {
      expect((await svc.install(token, jwks)).ok, isTrue);
      expect(await svc.check('malappuram'), Access.granted);
      expect(await svc.check('nilgiris'), Access.granted);
      expect(await svc.check('goa'), Access.regionNotOwned);
      expect(await svc.ownedRegions(), {'malappuram', 'nilgiris'});
    });

    test('survives a restart: a new service instance reads the stored token', () async {
      await svc.install(token, jwks);
      expect(await makeService(makeClock()).check('malappuram'), Access.granted);
    });

    test('a bad token never replaces a good one', () async {
      await svc.install(token, jwks);
      expect((await svc.install('garbage', jwks)).ok, isFalse);
      expect(await svc.check('malappuram'), Access.granted);
    });

    test('expired passes and tokens are reported at the next check', () async {
      await svc.install(token, jwks);
      device = day(9);
      expect(await svc.check('nilgiris'), Access.regionNotOwned);
      expect(await svc.check('malappuram'), Access.granted);
      device = day(61);
      expect(await svc.check('malappuram'), Access.expired);
    });

    test('winding the phone clock back cannot revive an expired token', () async {
      await svc.install(token, jwks);
      device = day(61);
      expect(await svc.check('malappuram'), Access.expired);
      device = day(10);
      expect(await svc.check('malappuram'), Access.expired);
      expect(await clock.rolledBack, isTrue);
      expect(await makeService(makeClock()).check('malappuram'), Access.expired);
    });

    test('flags renewal when the token is within 7 days of expiry', () async {
      await svc.install(token, jwks);
      expect(await svc.needsRenewal(), isFalse);
      device = day(54);
      expect(await svc.needsRenewal(), isTrue);
    });

    test('a token signed with an unknown key asks for a key refresh', () async {
      await svc.install(token, jwks);
      final s = File(p.join(dir.path, 'ent.json'));
      s.writeAsStringSync(jsonEncode({'token': token, 'jwks': otherJwks}));
      expect(await svc.check('malappuram'), Access.unknownKey);
    });
  });
}
