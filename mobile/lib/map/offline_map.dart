import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:path/path.dart' as p;

import 'map_assets.dart';
import 'style_builder.dart';

/// Builds the offline style for a downloaded pack directory: `map.pmtiles` from the pack (or the legacy
/// `core.pmtiles` + `mid.pmtiles`), glyphs and sprites from the copy of the app assets on disk.
/// The result needs no network at all.
class OfflineMapStyle {
  OfflineMapStyle._(this.json);

  final String json;

  static Future<OfflineMapStyle> forPack({required Directory packDir, required Directory assetsDir, AssetBundle? bundle}) async {
    final assets = MapAssets(assetsDir);
    await assets.install(bundle: bundle);
    String urlOf(String tier) => Uri.file(p.join(packDir.path, '$tier.pmtiles')).toString();
    bool has(String tier) => File(p.join(packDir.path, '$tier.pmtiles')).existsSync();
    final legacy = !has('map') && has('core');
    final tiers = legacy ? const [midTier, coreTier] : const [mapTier];
    final urls = <String, String>{for (final t in tiers) if (has(t.name)) t.name: urlOf(t.name)};
    if (urls.isEmpty) throw StateError('No PMTiles files in ${packDir.path}');
    final style = MapStyleBuilder(await assets.loadLayersJson(bundle: bundle)).build(
      tileUrls: urls,
      tiers: tiers,
      glyphsUrl: assets.glyphsUrl,
      spriteUrl: assets.spriteUrl,
    );
    return OfflineMapStyle._(style);
  }
}

class OfflineMapView extends StatelessWidget {
  const OfflineMapView({super.key, required this.style, required this.center, this.zoom = 12, this.bounds, this.onMapCreated, this.onStyleLoaded});

  final OfflineMapStyle style;
  final LatLng center;
  final double zoom;

  /// Keeps the camera inside the downloaded area, where tiles exist.
  final LatLngBounds? bounds;
  final void Function(MapLibreMapController controller)? onMapCreated;
  final VoidCallback? onStyleLoaded;

  @override
  Widget build(BuildContext context) => MapLibreMap(
        styleString: style.json,
        initialCameraPosition: CameraPosition(target: center, zoom: zoom),
        minMaxZoomPreference: const MinMaxZoomPreference(6, 20),
        cameraTargetBounds: bounds == null ? CameraTargetBounds.unbounded : CameraTargetBounds(bounds),
        onMapCreated: onMapCreated,
        onStyleLoadedCallback: onStyleLoaded,
      );
}
