import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:offlane/entitlement/network_info.dart';
import 'package:offlane/packs/downloader.dart';
import 'package:offlane/packs/manifest.dart';
import 'package:offlane/packs/pack_manager.dart';
import 'package:offlane/packs/pack_repository.dart';
import 'package:offlane/packs/pack_state.dart';
import 'package:path/path.dart' as p;

import 'support/test_server.dart';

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

void main() {
  const id = 'route1';
  final hash = 'c' * 64;
  late TestServer server;
  late Directory dir;
  late Map<String, Uint8List> files;
  late PackManifest manifest;
  late FakeNetwork net;
  var always = false;

  PackManager make({int auto = 0}) => PackManager(
        repo: FilePackRepository(File(p.join(dir.path, 'state.json'))),
        root: Directory(p.join(dir.path, 'packs')),
        manifestProvider: (_) async => ResolvedPack(manifest, urlsFor(manifest)),
        downloader: Downloader(retryDelay: const Duration(milliseconds: 5)),
        freeSpace: () async => 1 << 40,
        baseUrl: server.base,
        network: net,
        cellularAlways: () async => always,
        cellularAutoBytes: auto,
      );

  setUp(() async {
    files = {'core.pmtiles': bytesOf(30000, seed: 3), 'mid.pmtiles': bytesOf(9000, seed: 7)};
    server = await TestServer(files).start();
    dir = await Directory.systemTemp.createTemp('cell');
    manifest = manifestFor(hash, files);
    net = FakeNetwork();
    always = false;
  });

  tearDown(() async {
    await server.stop();
    await dir.delete(recursive: true);
  });

  test('on Wi-Fi the download just runs', () async {
    final m = make();
    await m.start(id);
    expect((await m.whenIdle(id)).status, PackStatus.ready);
  });

  test('on mobile data it waits for Wi-Fi, says how much is left, and sends no requests', () async {
    net.kind = NetworkKind.cellular;
    final m = make();
    final r = await m.start(id);
    expect(r.status, PackStatus.paused);
    expect(r.error!.kind, PackErrorKind.needsWifi);
    expect(r.error!.needBytes, 39000);
    expect(r.error!.message, contains('Wi-Fi'));
    expect(r.error!.message, contains('1 MB'));
    expect(server.requests, isEmpty);
  });

  test('the rider can choose to download over mobile data this one time', () async {
    net.kind = NetworkKind.cellular;
    final m = make();
    await m.start(id);
    await m.start(id, allowCellular: true);
    final r = await m.whenIdle(id);
    expect(r.status, PackStatus.ready);
    expect(r.error, isNull);
  });

  test('"just this time" does not carry over to the next pack', () async {
    net.kind = NetworkKind.cellular;
    final m = make();
    await m.start(id, allowCellular: true);
    await m.whenIdle(id);
    final other = await m.start('route2');
    expect(other.status, PackStatus.paused);
    expect(other.error!.kind, PackErrorKind.needsWifi);
  });

  test('the standing "allow mobile data" setting lets downloads run on cellular', () async {
    net.kind = NetworkKind.cellular;
    always = true;
    final m = make();
    await m.start(id);
    expect((await m.whenIdle(id)).status, PackStatus.ready);
  });

  test('with no connection it pauses without trying the network', () async {
    net.kind = NetworkKind.none;
    final m = make();
    final r = await m.start(id);
    expect(r.status, PackStatus.paused);
    expect(r.error!.kind, PackErrorKind.network);
    expect(server.requests, isEmpty);
  });

  test('losing Wi-Fi mid-download pauses it, and Wi-Fi returning resumes it automatically', () async {
    server.chunkSize = 1000;
    server.chunkDelay = const Duration(milliseconds: 10);
    final m = make()..watchNetwork();
    final started = m.updates.firstWhere((r) => r.bytesDone > 3000);
    await m.start(id);
    await started;

    net.switchTo(NetworkKind.cellular);
    await m.whenIdle(id);
    final r = await m.get(id);
    expect(r.status, PackStatus.paused);
    expect(r.error!.kind, PackErrorKind.needsWifi);
    expect(r.error!.needBytes, lessThan(39000));

    server.chunkDelay = Duration.zero;
    final finished = m.updates.firstWhere((u) => u.status == PackStatus.ready).timeout(const Duration(seconds: 15));
    net.switchTo(NetworkKind.wifi);
    expect((await finished).status, PackStatus.ready);
    await m.dispose();
  });

  test('choosing mobile data after the pause continues from the partial file', () async {
    server.chunkSize = 1000;
    server.chunkDelay = const Duration(milliseconds: 10);
    final m = make()..watchNetwork();
    final started = m.updates.firstWhere((r) => r.bytesDone > 3000);
    await m.start(id);
    await started;
    net.switchTo(NetworkKind.cellular);
    await m.whenIdle(id);

    server.chunkDelay = Duration.zero;
    server.requests.clear();
    await m.start(id, allowCellular: true);
    expect((await m.whenIdle(id)).status, PackStatus.ready);
    expect(server.requests.first.range, startsWith('bytes='));
    await m.dispose();
  });

  test('a download the rider paused by hand is not auto-resumed when Wi-Fi returns', () async {
    server.chunkSize = 1000;
    server.chunkDelay = const Duration(milliseconds: 10);
    final m = make()..watchNetwork();
    final started = m.updates.firstWhere((r) => r.bytesDone > 3000);
    await m.start(id);
    await started;
    await m.pause(id);

    net.switchTo(NetworkKind.wifi);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect((await m.get(id)).status, PackStatus.paused);
    await m.dispose();
  });

  test('with the standing setting on, switching to mobile data does not interrupt a download', () async {
    always = true;
    server.chunkSize = 1000;
    server.chunkDelay = const Duration(milliseconds: 5);
    final m = make()..watchNetwork();
    final started = m.updates.firstWhere((r) => r.bytesDone > 3000);
    await m.start(id);
    await started;
    net.switchTo(NetworkKind.cellular);
    expect((await m.whenIdle(id)).status, PackStatus.ready);
    await m.dispose();
  });

  group('size threshold and warning', () {
    test('a small download runs on mobile data and warns the rider', () async {
      net.kind = NetworkKind.cellular;
      final m = make(auto: 10 * 1000 * 1000);
      final notices = <CellularNotice>[];
      m.notices.listen(notices.add);
      await m.start(id);
      expect((await m.whenIdle(id)).status, PackStatus.ready);
      await Future<void>.delayed(Duration.zero);
      expect(notices.single.reason, CellularReason.smallDownload);
      expect(notices.single.bytes, 39000);
      expect(notices.single.message, 'Downloading 1 MB over mobile data.');
      await m.dispose();
    });

    test('a download above the threshold waits for Wi-Fi and asks first', () async {
      net.kind = NetworkKind.cellular;
      final m = make(auto: 1000);
      final notices = <CellularNotice>[];
      m.notices.listen(notices.add);
      final r = await m.start(id);
      expect(r.status, PackStatus.paused);
      expect(r.error!.kind, PackErrorKind.needsWifi);
      expect(notices, isEmpty);
      expect(server.requests, isEmpty);
      await m.dispose();
    });

    test('the threshold is about what is left, so a mostly-finished pack can finish on mobile data', () async {
      await File(p.join(dir.path, 'packs', id, 'core.pmtiles.part')).create(recursive: true);
      await File(p.join(dir.path, 'packs', id, 'core.pmtiles.part')).writeAsBytes(files['core.pmtiles']!.sublist(0, 30000));
      net.kind = NetworkKind.cellular;
      final blocked = await make(auto: 5000).start(id);
      expect(blocked.status, PackStatus.paused);
      expect(blocked.error!.needBytes, 9000);

      final m = make(auto: 10000);
      await m.start(id);
      expect((await m.whenIdle(id)).status, PackStatus.ready);
      await m.dispose();
    });

    test('the rider choice and the standing setting also warn', () async {
      net.kind = NetworkKind.cellular;
      final m = make();
      final notices = <CellularNotice>[];
      m.notices.listen(notices.add);
      await m.start(id, allowCellular: true);
      await m.whenIdle(id);
      always = true;
      await m.start('route2');
      await m.whenIdle('route2');
      await Future<void>.delayed(Duration.zero);
      expect(notices.map((n) => n.reason), [CellularReason.riderChoice, CellularReason.standingSetting]);
      await m.dispose();
    });

    test('Wi-Fi downloads show no mobile data warning', () async {
      final m = make(auto: 10 * 1000 * 1000);
      final notices = <CellularNotice>[];
      m.notices.listen(notices.add);
      await m.start(id);
      await m.whenIdle(id);
      await Future<void>.delayed(Duration.zero);
      expect(notices, isEmpty);
      await m.dispose();
    });

    test('switching to mobile data mid-download keeps going if what is left is under the threshold', () async {
      server.chunkSize = 1000;
      server.chunkDelay = const Duration(milliseconds: 5);
      final m = make(auto: 38000)..watchNetwork();
      final notices = <CellularNotice>[];
      m.notices.listen(notices.add);
      final started = m.updates.firstWhere((r) => r.bytesDone > 3000);
      await m.start(id);
      await started;
      net.switchTo(NetworkKind.cellular);
      expect((await m.whenIdle(id)).status, PackStatus.ready);
      expect(notices.single.reason, CellularReason.smallDownload);
      await m.dispose();
    });

    test('switching to mobile data mid-download pauses it if what is left is over the threshold', () async {
      server.chunkSize = 1000;
      server.chunkDelay = const Duration(milliseconds: 10);
      final m = make(auto: 20000)..watchNetwork();
      final started = m.updates.firstWhere((r) => r.bytesDone > 3000);
      await m.start(id);
      await started;
      net.switchTo(NetworkKind.cellular);
      await m.whenIdle(id);
      final r = await m.get(id);
      expect(r.status, PackStatus.paused);
      expect(r.error!.kind, PackErrorKind.needsWifi);
      await m.dispose();
    });
  });
}
