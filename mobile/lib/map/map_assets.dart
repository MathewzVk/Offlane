import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// The native map engines cannot read Flutter assets for glyphs and sprites, so they are copied to disk once
/// and the style points at `file://` URLs.
class MapAssets {
  MapAssets(this.dir);

  final Directory dir;

  String get glyphsUrl => '${Uri.directory(p.join(dir.path, 'glyphs')).toString()}{fontstack}/{range}.pbf';
  String get spriteUrl => Uri.file(p.join(dir.path, 'sprites', 'light')).toString();

  Future<String> loadLayersJson({AssetBundle? bundle}) => (bundle ?? rootBundle).loadString('assets/map/layers-light.json');

  /// Copies glyphs and sprites out of the app bundle. Safe to call on every launch: it skips when [version] matches.
  Future<void> install({AssetBundle? bundle, String version = '1'}) async {
    final b = bundle ?? rootBundle;
    final marker = File(p.join(dir.path, '.installed'));
    if (await marker.exists() && await marker.readAsString() == version) return;
    final manifest = await AssetManifest.loadFromAssetBundle(b);
    for (final key in manifest.listAssets().where((k) => k.startsWith('assets/map/glyphs/') || k.startsWith('assets/map/sprites/'))) {
      final target = File(p.join(dir.path, key.substring('assets/map/'.length)));
      await target.parent.create(recursive: true);
      final data = await b.load(key);
      await target.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes), flush: true);
    }
    await marker.writeAsString(version);
  }
}
