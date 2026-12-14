import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../entitlement/network_info.dart';
import 'downloader.dart';
import 'manifest.dart';
import 'pack_repository.dart';
import 'pack_state.dart';

class ResolvedPack {
  const ResolvedPack(this.manifest, this.urls);
  final PackManifest manifest;
  final Map<String, String> urls;
}

typedef ManifestProvider = Future<ResolvedPack> Function(String id);
typedef FreeSpace = Future<int> Function();

enum CellularReason { smallDownload, riderChoice, standingSetting }

/// Shown to the rider (for example as a snackbar) whenever a download runs over mobile data.
class CellularNotice {
  const CellularNotice(this.id, this.bytes, this.reason);
  final String id;
  final int bytes;
  final CellularReason reason;

  String get message => 'Downloading ${_mb(bytes)} over mobile data.';
}

class _Job {
  _Job(this.id, this.manifest, this.cancel, {required this.allowCellular});
  final String id;
  final PackManifest manifest;
  final CancelToken cancel;
  bool allowCellular;
  bool pausedForWifi = false;
  final Completer<void> done = Completer<void>();
}

String _mb(int bytes) => '${(bytes / 1e6).ceil()} MB';

class PackManager {
  PackManager({
    required this.repo,
    required this.root,
    required this.manifestProvider,
    required this.downloader,
    required this.freeSpace,
    this.baseUrl,
    this.network,
    this.cellularAlways = _never,
    this.cellularAutoBytes = 10 * 1000 * 1000,
    DateTime Function()? now,
    this.storageMargin = 1.1,
  }) : _now = now ?? DateTime.now;

  static Future<bool> _never() async => false;

  final PackRepository repo;
  final Directory root;
  final ManifestProvider manifestProvider;
  final Downloader downloader;
  final FreeSpace freeSpace;
  final Uri? baseUrl;
  final double storageMargin;
  final DateTime Function() _now;

  /// When set, downloads wait for Wi-Fi unless the rider allows mobile data.
  final NetworkInfo? network;

  /// The rider's standing "allow downloads on mobile data" setting.
  final Future<bool> Function() cellularAlways;

  /// Downloads with this many bytes or fewer left run on mobile data without asking; larger ones wait for
  /// Wi-Fi and ask first. The rider is told either way.
  final int cellularAutoBytes;
  StreamSubscription<NetworkKind>? _netSub;

  final _updates = StreamController<PackRecord>.broadcast();
  final _notices = StreamController<CellularNotice>.broadcast();
  final _jobs = <String, _Job>{};

  Stream<PackRecord> get updates => _updates.stream;
  Stream<CellularNotice> get notices => _notices.stream;

  Directory packDir(String id) => Directory(p.join(root.path, id));

  Future<PackRecord> get(String id) async => await repo.get(id) ?? PackRecord(id: id);

  /// Call once at launch: downloads interrupted by an app kill or reboot become PAUSED and can resume.
  Future<void> recover() async {
    for (final r in await repo.all()) {
      if (r.status == PackStatus.queued || r.status == PackStatus.downloading || r.status == PackStatus.verifying) {
        await repo.save(r.transition(PackStatus.paused, error: const PackError(PackErrorKind.network, 'Download interrupted. Tap to resume.')));
      }
    }
  }

  Future<void> _set(PackRecord r, {bool persist = true}) async {
    if (persist) await repo.save(r);
    if (!_updates.isClosed) _updates.add(r);
  }

  /// Starts or resumes a pack. Completed, current packs are returned untouched. On mobile data it waits for
  /// Wi-Fi unless [allowCellular] is true (the rider chose "download now") or the standing setting allows it.
  Future<PackRecord> start(String id, {bool allowCellular = false}) async {
    var r = await get(id);
    if (_jobs.containsKey(id)) return r;
    final eff = r.effectiveStatus(_now());
    if (eff == PackStatus.ready) return r;

    final reuse = (r.status == PackStatus.paused || r.status == PackStatus.queued) && r.manifest != null;
    final resolved = reuse ? ResolvedPack(r.manifest!, r.urls) : await manifestProvider(id);
    if (r.status == PackStatus.ready || r.status == PackStatus.stale || r.status == PackStatus.expired || r.status == PackStatus.paused || r.status == PackStatus.failed || r.status == PackStatus.notDownloaded) {
      r = r.transition(PackStatus.queued, manifest: resolved.manifest, urls: resolved.urls, clearError: true, bytesDone: 0);
    }
    await _set(r);

    final kind = await network?.current();
    final always = await cellularAlways();
    final left = await _bytesStillNeeded(id, resolved.manifest);
    final reason = allowCellular
        ? CellularReason.riderChoice
        : always
            ? CellularReason.standingSetting
            : left <= cellularAutoBytes
                ? CellularReason.smallDownload
                : null;
    if (kind == NetworkKind.none || (kind == NetworkKind.cellular && reason == null)) {
      await _set(r = r.transition(PackStatus.paused, error: _waitingError(kind!, left)));
      return r;
    }
    if (kind == NetworkKind.cellular && !_notices.isClosed) _notices.add(CellularNotice(id, left, reason!));
    final job = _Job(id, resolved.manifest, CancelToken(), allowCellular: reason != null);
    _jobs[id] = job;
    unawaited(_run(id, r, job).whenComplete(() {
      _jobs.remove(id);
      job.done.complete();
    }));
    return r;
  }

  PackError _waitingError(NetworkKind kind, int left) => kind == NetworkKind.none
      ? const PackError(PackErrorKind.network, 'No connection. Download will resume when you are back online.')
      : PackError(PackErrorKind.needsWifi, 'Waiting for Wi-Fi. ${_mb(left)} left to download. Use mobile data instead?', needBytes: left);

