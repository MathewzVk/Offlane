import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offlane/packs/downloader.dart';
import 'package:offlane/packs/manifest.dart';
import 'package:offlane/packs/pack_manager.dart';
import 'package:offlane/packs/pack_repository.dart';
import 'package:offlane/packs/pack_state.dart';
import 'package:path/path.dart' as p;

final backend = Platform.environment['OFFLANE_BACKEND'];

Future<Map<String, dynamic>> _post(Uri url) async {
  final c = HttpClient();
  final req = await c.postUrl(url)..headers.set('x-user-id', 'integration');
  final res = await req.close();
  final body = await res.transform(utf8.decoder).join();
  c.close();
  expect(res.statusCode, 200, reason: body);
  return jsonDecode(body) as Map<String, dynamic>;
}

void main() {
  test('downloads a real district pack from the backend and reaches READY', () async {
    final base = Uri.parse(backend!);
    final tmp = await Directory.systemTemp.createTemp('real');
    final built = await _post(base.resolve('regions/malappuram/pack'));
    final manager = PackManager(
      repo: FilePackRepository(File(p.join(tmp.path, 'state.json'))),
      root: Directory(p.join(tmp.path, 'packs')),
      manifestProvider: (_) async => ResolvedPack(
        PackManifest.fromJson(built['manifest'] as Map<String, dynamic>),
        Map<String, String>.from((built['urls'] as Map)['files'] as Map),
      ),
      downloader: Downloader(),
      freeSpace: () async => 1 << 40,
      baseUrl: base,
    );
    await manager.start('malappuram');
    final r = await manager.whenIdle('malappuram');
    // ignore: avoid_print
    print('status=${r.status.name} bytes=${r.bytesDone} coverage=${r.manifest!.coverage.pct}% files=${r.manifest!.files.map((f) => f.name).toList()}');
    expect(r.status, PackStatus.ready, reason: r.error?.message);
    expect(r.manifest!.coverage.complete, isTrue);
    for (final f in r.manifest!.files) {
      expect(await File(p.join(tmp.path, 'packs', 'malappuram', f.name)).length(), f.bytes);
    }
    await tmp.delete(recursive: true);
  }, skip: backend == null ? 'set OFFLANE_BACKEND to run' : false);
}
