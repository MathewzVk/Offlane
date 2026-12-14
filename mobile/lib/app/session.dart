import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Who this install is. The user id is a random placeholder until real sign-in exists; the backend trusts it
/// through the `x-user-id` header.
class Session {
  Session._(this._file, this.userId, this.homeRegionId, {this.homeName, this.homeLng, this.homeLat});

  final File _file;
  final String userId;
  String? homeRegionId;
  String? homeName;
  double? homeLng;
  double? homeLat;

  bool get signedUp => homeRegionId != null;

  static Future<Session> load(File file) async {
    if (await file.exists()) {
      try {
        final j = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        return Session._(file, j['userId'] as String, j['homeRegionId'] as String?,
            homeName: j['homeName'] as String?, homeLng: (j['homeLng'] as num?)?.toDouble(), homeLat: (j['homeLat'] as num?)?.toDouble());
      } on Object {
        // fall through and create a fresh session
      }
    }
    final rnd = Random.secure();
    final id = List.generate(16, (_) => rnd.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    final s = Session._(file, id, null);
    await s.save();
    return s;
  }

  Future<void> save() async {
    await _file.parent.create(recursive: true);
    final tmp = File('${_file.path}.tmp');
    await tmp.writeAsString(jsonEncode({'userId': userId, 'homeRegionId': homeRegionId, 'homeName': homeName, 'homeLng': homeLng, 'homeLat': homeLat}), flush: true);
    await tmp.rename(_file.path);
  }

  Future<void> setHome({required String id, String? name, double? lng, double? lat}) async {
    homeRegionId = id;
    homeName = name;
    homeLng = lng;
    homeLat = lat;
    await save();
  }
}
