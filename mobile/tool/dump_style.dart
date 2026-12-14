import 'dart:io';

import 'package:offlane/map/style_builder.dart';

/// Writes the offline style the app would build, with URLs pointing at [base] so a browser can load it.
/// Usage: `dart run tool/dump_style.dart BASE_URL PACK_PATH OUT_FILE`
void main(List<String> args) {
  final base = args[0];
  final pack = args[1];
  final builder = MapStyleBuilder(File('assets/map/layers-light.json').readAsStringSync());
  File(args[2]).writeAsStringSync(builder.build(
    tileUrls: {'map': '$base/$pack/map.pmtiles'},
    glyphsUrl: '$base/assets/glyphs/{fontstack}/{range}.pbf',
    spriteUrl: '$base/assets/sprites/light',
  ));
}
