import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

class RegionGrant {
  const RegionGrant(this.id, this.expiresAt);

  final String id;

  /// Null means permanent (until the token itself expires).
  final DateTime? expiresAt;

  bool activeAt(DateTime now) => expiresAt == null || expiresAt!.isAfter(now);
}

class TokenClaims {
  const TokenClaims({required this.sub, required this.issuedAt, required this.expiresAt, required this.regions});

  final String sub;
  final DateTime issuedAt;
  final DateTime expiresAt;
  final List<RegionGrant> regions;

  bool ownsRegion(String id, DateTime now) => regions.any((r) => r.id == id && r.activeAt(now));

  Set<String> ownedRegions(DateTime now) => {for (final r in regions) if (r.activeAt(now)) r.id};
}

enum TokenFailure { malformed, unknownKey, badSignature, expired }

class VerifyResult {
  const VerifyResult.ok(TokenClaims this.claims) : failure = null;
  const VerifyResult.fail(TokenFailure this.failure) : claims = null;

  final TokenClaims? claims;
  final TokenFailure? failure;

  bool get ok => claims != null;
}

const _spkiPrefix = [0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00];

/// Extracts the raw 32-byte Ed25519 public key from a PEM SubjectPublicKeyInfo block.
Uint8List ed25519KeyFromPem(String pem) {
  final b64 = pem.replaceAll(RegExp(r'-----[A-Z ]+-----|\s'), '');
  final der = base64.decode(b64);
  if (der.length != _spkiPrefix.length + 32) throw const FormatException('not an Ed25519 SPKI key');
  for (var i = 0; i < _spkiPrefix.length; i++) {
    if (der[i] != _spkiPrefix[i]) throw const FormatException('not an Ed25519 SPKI key');
  }
  return Uint8List.fromList(der.sublist(_spkiPrefix.length));
}

/// Verifies backend-issued EdDSA JWTs using only public keys, so it works with no network.
class TokenVerifier {
  TokenVerifier({Ed25519? algorithm}) : _ed = algorithm ?? Ed25519();

  final Ed25519 _ed;

  Future<VerifyResult> verify(String token, Map<String, String> publicKeysPem, DateTime now) async {
    final parts = token.split('.');
    if (parts.length != 3) return const VerifyResult.fail(TokenFailure.malformed);
    try {
      final head = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[0])))) as Map<String, dynamic>;
      final pem = publicKeysPem[head['kid']];
      if (head['alg'] != 'EdDSA' || pem == null) return const VerifyResult.fail(TokenFailure.unknownKey);
      final ok = await _ed.verify(
        utf8.encode('${parts[0]}.${parts[1]}'),
        signature: Signature(base64Url.decode(base64Url.normalize(parts[2])), publicKey: SimplePublicKey(ed25519KeyFromPem(pem), type: KeyPairType.ed25519)),
      );
      if (!ok) return const VerifyResult.fail(TokenFailure.badSignature);
      final c = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1])))) as Map<String, dynamic>;
      final claims = TokenClaims(
        sub: c['sub'] as String,
        issuedAt: DateTime.fromMillisecondsSinceEpoch((c['iat'] as num).toInt() * 1000, isUtc: true),
        expiresAt: DateTime.fromMillisecondsSinceEpoch((c['exp'] as num).toInt() * 1000, isUtc: true),
        regions: [
          for (final r in c['regions'] as List)
            RegionGrant(
              (r as Map<String, dynamic>)['id'] as String,
              r['exp'] == null ? null : DateTime.fromMillisecondsSinceEpoch((r['exp'] as num).toInt(), isUtc: true),
            ),
        ],
      );
      if (!claims.expiresAt.isAfter(now)) return const VerifyResult.fail(TokenFailure.expired);
      return VerifyResult.ok(claims);
    } on Object {
      return const VerifyResult.fail(TokenFailure.malformed);
    }
  }
}
