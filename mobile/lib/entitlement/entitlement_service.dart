import 'dart:convert';
import 'dart:io';

import 'token.dart';
import 'trusted_clock.dart';

enum Access { granted, noToken, expired, regionNotOwned, unknownKey, invalid }

/// Offline entitlement checks. Nothing here touches the network: a token and the public keys are stored
/// on install (while online) and every later check verifies the signature locally.
class EntitlementService {
  EntitlementService({required this._file, required this.clock, TokenVerifier? verifier, this.renewBefore = const Duration(days: 7)})
      : _verifier = verifier ?? TokenVerifier();

  final File _file;
  final TrustedClock clock;
  final TokenVerifier _verifier;
  final Duration renewBefore;

  Future<({String token, Map<String, String> jwks})?> _load() async {
    if (!await _file.exists()) return null;
    try {
      final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      return (token: j['token'] as String, jwks: Map<String, String>.from(j['jwks'] as Map));
    } on Object {
      return null;
    }
  }

  /// Stores a freshly issued token. It is verified first, so a bad token never replaces a good one.
  Future<VerifyResult> install(String token, Map<String, String> jwks) async {
    final result = await _verifier.verify(token, jwks, await clock.now());
    if (!result.ok) return result;
    await clock.observe(result.claims!.issuedAt);
    await _file.parent.create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(jsonEncode({'token': token, 'jwks': jwks}), flush: true);
    await tmp.rename(_file.path);
    return result;
  }

  Future<VerifyResult?> _verifyStored() async {
    final s = await _load();
    return s == null ? null : _verifier.verify(s.token, s.jwks, await clock.now());
  }

  /// Decision for the moment a ride starts or a pack is downloaded. An expired token never interrupts a
  /// ride that is already running: callers only ask at start, never during guidance.
  Future<Access> check(String regionId) async => (await checkAll([regionId]))[regionId]!;

  /// Checks several regions against one verification of the stored token. Verifying the signature is the slow
  /// part, so a route that crosses many areas should not pay for it once per area.
  Future<Map<String, Access>> checkAll(Iterable<String> regionIds) async {
    final ids = regionIds.toList();
    final r = await _verifyStored();
    if (r == null) return {for (final id in ids) id: Access.noToken};
    if (!r.ok) {
      final a = switch (r.failure!) {
        TokenFailure.expired => Access.expired,
        TokenFailure.unknownKey => Access.unknownKey,
        _ => Access.invalid,
      };
      return {for (final id in ids) id: a};
    }
    final now = await clock.now();
    return {for (final id in ids) id: r.claims!.ownsRegion(id, now) ? Access.granted : Access.regionNotOwned};
  }

  /// The verified claims of the stored token, or null when there is none or it no longer verifies.
  Future<TokenClaims?> currentClaims() async => (await _verifyStored())?.claims;

  Future<Set<String>> ownedRegions() async {
    final r = await _verifyStored();
    return r?.claims?.ownedRegions(await clock.now()) ?? {};
  }

  /// True when no valid token exists or it expires soon, so a silent renewal should run on Wi-Fi.
  Future<bool> needsRenewal() async {
    final r = await _verifyStored();
    if (r == null || !r.ok) return true;
    return r.claims!.expiresAt.difference(await clock.now()) <= renewBefore;
  }
}
