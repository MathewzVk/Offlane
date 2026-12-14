import 'package:flutter_test/flutter_test.dart';
import 'package:offlane/packs/pack_state.dart';

import 'support/test_server.dart';

void main() {
  final files = {'core.pmtiles': bytesOf(100)};
  final t0 = DateTime.utc(2026, 1, 1);

  test('walks the happy path NOT_DOWNLOADED to READY', () {
    var r = const PackRecord(id: 'a');
    for (final s in [PackStatus.queued, PackStatus.downloading, PackStatus.verifying, PackStatus.ready]) {
      r = r.transition(s);
      expect(r.status, s);
    }
  });

  test('rejects invalid transitions', () {
    const r = PackRecord(id: 'a');
    expect(() => r.transition(PackStatus.ready), throwsStateError);
    expect(() => r.transition(PackStatus.downloading), throwsStateError);
    expect(() => r.transition(PackStatus.queued).transition(PackStatus.ready), throwsStateError);
  });

  test('PAUSED and FAILED can be retried via QUEUED', () {
    final queued = const PackRecord(id: 'a').transition(PackStatus.queued);
    expect(queued.transition(PackStatus.paused).transition(PackStatus.queued).status, PackStatus.queued);
    expect(queued.transition(PackStatus.failed).transition(PackStatus.queued).status, PackStatus.queued);
  });

  test('READY becomes STALE after 30 days and EXPIRED at the manifest expiry', () {
    final r = PackRecord(
      id: 'a',
      status: PackStatus.ready,
      manifest: manifestFor('h', files, expires: t0.add(const Duration(days: 60))),
      downloadedAt: t0,
    );
    expect(r.effectiveStatus(t0.add(const Duration(days: 29))), PackStatus.ready);
    expect(r.effectiveStatus(t0.add(const Duration(days: 31))), PackStatus.stale);
    expect(r.effectiveStatus(t0.add(const Duration(days: 61))), PackStatus.expired);
    expect(r.isOfflineReady(t0.add(const Duration(days: 31))), isTrue);
    expect(r.isOfflineReady(t0.add(const Duration(days: 61))), isFalse);
  });

  test('round-trips through JSON (state survives restart)', () {
    final r = PackRecord(
      id: 'a',
      status: PackStatus.failed,
      manifest: manifestFor('h', files),
      urls: const {'core.pmtiles': '/x'},
      error: const PackError(PackErrorKind.lowStorage, 'Not enough storage', needBytes: 5),
      downloadedAt: t0,
      bytesDone: 42,
    );
    final back = PackRecord.fromJson(r.toJson());
    expect(back.status, PackStatus.failed);
    expect(back.error!.kind, PackErrorKind.lowStorage);
    expect(back.error!.needBytes, 5);
    expect(back.manifest!.files.single.sha256, r.manifest!.files.single.sha256);
    expect(back.bytesDone, 42);
    expect(back.downloadedAt, t0);
  });
}
