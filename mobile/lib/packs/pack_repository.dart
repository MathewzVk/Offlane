import 'dart:convert';
import 'dart:io';

import 'pack_state.dart';

abstract class PackRepository {
  Future<PackRecord?> get(String id);
  Future<List<PackRecord>> all();
  Future<void> save(PackRecord record);
  Future<void> delete(String id);
}

/// Persists records as one JSON file, written atomically so a crash or reboot never leaves it half-written.
class FilePackRepository implements PackRepository {
  FilePackRepository(this._file);

  final File _file;
  Future<void> _queue = Future.value();

  Future<Map<String, PackRecord>> _read() async {
    if (!await _file.exists()) return {};
    final text = await _file.readAsString();
    if (text.trim().isEmpty) return {};
    final raw = jsonDecode(text) as Map<String, dynamic>;
    return {for (final e in raw.entries) e.key: PackRecord.fromJson(e.value as Map<String, dynamic>)};
  }

  Future<T> _serial<T>(Future<T> Function() op) {
    final next = _queue.then((_) => op());
    _queue = next.then((_) {}, onError: (_) {});
    return next;
  }

  Future<void> _write(Map<String, PackRecord> records) async {
    await _file.parent.create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(jsonEncode({for (final e in records.entries) e.key: e.value.toJson()}), flush: true);
    await tmp.rename(_file.path);
  }

  @override
  Future<PackRecord?> get(String id) => _serial(() async => (await _read())[id]);

  @override
  Future<List<PackRecord>> all() => _serial(() async => (await _read()).values.toList());

  @override
  Future<void> save(PackRecord record) => _serial(() async {
        final all = await _read();
        all[record.id] = record;
        await _write(all);
      });

  @override
  Future<void> delete(String id) => _serial(() async {
        final all = await _read();
        if (all.remove(id) != null) await _write(all);
      });
}
