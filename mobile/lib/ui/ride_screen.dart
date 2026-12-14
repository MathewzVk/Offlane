import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../app/app_controller.dart';
import '../app/trip.dart';
import '../entitlement/network_info.dart';
import '../map/offline_map.dart';
import 'pal.dart';
import 'widgets.dart';

/// Guidance screen. While it is open the navigation guard blocks every entitlement network call.
class RideScreen extends StatefulWidget {
  const RideScreen({super.key, required this.app, required this.trip});

  final AppController app;
  final Trip trip;

  @override
  State<RideScreen> createState() => _RideScreenState();
}

class _RideScreenState extends State<RideScreen> {
  late final Future<OfflineMapStyle> _style = widget.app.mapStyleFor(widget.trip.packId);
  MapLibreMapController? _map;

  LatLngBounds? _bounds() {
    final b = widget.app.boundsFor(widget.trip.packId);
    return b == null ? null : LatLngBounds(southwest: LatLng(b[1], b[0]), northeast: LatLng(b[3], b[2]));
  }

  Future<void> _drawRoute() async {
    final c = _map;
    if (c == null) return;
    final p = Pal.of(context);
    await c.addLine(LineOptions(
      geometry: [for (final co in widget.trip.coordinates) LatLng(co[1], co[0])],
      lineColor: '#${p.acc2.toARGB32().toRadixString(16).substring(2)}',
      lineWidth: 5,
      lineOpacity: .95,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    final trip = widget.trip;
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) widget.app.endRide();
      },
      child: Scaffold(
        body: Stack(children: [
          FutureBuilder<OfflineMapStyle>(
            future: _style,
            builder: (context, snap) {
              if (snap.hasError) return Center(child: Padding(padding: const EdgeInsets.all(24), child: Banner2('The offline map could not be opened: ${snap.error}')));
              if (!snap.hasData) return const Center(child: CircularProgressIndicator());
              return OfflineMapView(
                style: snap.data!,
                center: LatLng(trip.centerLat, trip.centerLng),
                zoom: 10.5,
                bounds: _bounds(),
                onMapCreated: (c) => _map = c,
                onStyleLoaded: _drawRoute,
              );
            },
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(color: p.surf, borderRadius: BorderRadius.circular(99), boxShadow: const [BoxShadow(blurRadius: 10, color: Colors.black26)]),
                  child: StreamBuilder<NetworkKind>(
                    stream: widget.app.network.changes,
                    builder: (context, snap) => FutureBuilder<NetworkKind>(
                      future: widget.app.network.current(),
                      builder: (context, cur) {
                        final kind = snap.data ?? cur.data ?? NetworkKind.none;
                        return Text(kind == NetworkKind.none ? 'Offline. All good.' : 'Offline map ready', style: TextStyle(color: p.acc, fontSize: 12, fontWeight: FontWeight.w800));
                      },
                    ),
                  ),
                ),
              ]),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
              decoration: BoxDecoration(color: p.surf, borderRadius: const BorderRadius.vertical(top: Radius.circular(28)), boxShadow: const [BoxShadow(blurRadius: 24, color: Colors.black26)]),
              child: SafeArea(
                top: false,
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(trip.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  Text('${trip.distanceKm.toStringAsFixed(0)} km route. Location and turn-by-turn guidance are not built yet.', style: TextStyle(color: p.mut, fontSize: 12)),
                  const SizedBox(height: 12),
                  BigButton('End ride', kind: ButtonKind.ghost, onPressed: () => Navigator.pop(context)),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
