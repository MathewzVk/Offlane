import 'dart:io';

import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'map/offline_map.dart';

void main() => runApp(const SpikeApp());

class SpikeApp extends StatelessWidget {
  const SpikeApp({super.key});

  @override
  Widget build(BuildContext context) => const MaterialApp(debugShowCheckedModeBanner: false, home: SpikeScreen());
}

class SpikeScreen extends StatefulWidget {
  const SpikeScreen({super.key});

  @override
  State<SpikeScreen> createState() => _SpikeScreenState();
}

class _SpikeScreenState extends State<SpikeScreen> {
  OfflineMapStyle? _style;
  String _status = 'preparing';
  MapLibreMapController? _controller;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  Future<void> _prepare() async {
    try {
      final support = await getApplicationSupportDirectory();
      final style = await OfflineMapStyle.forPack(
        packDir: Directory(p.join(support.path, 'pack')),
        assetsDir: Directory(p.join(support.path, 'map')),
      );
      setState(() {
        _style = style;
        _status = 'style ready';
      });
    } on Object catch (e) {
      setState(() => _status = 'error: $e');
    }
  }

  void _go(double zoom) => _controller?.moveCamera(CameraUpdate.newLatLngZoom(const LatLng(11.2745, 76.2262), zoom));

  @override
  Widget build(BuildContext context) {
    final style = _style;
    return Scaffold(
      body: Stack(children: [
        if (style != null)
          OfflineMapView(
            style: style,
            center: const LatLng(11.2745, 76.2262),
            onMapCreated: (c) => _controller = c,
            onStyleLoaded: () => setState(() => _status = 'style loaded'),
          ),
        Positioned(
          top: 40,
          left: 12,
          child: Container(color: Colors.black87, padding: const EdgeInsets.all(6), child: Text(_status, style: const TextStyle(color: Colors.white, fontSize: 12))),
        ),
        Positioned(
          bottom: 24,
          left: 12,
          child: Row(children: [
            for (final z in [8.0, 12.0, 16.0]) Padding(padding: const EdgeInsets.only(right: 8), child: ElevatedButton(onPressed: () => _go(z), child: Text('z${z.toInt()}'))),
          ]),
        ),
      ]),
    );
  }
}
