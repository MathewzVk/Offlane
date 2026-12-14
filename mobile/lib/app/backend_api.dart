import 'dart:convert';
import 'dart:io';

import '../packs/manifest.dart';
import '../packs/pack_manager.dart';

class HomeArea {
  const HomeArea({required this.id, required this.name, required this.lng, required this.lat});
  final String id;
  final String name;
  final double lng;
  final double lat;

  factory HomeArea.fromJson(Map<String, dynamic> j) =>
      HomeArea(id: j['regionId'] as String, name: j['name'] as String, lng: (j['lng'] as num).toDouble(), lat: (j['lat'] as num).toDouble());
}

class Crossing {
  const Crossing({required this.id, required this.name, required this.approxKm, required this.owned});
  final String id;
  final String name;
  final double approxKm;
  final bool owned;

  factory Crossing.fromJson(Map<String, dynamic> j) =>
      Crossing(id: j['id'] as String, name: j['name'] as String, approxKm: (j['approxKm'] as num).toDouble(), owned: j['owned'] as bool);
}

class BackendError implements Exception {
  const BackendError(this.status, this.message, [this.details = const {}]);
  final int status;
  final String message;

  /// The rest of the error body, for example `needsUnlock` on a 403.
  final Map<String, dynamic> details;
  @override
  String toString() => 'BackendError($status): $message';
}

/// Plain JSON calls to the Offlane backend. Entitlement token endpoints live in [HttpEntitlementApi] instead,
/// because they must obey the navigation guard.
class BackendApi {
  BackendApi({required this.baseUrl, required this.userId, HttpClient? client}) : _client = client ?? (HttpClient()..idleTimeout = Duration.zero);

  final Uri baseUrl;
  final String Function() userId;
  final HttpClient _client;

  Future<dynamic> _send(String method, String path, [Object? body]) async {
    final req = await _client.openUrl(method, baseUrl.resolve(path)).timeout(const Duration(seconds: 20));
    req.headers.set('x-user-id', userId());
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(body)));
    }
    final res = await req.close().timeout(const Duration(minutes: 3));
    final text = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) {
      var msg = text;
      var details = <String, dynamic>{};
      try {
        details = jsonDecode(text) as Map<String, dynamic>;
        msg = details['error'] as String? ?? text;
      } on Object {
        // keep the raw body
      }
      throw BackendError(res.statusCode, msg, details);
    }
    return jsonDecode(text);
  }

  /// Grants the free home area: the hexagon that contains the rider's approximate location.
  Future<HomeArea> signup({required double lng, required double lat}) async =>
      HomeArea.fromJson(await _send('POST', 'signup', {'lng': lng, 'lat': lat}) as Map<String, dynamic>);

  /// A road-following route through the waypoints, from the routing service.
  Future<({Map<String, dynamic> route, double km, int minutes})> planRoute(List<List<double>> waypoints) async {
    final r = await _send('POST', 'routes/plan', {'waypoints': waypoints}) as Map<String, dynamic>;
    return (route: r['route'] as Map<String, dynamic>, km: (r['distanceKm'] as num).toDouble(), minutes: (r['durationMin'] as num).toInt());
  }

  ResolvedPack _resolved(dynamic r) {
    final m = r as Map<String, dynamic>;
    return ResolvedPack(
      PackManifest.fromJson(m['manifest'] as Map<String, dynamic>),
      Map<String, String>.from((m['urls'] as Map<String, dynamic>)['files'] as Map),
    );
  }

  Future<ResolvedPack> buildRoutePack(Map<String, dynamic> route) async => _resolved(await _send('POST', 'packs', {'route': route}));

  Future<ResolvedPack> buildRegionPack(String regionId) async => _resolved(await _send('POST', 'regions/$regionId/pack'));

  Future<int> estimateBytes(Map<String, dynamic> route) async => ((await _send('POST', 'packs/estimate', {'route': route})) as Map<String, dynamic>)['bytes'] as int;

  Future<List<Crossing>> routeRegions(Map<String, dynamic> route) async {
    final r = await _send('POST', 'routes/regions', {'route': route}) as Map<String, dynamic>;
    return [for (final c in r['crossings'] as List) Crossing.fromJson(c as Map<String, dynamic>)];
  }

  /// Records a purchase. The backend does not verify store receipts yet, so this is a stand-in for billing.
  Future<void> purchase(String regionId, String product) => _send('POST', 'purchases', {'regionId': regionId, 'product': product});

  void close() => _client.close(force: true);
}
