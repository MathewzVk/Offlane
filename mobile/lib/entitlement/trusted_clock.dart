import 'dart:convert';
import 'dart:io';

/// A clock that never goes backwards. Wall time is persisted as a high-water mark, and signed timestamps
/// (token `iat`) can advance it too, so winding the phone clock back cannot extend an expired entitlement.
class TrustedClock {
  TrustedClock(this._file, {DateTime Function()? deviceNow, this.tolerance = const Duration(minutes: 5), this.writeEvery = const Duration(minutes: 1)})
      : _device = deviceNow ?? DateTime.now;

  final File _file;
  final DateTime Function() _device;
  final Duration tolerance;
  final Duration writeEvery;

  Future<DateTime?> _load() async {
    if (!await _file.exists()) return null;
    try {
      final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      return DateTime.fromMillisecondsSinceEpoch((j['highWater'] as num).toInt(), isUtc: true);
    } on Object {
      return null;
    }
  }

  Future<void> _save(DateTime t) async {
    await _file.parent.create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(jsonEncode({'highWater': t.millisecondsSinceEpoch}), flush: true);
    await tmp.rename(_file.path);
  }

  Future<DateTime> now() async {
    final dev = _device().toUtc();
    final hw = await _load();
    if (hw == null || dev.isAfter(hw)) {
      if (hw == null || dev.difference(hw) >= writeEvery) await _save(dev);
      return dev;
    }
    return hw;
  }

  /// True when the device clock is meaningfully behind the latest time we have seen.
  Future<bool> get rolledBack async {
    final hw = await _load();
    return hw != null && _device().toUtc().isBefore(hw.subtract(tolerance));
  }

  /// Advance the high-water mark from a trusted source such as a verified token's issue time.
  Future<void> observe(DateTime t) async {
    final hw = await _load();
    if (hw == null || t.toUtc().isAfter(hw)) await _save(t.toUtc());
  }
}
