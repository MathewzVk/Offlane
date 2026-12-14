import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:offlane/packs/manifest.dart';

/// Minimal CDN stand-in with Range support and switchable faults.
class TestServer {
  TestServer(this.files);

  final Map<String, Uint8List> files;
  late HttpServer _server;
  final requests = <({String path, String? range})>[];

  int? dropAfterBytes;
  bool dropOnce = true;
  int corruptResponses = 0;
  bool ignoreRange = false;
  Duration chunkDelay = Duration.zero;
  int chunkSize = 4096;

  Uri get base => Uri.parse('http://127.0.0.1:${_server.port}/');

  Future<TestServer> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_handle);
    return this;
  }

  Future<void> stop() => _server.close(force: true);

  Future<void> _handle(HttpRequest req) async {
    final name = req.uri.pathSegments.last;
    final data = files[name];
    final range = req.headers.value(HttpHeaders.rangeHeader);
    requests.add((path: req.uri.path, range: range));
    if (data == null) {
      req.response.statusCode = 404;
      await req.response.close();
      return;
    }
    var start = 0;
    var body = data;
    final m = ignoreRange ? null : RegExp(r'bytes=(\d+)-').firstMatch(range ?? '');
    if (m != null) {
      start = int.parse(m.group(1)!);
      if (start >= data.length) {
        req.response.statusCode = 416;
        req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */${data.length}');
        await req.response.close();
        return;
      }
      body = Uint8List.sublistView(data, start);
      req.response.statusCode = 206;
      req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-${data.length - 1}/${data.length}');
    }
    if (corruptResponses > 0 && m == null) {
      corruptResponses--;
      body = Uint8List.fromList(body)..[0] ^= 0xff;
    }
    final limit = dropAfterBytes;
    if (limit != null && limit < body.length) {
      if (dropOnce) dropAfterBytes = null;
      final status = req.response.statusCode;
      final cr = req.response.headers.value(HttpHeaders.contentRangeHeader);
      final socket = await req.response.detachSocket(writeHeaders: false);
      final head = StringBuffer('HTTP/1.1 $status ${status == 206 ? 'Partial Content' : 'OK'}\r\n')
        ..write('content-length: ${body.length}\r\n');
      if (cr != null) head.write('content-range: $cr\r\n');
      head.write('\r\n');
      socket.add(ascii.encode(head.toString()));
      socket.add(Uint8List.sublistView(body, 0, limit));
      await socket.flush();
      socket.destroy();
      return;
    }
    req.response.headers.contentLength = body.length;
    try {
      for (var o = 0; o < body.length; o += chunkSize) {
        req.response.add(Uint8List.sublistView(body, o, (o + chunkSize).clamp(0, body.length)));
        await req.response.flush();
        if (chunkDelay > Duration.zero) await Future<void>.delayed(chunkDelay);
      }
      await req.response.close();
    } catch (_) {}
  }
}

Uint8List bytesOf(int n, {int seed = 1}) => Uint8List.fromList(List.generate(n, (i) => (i * 31 + seed) & 0xff));

String sha(Uint8List b) => sha256.convert(b).toString();

PackManifest manifestFor(String hash, Map<String, Uint8List> files, {double pct = 100, int present = 100, int total = 100, DateTime? expires}) {
  final created = DateTime.utc(2026, 1, 1);
  return PackManifest(
    version: 1,
    routeHash: hash,
    createdAt: created,
    expiresAt: expires ?? created.add(const Duration(days: 60)),
    totalBytes: files.values.fold(0, (a, b) => a + b.length),
    files: [for (final e in files.entries) ManifestFile(name: e.key, kind: 'map', bytes: e.value.length, sha256: sha(e.value))],
    coverage: Coverage(total: total, present: present, pct: pct),
  );
}

Map<String, String> urlsFor(PackManifest m) => {for (final f in m.files) f.name: '/packs/${m.routeHash}/${f.name}'};

String jsonOf(PackManifest m) => jsonEncode(m.toJson());
