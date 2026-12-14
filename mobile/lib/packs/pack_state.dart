import 'manifest.dart';

enum PackStatus { notDownloaded, queued, downloading, verifying, ready, paused, failed, stale, expired }

enum PackErrorKind { network, needsWifi, checksum, lowStorage, incompleteCoverage, unknown }

class PackError {
  const PackError(this.kind, this.message, {this.needBytes});

  final PackErrorKind kind;
  final String message;
  final int? needBytes;

  factory PackError.fromJson(Map<String, dynamic> j) => PackError(
        PackErrorKind.values.byName(j['kind'] as String),
        j['message'] as String,
        needBytes: (j['needBytes'] as num?)?.toInt(),
      );

  Map<String, dynamic> toJson() => {'kind': kind.name, 'message': message, 'needBytes': needBytes};
}

const Map<PackStatus, Set<PackStatus>> _allowed = {
  PackStatus.notDownloaded: {PackStatus.queued},
  PackStatus.queued: {PackStatus.downloading, PackStatus.paused, PackStatus.failed},
  PackStatus.downloading: {PackStatus.verifying, PackStatus.paused, PackStatus.failed},
  PackStatus.verifying: {PackStatus.ready, PackStatus.paused, PackStatus.failed, PackStatus.downloading},
  PackStatus.ready: {PackStatus.stale, PackStatus.expired, PackStatus.queued},
  PackStatus.paused: {PackStatus.queued, PackStatus.downloading, PackStatus.failed},
  PackStatus.failed: {PackStatus.queued},
  PackStatus.stale: {PackStatus.queued, PackStatus.expired},
  PackStatus.expired: {PackStatus.queued},
};

const Duration staleAfter = Duration(days: 30);

class PackRecord {
  const PackRecord({
    required this.id,
    this.status = PackStatus.notDownloaded,
    this.manifest,
    this.urls = const {},
    this.error,
    this.downloadedAt,
    this.bytesDone = 0,
  });

  final String id;
  final PackStatus status;
  final PackManifest? manifest;
  final Map<String, String> urls;
  final PackError? error;
  final DateTime? downloadedAt;
  final int bytesDone;

  double get progress {
    final total = manifest?.totalBytes ?? 0;
    return total == 0 ? 0 : (bytesDone / total).clamp(0, 1).toDouble();
  }

  /// The status the UI should show: a READY pack past its expiry or 30 days old is EXPIRED or STALE.
  PackStatus effectiveStatus(DateTime now) {
    if (status != PackStatus.ready && status != PackStatus.stale) return status;
    final m = manifest;
    if (m != null && !now.isBefore(m.expiresAt)) return PackStatus.expired;
    final d = downloadedAt;
    if (d != null && now.difference(d) > staleAfter) return PackStatus.stale;
    return status;
  }

  bool isOfflineReady(DateTime now) => effectiveStatus(now) == PackStatus.ready || effectiveStatus(now) == PackStatus.stale;

  PackRecord transition(
    PackStatus to, {
    PackManifest? manifest,
    Map<String, String>? urls,
    PackError? error,
    bool clearError = false,
    DateTime? downloadedAt,
    int? bytesDone,
  }) {
    if (to != status && !(_allowed[status]?.contains(to) ?? false)) {
      throw StateError('Invalid pack transition ${status.name} -> ${to.name}');
    }
    return PackRecord(
      id: id,
      status: to,
      manifest: manifest ?? this.manifest,
      urls: urls ?? this.urls,
      error: clearError ? null : (error ?? this.error),
      downloadedAt: downloadedAt ?? this.downloadedAt,
      bytesDone: bytesDone ?? this.bytesDone,
    );
  }

  PackRecord withBytes(int bytes) =>
      PackRecord(id: id, status: status, manifest: manifest, urls: urls, error: error, downloadedAt: downloadedAt, bytesDone: bytes);

  factory PackRecord.fromJson(Map<String, dynamic> j) => PackRecord(
        id: j['id'] as String,
        status: PackStatus.values.byName(j['status'] as String),
        manifest: j['manifest'] == null ? null : PackManifest.fromJson(j['manifest'] as Map<String, dynamic>),
        urls: Map<String, String>.from(j['urls'] as Map),
        error: j['error'] == null ? null : PackError.fromJson(j['error'] as Map<String, dynamic>),
        downloadedAt: j['downloadedAt'] == null ? null : DateTime.parse(j['downloadedAt'] as String),
        bytesDone: (j['bytesDone'] as num).toInt(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'status': status.name,
        'manifest': manifest?.toJson(),
        'urls': urls,
        'error': error?.toJson(),
        'downloadedAt': downloadedAt?.toUtc().toIso8601String(),
        'bytesDone': bytesDone,
      };
}
