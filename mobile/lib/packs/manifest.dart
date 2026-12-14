class ManifestFile {
  const ManifestFile({required this.name, required this.kind, required this.bytes, required this.sha256});

  final String name;
  final String kind;
  final int bytes;
  final String sha256;

  factory ManifestFile.fromJson(Map<String, dynamic> j) => ManifestFile(
        name: j['name'] as String,
        kind: j['kind'] as String,
        bytes: (j['bytes'] as num).toInt(),
        sha256: j['sha256'] as String,
      );

  Map<String, dynamic> toJson() => {'name': name, 'kind': kind, 'bytes': bytes, 'sha256': sha256};
}

class Coverage {
  const Coverage({required this.total, required this.present, required this.pct});

  final int total;
  final int present;
  final double pct;

  bool get complete => total > 0 && present == total && pct >= 100;

  factory Coverage.fromJson(Map<String, dynamic> j) => Coverage(
        total: (j['total'] as num).toInt(),
        present: (j['present'] as num).toInt(),
        pct: (j['pct'] as num).toDouble(),
      );

  Map<String, dynamic> toJson() => {'total': total, 'present': present, 'pct': pct};
}

class PackManifest {
  const PackManifest({
    required this.version,
    required this.routeHash,
    required this.createdAt,
    required this.expiresAt,
    required this.totalBytes,
    required this.files,
    required this.coverage,
    this.bounds,
  });

  final int version;
  final String routeHash;
  final DateTime createdAt;
  final DateTime expiresAt;
  final int totalBytes;
  final List<ManifestFile> files;
  final Coverage coverage;

  /// West, south, east, north of the area the map covers.
  final List<double>? bounds;

  factory PackManifest.fromJson(Map<String, dynamic> j) => PackManifest(
        version: (j['version'] as num).toInt(),
        routeHash: j['routeHash'] as String,
        createdAt: DateTime.parse(j['createdAt'] as String),
        expiresAt: DateTime.parse(j['expiresAt'] as String),
        totalBytes: (j['totalBytes'] as num).toInt(),
        files: [for (final f in j['files'] as List) ManifestFile.fromJson(f as Map<String, dynamic>)],
        coverage: Coverage.fromJson(j['coverage'] as Map<String, dynamic>),
        bounds: j['bounds'] == null ? null : [for (final n in j['bounds'] as List) (n as num).toDouble()],
      );

  Map<String, dynamic> toJson() => {
        'version': version,
        'routeHash': routeHash,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'expiresAt': expiresAt.toUtc().toIso8601String(),
        'totalBytes': totalBytes,
        'files': [for (final f in files) f.toJson()],
        'coverage': coverage.toJson(),
        if (bounds != null) 'bounds': bounds,
      };
}
