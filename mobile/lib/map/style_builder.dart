import 'dart:convert';

/// A tier is one PMTiles file. Its layers only draw inside the zoom range its tiles cover; with several tiers
/// (legacy `mid` z6-10 and `core` z11-14) each hands over to the next at the boundary.
class TierSpec {
  const TierSpec(this.name, this.minZoom, this.maxZoom);
  final String name;
  final int minZoom;
  final int maxZoom;
}

/// The current pack format: one archive covering every zoom the pack has.
const mapTier = TierSpec('map', 6, 14);

/// Legacy two-file packs.
const coreTier = TierSpec('core', 11, 14);
const midTier = TierSpec('mid', 6, 10);

/// Builds a self-contained MapLibre style for offline use: vector sources point at local PMTiles files, and
/// glyphs and sprites point at local files. Nothing in the result needs the network.
class MapStyleBuilder {
  MapStyleBuilder(this.baseLayersJson);

  /// Protomaps basemap layers, generated with `@protomaps/basemaps` for a single source named `protomaps`.
  final String baseLayersJson;

  /// [tileUrls] maps a tier name to a `file://` URL (or `http(s)://` for testing) of that tier's PMTiles file.
  String build({
    required Map<String, String> tileUrls,
    required String glyphsUrl,
    required String spriteUrl,
    List<TierSpec> tiers = const [mapTier],
  }) {
    final base = (jsonDecode(baseLayersJson) as List).cast<Map<String, dynamic>>();
    final sources = <String, dynamic>{};
    final layers = <Map<String, dynamic>>[];

    for (final l in base.where((l) => l['source'] == null)) {
      layers.add(Map<String, dynamic>.from(l));
    }

    for (final tier in tiers) {
      final url = tileUrls[tier.name];
      if (url == null) continue;
      final sourceId = 'pack-${tier.name}';
      sources[sourceId] = {
        'type': 'vector',
        'url': 'pmtiles://$url',
        'minzoom': tier.minZoom,
        'maxzoom': tier.maxZoom,
        'attribution': '© OpenStreetMap contributors, Protomaps',
      };
      final lastTier = tier == tiers.last;
      final firstTier = tier == tiers.first;
      for (final l in base.where((l) => l['source'] != null)) {
        final copy = Map<String, dynamic>.from(l);
        copy['id'] = '${tier.name}:${l['id']}';
        copy['source'] = sourceId;
        final lo = firstTier ? 0 : tier.minZoom;
        final hi = lastTier ? 24 : tiers[tiers.indexOf(tier) + 1].minZoom;
        final ownMin = (l['minzoom'] as num?)?.toDouble() ?? 0;
        final ownMax = (l['maxzoom'] as num?)?.toDouble() ?? 24;
        final min = ownMin > lo ? ownMin : lo.toDouble();
        final max = ownMax < hi ? ownMax : hi.toDouble();
        if (min >= max) continue;
        copy['minzoom'] = min;
        copy['maxzoom'] = max;
        layers.add(copy);
      }
    }

    return jsonEncode({
      'version': 8,
      'glyphs': glyphsUrl,
      'sprite': spriteUrl,
      'sources': sources,
      'layers': layers,
    });
  }
}
