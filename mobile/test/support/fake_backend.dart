import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:offlane/app/location.dart';
import 'package:offlane/entitlement/network_info.dart';

import 'test_server.dart';

class FakeLocation implements LocationProvider {
  LocationResult result = const LocationResult.ok(76.2262, 11.2745);
  int settingsOpened = 0;

  @override
  Future<LocationResult> current() async => result;

  @override
  Future<void> openSettings() async => settingsOpened++;
}

class FakeNetwork implements NetworkInfo {
  NetworkKind kind = NetworkKind.wifi;
  final _c = StreamController<NetworkKind>.broadcast();

  @override
  Future<NetworkKind> current() async => kind;

  @override
  Stream<NetworkKind> get changes => _c.stream;

  void switchTo(NetworkKind k) {
    kind = k;
    _c.add(k);
  }
}

/// An in-process stand-in for the Offlane backend, with real signed tokens from the fixture file.
class FakeBackend {
  FakeBackend(this.fixture, {Uint8List? mapBytes}) : mapBytes = mapBytes ?? bytesOf(30000, seed: 5);

  final Map<String, dynamic> fixture;
  final Uint8List mapBytes;
  late HttpServer _server;
  bool nilgirisOwned = false;
  bool roadsAvailable = false;
  int tokenRequests = 0;
  int packBuilds = 0;
  final paths = <String>[];
  final signups = <Map<String, dynamic>>[];

  Uri get base => Uri.parse('http://127.0.0.1:${_server.port}/');

  Future<FakeBackend> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_handle);
    return this;
  }

  Future<void> stop() => _server.close(force: true);

  Map<String, dynamic> _manifest() {
    final m = manifestFor('f' * 64, {'map.pmtiles': mapBytes});
    return {...m.toJson(), 'bounds': [76.1, 11.2, 76.5, 11.6]};
  }

  Future<void> _handle(HttpRequest req) async {
    paths.add('${req.method} ${req.uri.path}');
    final body = utf8.decode(await req.fold<List<int>>([], (a, b) => a..addAll(b)));
    dynamic out;
    switch ('${req.method} ${req.uri.path}') {
      case 'POST /signup':
        final b = jsonDecode(body) as Map<String, dynamic>;
        signups.add(b);
        out = {'regionId': 'malappuram', 'name': 'Malappuram area', 'lng': b['lng'], 'lat': b['lat']};
      case 'GET /.well-known/jwks':
        out = fixture['jwks'];
      case 'GET /entitlements/token':
        tokenRequests++;
        out = {'token': nilgirisOwned ? fixture['tokenWithNilgiris'] : fixture['tokenHomeOnly']};
      case 'POST /routes/plan':
        if (!roadsAvailable) {
          req.response.statusCode = 503;
          await req.response.close();
          return;
        }
        final wps = (jsonDecode(body) as Map<String, dynamic>)['waypoints'] as List;
        out = {
          'route': {
            'type': 'Feature',
            'properties': {'source': 'valhalla'},
            'geometry': {
              'type': 'LineString',
              'coordinates': [wps.first, [76.25, 11.3], [76.4, 11.42], wps.last],
            },
          },
          'distanceKm': 42.5,
          'durationMin': 75,
        };
      case 'POST /packs/estimate':
        out = {'bytes': 1234567};
      case 'POST /routes/regions':
        out = {
          'crossings': [
            {'id': 'malappuram', 'name': 'Malappuram area', 'lng': 76.2, 'lat': 11.3, 'approxKm': 28.5, 'owned': true},
            {'id': 'nilgiris', 'name': 'Nilgiris area', 'lng': 76.5, 'lat': 11.5, 'approxKm': 10.5, 'owned': nilgirisOwned},
          ],
        };
      case 'POST /purchases':
        nilgirisOwned = true;
        out = {'ok': true};
      case 'POST /packs':
        if (!nilgirisOwned) {
          req.response.statusCode = 403;
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({'error': 'Unlock these areas first', 'needsUnlock': []}));
          await req.response.close();
          return;
        }
        packBuilds++;
        out = {
          'routeHash': 'f' * 64,
          'cached': packBuilds > 1,
          'manifest': _manifest(),
          'urls': {'files': {'map.pmtiles': '/packs/${'f' * 64}/map.pmtiles'}},
        };
      case 'GET /packs/ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff/map.pmtiles':
        req.response.headers.contentLength = mapBytes.length;
        req.response.add(mapBytes);
        await req.response.close();
        return;
    }
    if (out == null) {
      req.response.statusCode = 404;
      await req.response.close();
      return;
    }
    req.response.headers.contentType = ContentType.json;
    req.response.write(jsonEncode(out));
    await req.response.close();
  }
}
