import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offlane/map/map_assets.dart';
import 'package:offlane/map/style_builder.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final layersJson = File('assets/map/layers-light.json').readAsStringSync();
  final builder = MapStyleBuilder(layersJson);
  Map<String, dynamic> build({Map<String, String>? urls, List<TierSpec> tiers = const [midTier, coreTier]}) => jsonDecode(builder.build(
        tiers: tiers,
        tileUrls: urls ?? {'core': 'file:///data/pack/core.pmtiles', 'mid': 'file:///data/pack/mid.pmtiles'},
        glyphsUrl: 'file:///data/map/glyphs/{fontstack}/{range}.pbf',
        spriteUrl: 'file:///data/map/sprites/light',
      )) as Map<String, dynamic>;

  group('MapStyleBuilder', () {
    test('points both vector sources at local PMTiles files', () {
      final s = build();
      final src = s['sources'] as Map<String, dynamic>;
      expect(src['pack-core']['url'], 'pmtiles://file:///data/pack/core.pmtiles');
      expect(src['pack-mid']['url'], 'pmtiles://file:///data/pack/mid.pmtiles');
      expect(src['pack-core']['minzoom'], 11);
      expect(src['pack-mid']['maxzoom'], 10);
    });

    test('the current single-archive pack draws every layer across its whole zoom range', () {
      final s = build(urls: {'map': 'file:///data/pack/map.pmtiles'}, tiers: const [mapTier]);
      final src = s['sources'] as Map<String, dynamic>;
      expect(src.keys, ['pack-map']);
      expect(src['pack-map']['url'], 'pmtiles://file:///data/pack/map.pmtiles');
      expect(src['pack-map']['minzoom'], 6);
      expect(src['pack-map']['maxzoom'], 14);
      final layers = (s['layers'] as List).cast<Map<String, dynamic>>().where((l) => l['source'] == 'pack-map');
      expect(layers, isNotEmpty);
      expect(layers.any((l) => (l['maxzoom'] as num) < 24), isTrue, reason: 'layers with their own limits keep them');
      expect(layers.where((l) => !l.containsKey('maxzoom') || (l['maxzoom'] as num) == 24), isNotEmpty);
    });

    test('the style contains no network URLs at all', () {
      expect(jsonEncode(build()), isNot(contains('http')));
    });

    test('mid layers stop where core begins, so the two never draw together', () {
      final layers = (build()['layers'] as List).cast<Map<String, dynamic>>();
      final mid = layers.where((l) => l['source'] == 'pack-mid');
      final core = layers.where((l) => l['source'] == 'pack-core');
      expect(mid, isNotEmpty);
      expect(core, isNotEmpty);
      expect(mid.every((l) => (l['maxzoom'] as num) <= 11), isTrue);
      expect(core.every((l) => (l['minzoom'] as num) >= 11), isTrue);
    });

    test('layer ids are unique and every layer references an existing source', () {
      final s = build();
      final layers = (s['layers'] as List).cast<Map<String, dynamic>>();
      expect({for (final l in layers) l['id']}.length, layers.length);
      for (final l in layers.where((l) => l['source'] != null)) {
        expect((s['sources'] as Map).containsKey(l['source']), isTrue, reason: l['id'] as String);
      }
    });

    test('keeps the background layer and the glyph and sprite locations', () {
      final s = build();
      expect((s['layers'] as List).first['type'], 'background');
      expect(s['glyphs'], contains('{fontstack}'));
      expect(s['sprite'], endsWith('sprites/light'));
    });

    test('a pack with only one tier produces only that tier', () {
      final s = build(urls: {'core': 'file:///c.pmtiles'});
      expect((s['sources'] as Map).keys, ['pack-core']);
      final layers = (s['layers'] as List).cast<Map<String, dynamic>>();
      expect(layers.any((l) => l['source'] == 'pack-mid'), isFalse);
    });

    test('a layer that has its own zoom limits keeps the stricter one', () {
      final base = jsonEncode([
        {'id': 'bg', 'type': 'background'},
        {'id': 'x', 'type': 'fill', 'source': 'protomaps', 'source-layer': 'earth', 'minzoom': 13},
      ]);
      final s = jsonDecode(MapStyleBuilder(base).build(tileUrls: {'core': 'a', 'mid': 'b'}, tiers: const [midTier, coreTier], glyphsUrl: 'g', spriteUrl: 's')) as Map<String, dynamic>;
      final layers = (s['layers'] as List).cast<Map<String, dynamic>>();
      expect(layers.where((l) => l['id'] == 'mid:x'), isEmpty);
      expect(layers.singleWhere((l) => l['id'] == 'core:x')['minzoom'], 13);
    });
  });

  group('MapAssets', () {
    late Directory dir;
    setUp(() async => dir = await Directory.systemTemp.createTemp('mapassets'));
    tearDown(() => dir.delete(recursive: true));

    test('copies glyphs and sprites to disk, where the native engines can read them', () async {
      final assets = MapAssets(dir);
      await assets.install();
      for (final f in ['glyphs/Noto Sans Regular/0-255.pbf', 'glyphs/Noto Sans Medium/0-255.pbf', 'glyphs/Noto Sans Italic/0-255.pbf', 'sprites/light.json', 'sprites/light.png', 'sprites/light@2x.png']) {
        expect(File(p.join(dir.path, f)).existsSync(), isTrue, reason: f);
      }
      expect(assets.glyphsUrl, startsWith('file:///'));
      expect(assets.glyphsUrl, endsWith('/{fontstack}/{range}.pbf'));
      expect(assets.spriteUrl, endsWith('/sprites/light'));
    });

    test('is skipped on later launches when the version has not changed', () async {
      final assets = MapAssets(dir);
      await assets.install();
      final f = File(p.join(dir.path, 'sprites', 'light.json'));
      await f.writeAsString('changed');
      await assets.install();
      expect(await f.readAsString(), 'changed');
      await assets.install(version: '2');
      expect(await f.readAsString(), isNot('changed'));
    });

    test('the bundled layers asset loads', () async {
      expect(jsonDecode(await MapAssets(dir).loadLayersJson()), isA<List>());
    });
  });
}
