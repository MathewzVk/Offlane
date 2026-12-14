import 'dart:convert';
import 'dart:io';

import 'navigation_guard.dart';

abstract class EntitlementApi {
  Future<String> fetchToken();
  Future<Map<String, String>> fetchJwks();
}

/// The only code that talks to the entitlement endpoints. Every request first asks the [NavigationGuard],
/// so a call can never leave the device during navigation. [callCount] and [blockedCount] let QA verify that.
class HttpEntitlementApi implements EntitlementApi {
  HttpEntitlementApi({required this.baseUrl, required this.userId, required this.guard, HttpClient? client}) : _client = client ?? (HttpClient()..idleTimeout = Duration.zero);

  final Uri baseUrl;
  final String Function() userId;
  final NavigationGuard guard;
  final HttpClient _client;

  int callCount = 0;
  int blockedCount = 0;

  Future<Map<String, dynamic>> _getJson(String path) async {
    if (guard.active) {
      blockedCount++;
      throw const NavigationActiveError();
    }
    callCount++;
    final req = await _client.getUrl(baseUrl.resolve(path)).timeout(const Duration(seconds: 15));
    req.headers.set('x-user-id', userId());
    final res = await req.close().timeout(const Duration(seconds: 15));
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}', uri: req.uri);
    return jsonDecode(body) as Map<String, dynamic>;
  }

  @override
  Future<String> fetchToken() async => (await _getJson('entitlements/token'))['token'] as String;

  @override
  Future<Map<String, String>> fetchJwks() async => Map<String, String>.from(await _getJson('.well-known/jwks'));

  void close() => _client.close(force: true);
}
