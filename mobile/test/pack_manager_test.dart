import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:offlane/packs/downloader.dart';
import 'package:offlane/packs/manifest.dart';
import 'package:offlane/packs/pack_manager.dart';
import 'package:offlane/packs/pack_repository.dart';
import 'package:offlane/packs/pack_state.dart';
import 'package:path/path.dart' as p;

import 'support/test_server.dart';

void main() {
  const id = 'route1';
  final hash = 'a' * 64;
  late TestServer server;
  late Directory dir;
  late Map<String, Uint8List> files;
  late PackManifest good;
  var free = 1 << 40;
  var provided = 0;
  late PackManifest next;

  PackManager makeManager({FilePackRepository? repo, DateTime Function()? now}) => PackManager(
        repo: repo ?? FilePackRepository(File(p.join(dir.path, 'state.json'))),
        root: Directory(p.join(dir.path, 'packs')),
        manifestProvider: (_) async {
          provided++;
          return ResolvedPack(next, urlsFor(next));
        },
        downloader: Downloader(retryDelay: const Duration(milliseconds: 5)),
        freeSpace: () async => free,
        baseUrl: server.base,
        now: now ?? () => DateTime.utc(2026, 1, 2),
      );

  setUp(() async {
    files = {'core.pmtiles': bytesOf(30000, seed: 3), 'mid.pmtiles': bytesOf(9000, seed: 7), 'poi.sqlite': bytesOf(2000, seed: 9)};
    server = await TestServer({for (final e in files.entries) e.key: e.value}).start();
    dir = await Directory.systemTemp.createTemp('pm');
    good = manifestFor(hash, files, total: 100, present: 100);
    next = good;
    free = 1 << 40;
    provided = 0;
  });

  tearDown(() async {
    await server.stop();
    await dir.delete(recursive: true);
  });

  test('downloads every file, verifies, and reaches READY with all bytes on disk', () async {
    final m = makeManager();
    final seen = <PackStatus>[];
    final sub = m.updates.listen((r) => seen.add(r.status));
    await m.start(id);
    final r = await m.whenIdle(id);
    await sub.cancel();
    expect(r.status, PackStatus.ready);
    expect(r.progress, 1.0);
    expect(r.downloadedAt, isNotNull);
    for (final e in files.entries) {
      expect(await File(p.join(dir.path, 'packs', id, e.key)).readAsBytes(), e.value);
    }
    expect(seen, containsAllInOrder([PackStatus.queued, PackStatus.downloading, PackStatus.verifying, PackStatus.ready]));
  });

  test('READY is withheld when map coverage is below 100%, and retry fetches a complete manifest', () async {
    next = manifestFor(hash, files, total: 100, present: 94, pct: 94.3);
    final m = makeManager();
    await m.start(id);
    var r = await m.whenIdle(id);
    expect(r.status, PackStatus.failed);
    expect(r.error!.kind, PackErrorKind.incompleteCoverage);
    expect(r.error!.message, contains('Map covers 94%'));
    expect(r.isOfflineReady(DateTime.utc(2026, 1, 2)), isFalse);

    next = good;
    await m.start(id);
    r = await m.whenIdle(id);
    expect(r.status, PackStatus.ready);
    expect(provided, 2);
  });

  test('checks free space first and reports the size needed', () async {
    free = 1000;
    final m = makeManager();
    await m.start(id);
    final r = await m.whenIdle(id);
    expect(r.status, PackStatus.failed);
    expect(r.error!.kind, PackErrorKind.lowStorage);
    expect(r.error!.needBytes, greaterThan(41000));
    expect(r.error!.message, contains('MB'));
    expect(r.error!.message, contains('Clear completed packs'));
    expect(server.requests, isEmpty);
  });

  test('a corrupt download is repaired automatically and still reaches READY', () async {
    server.corruptResponses = 1;
    final m = makeManager();
    await m.start(id);
    expect((await m.whenIdle(id)).status, PackStatus.ready);
  });

  test('losing the network pauses the pack, and start() resumes it', () async {
    final m = PackManager(
      repo: FilePackRepository(File(p.join(dir.path, 'state.json'))),
      root: Directory(p.join(dir.path, 'packs')),
      manifestProvider: (_) async => ResolvedPack(next, urlsFor(next)),
      downloader: Downloader(maxRetries: 1, retryDelay: const Duration(milliseconds: 5)),
      freeSpace: () async => free,
      baseUrl: server.base,
    );
    server.dropOnce = false;
    server.dropAfterBytes = 0;
    await m.start(id);
    var r = await m.whenIdle(id);
    expect(r.status, PackStatus.paused);
    expect(r.error!.kind, PackErrorKind.network);

    server.dropAfterBytes = null;
    await m.start(id);
    r = await m.whenIdle(id);
    expect(r.status, PackStatus.ready);
  });

  test('pause stops mid-download and resume finishes it', () async {
    server.chunkSize = 1000;
    server.chunkDelay = const Duration(milliseconds: 10);
    final m = makeManager();
    final firstBytes = m.updates.firstWhere((r) => r.bytesDone > 3000);
    await m.start(id);
    await firstBytes;
    var r = await m.pause(id);
    expect(r.status, PackStatus.paused);

    server.chunkDelay = Duration.zero;
    await m.start(id);
    r = await m.whenIdle(id);
    expect(r.status, PackStatus.ready);
  });

  test('state survives an app restart: interrupted downloads become PAUSED and resume', () async {
    server.chunkSize = 1000;
    server.chunkDelay = const Duration(milliseconds: 10);
    final stateFile = File(p.join(dir.path, 'state.json'));
    final first = makeManager(repo: FilePackRepository(stateFile));
    final progressed = first.updates.firstWhere((r) => r.bytesDone > 3000);
    await first.start(id);
    await progressed;
    final killedMidDownload = await FilePackRepository(stateFile).get(id);
    expect(killedMidDownload!.status, PackStatus.downloading);
    await first.pause(id);
    // simulate the process dying while the record still said "downloading"
    await FilePackRepository(stateFile).save(killedMidDownload);

    server.chunkDelay = Duration.zero;
    provided = 0;
    final second = makeManager(repo: FilePackRepository(stateFile));
    await second.recover();
    expect((await second.get(id)).status, PackStatus.paused);
    await second.start(id);
    expect((await second.whenIdle(id)).status, PackStatus.ready);
    expect(provided, 0);
  });

  test('a READY pack is not downloaded again, but is once it expires', () async {
    var now = DateTime.utc(2026, 1, 2);
    final m = makeManager(now: () => now);
    await m.start(id);
    await m.whenIdle(id);
    server.requests.clear();
    await m.start(id);
    expect(server.requests, isEmpty);

    now = DateTime.utc(2026, 4, 1);
    expect((await m.get(id)).effectiveStatus(now), PackStatus.expired);
    next = manifestFor(hash, files, expires: DateTime.utc(2026, 8, 1));
    await m.start(id);
    expect((await m.whenIdle(id)).status, PackStatus.ready);
  });

  test('delete removes the files and the record', () async {
    final m = makeManager();
    await m.start(id);
    await m.whenIdle(id);
    await m.delete(id);
    expect(await Directory(p.join(dir.path, 'packs', id)).exists(), isFalse);
    expect((await m.get(id)).status, PackStatus.notDownloaded);
  });
}