  /// Starts listening to connectivity changes: downloads pause when Wi-Fi is lost (unless mobile data is
  /// allowed) and waiting packs resume when Wi-Fi returns.
  void watchNetwork() {
    _netSub ??= network?.changes.listen((k) => unawaited(networkChanged(k)));
  }

  Future<void> networkChanged(NetworkKind kind) async {
    final always = await cellularAlways();
    if (kind == NetworkKind.cellular && !always) {
      for (final job in _jobs.values.toList()) {
        if (job.allowCellular) continue;
        final left = await _bytesStillNeeded(job.id, job.manifest);
        if (left <= cellularAutoBytes) {
          job.allowCellular = true;
          if (!_notices.isClosed) _notices.add(CellularNotice(job.id, left, CellularReason.smallDownload));
        } else {
          job.pausedForWifi = true;
          job.cancel.cancel();
        }
      }
    }
    if (kind == NetworkKind.none) return;
    for (final r in await repo.all()) {
      final waiting = r.status == PackStatus.paused && (r.error?.kind == PackErrorKind.needsWifi || r.error?.kind == PackErrorKind.network);
      if (!waiting || _jobs.containsKey(r.id)) continue;
      final small = (r.error?.needBytes ?? 1 << 60) <= cellularAutoBytes;
      if (kind == NetworkKind.wifi || always || small) await start(r.id);
    }
  }

  /// Completes when the running job for [id] has finished (ready, failed or paused).
  Future<PackRecord> whenIdle(String id) async {
    await _jobs[id]?.done.future;
    return get(id);
  }

  Future<PackRecord> pause(String id) async {
    final job = _jobs[id];
    if (job == null) return get(id);
    job.cancel.cancel();
    await job.done.future;
    return get(id);
  }

  Future<void> delete(String id) async {
    await pause(id);
    final dir = packDir(id);
    if (await dir.exists()) await dir.delete(recursive: true);
    await repo.delete(id);
    await _set(PackRecord(id: id), persist: false);
  }

  Future<int> _bytesStillNeeded(String id, PackManifest m) async {
    var need = 0;
    for (final f in m.files) {
      final dest = File(p.join(packDir(id).path, f.name));
      if (await dest.exists() && await dest.length() == f.bytes) continue;
      final part = File('${dest.path}.part');
      need += f.bytes - (await part.exists() ? await part.length() : 0);
    }
    return need;
  }

  Future<void> _run(String id, PackRecord r, _Job job) async {
    final m = r.manifest!;
    try {
      final need = await _bytesStillNeeded(id, m);
      if (await freeSpace() < need * storageMargin) {
        final needBytes = (need * storageMargin).ceil();
        r = r.transition(PackStatus.failed,
            error: PackError(PackErrorKind.lowStorage, 'Not enough storage. This route needs ${_mb(needBytes)} free. Clear completed packs to make room.', needBytes: needBytes));
        await _set(r);
        return;
      }

      r = r.transition(PackStatus.downloading, clearError: true);
      await _set(r);
      var done = 0;
      final clock = Stopwatch()..start();
      for (final f in m.files) {
        final url = r.urls[f.name];
        if (url == null) throw StateError('No URL for ${f.name}');
        final base = done;
        await downloader.download(
          url: baseUrl?.resolve(url) ?? Uri.parse(url),
          dest: File(p.join(packDir(id).path, f.name)),
          expectedBytes: f.bytes,
          sha256: f.sha256,
          cancel: job.cancel,
          onProgress: (b) {
            if (clock.elapsedMilliseconds < 100 && b < f.bytes) return;
            clock.reset();
            r = r.withBytes(base + b);
            unawaited(_set(r, persist: false));
          },
        );
        done += f.bytes;
        r = r.withBytes(done);
        await _set(r);
      }

      r = r.transition(PackStatus.verifying);
      await _set(r);
      for (final f in m.files) {
        final file = File(p.join(packDir(id).path, f.name));
        if (!await fileMatches(file, f.bytes, f.sha256)) {
          if (await file.exists()) await file.delete();
          r = r.transition(PackStatus.failed, error: PackError(PackErrorKind.checksum, '${f.name} failed verification. Retry to download it again.'));
          await _set(r);
          return;
        }
      }
      if (!m.coverage.complete) {
        r = r.transition(PackStatus.failed,
            error: PackError(PackErrorKind.incompleteCoverage, 'Map covers ${m.coverage.pct.floor()}%. Retry to fetch a complete map.'));
        await _set(r);
        return;
      }
      r = r.transition(PackStatus.ready, downloadedAt: _now(), bytesDone: m.totalBytes, clearError: true);
      await _set(r);
    } on DownloadCancelled {
      final left = job.pausedForWifi ? await _bytesStillNeeded(id, m) : 0;
      await _set(job.pausedForWifi
          ? r.transition(PackStatus.paused, error: _waitingError(NetworkKind.cellular, left))
          : r.transition(PackStatus.paused, clearError: true));
    } on NetworkFailure {
      await _set(r.transition(PackStatus.paused, error: const PackError(PackErrorKind.network, 'Connection lost. Download will resume when you are back online.')));
    } on ChecksumMismatch catch (e) {
      await _set(r.transition(PackStatus.failed, error: PackError(PackErrorKind.checksum, '${e.file} failed verification. Retry to download it again.')));
    } catch (e) {
      await _set(r.transition(PackStatus.failed, error: PackError(PackErrorKind.unknown, 'Download failed: $e')));
    }
  }

  Future<void> dispose() async {
    await _netSub?.cancel();
    await _notices.close();
    for (final j in _jobs.values) {
      j.cancel.cancel();
    }
    await Future.wait(_jobs.values.map((j) => j.done.future));
    await _updates.close();
  }
}
