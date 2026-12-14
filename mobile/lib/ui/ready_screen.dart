import 'package:flutter/material.dart';

import '../app/app_controller.dart';
import '../app/backend_api.dart';
import '../app/trip.dart';
import '../entitlement/ride_controller.dart';
import '../entitlement/token.dart';
import 'pal.dart';
import 'ride_screen.dart';
import 'unlock_screen.dart';
import 'widgets.dart';

class ReadyScreen extends StatefulWidget {
  const ReadyScreen({super.key, required this.app, required this.trip});

  final AppController app;
  final Trip trip;

  @override
  State<ReadyScreen> createState() => _ReadyScreenState();
}

class _ReadyScreenState extends State<ReadyScreen> {
  bool _busy = false;

  Future<void> _startRide() async {
    setState(() => _busy = true);
    try {
      final start = await widget.app.startRide(widget.trip);
      if (!mounted) return;
      switch (start.decision) {
        case StartDecision.allowed:
          await Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => RideScreen(app: widget.app, trip: widget.trip)));
        case StartDecision.needsUnlock:
          final id = start.regionId!;
          final unlocked = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => UnlockScreen(app: widget.app, regions: [Crossing(id: id, name: widget.app.areaName(id), approxKm: 0, owned: false)])));
          if (unlocked == true && mounted) await _startRide();
        case StartDecision.needsOnline:
          await showDialog<void>(
            context: context,
            builder: (_) => AlertDialog(
              title: const Text('Connect once to start'),
              content: const Text('Your ride license needs a quick refresh. Connect to the internet, then start the ride. After that you can go fully offline.'),
              actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('OK'))],
            ),
          );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    final m = widget.app.recordFor(widget.trip.packId).manifest;
    return Scaffold(
      appBar: AppBar(backgroundColor: p.bg, elevation: 0),
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
          Center(
            child: Container(
              width: 120,
              height: 120,
              margin: const EdgeInsets.only(top: 12, bottom: 8),
              decoration: BoxDecoration(shape: BoxShape.circle, color: p.tint(p.acc), border: Border.all(color: p.acc, width: 3)),
              child: Icon(Icons.check_rounded, size: 64, color: p.acc),
            ),
          ),
          Text('Offline ready', textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: p.acc)),
          Text(
            m == null ? '' : '${m.coverage.pct.toStringAsFixed(0)}% of route tiles verified. Downloaded today.',
            textAlign: TextAlign.center,
            style: TextStyle(color: p.mut, fontSize: 12),
          ),
          const SizedBox(height: 16),
          for (final f in m?.files ?? const []) StepRow(f.kind == 'map' ? 'Map corridor' : f.kind == 'poi' ? 'Fuel, food and medical stops' : f.kind == 'routing' ? 'Routing and rejoin slice' : f.name, mb(f.bytes), state: RowState.done),
          FutureBuilder<TokenClaims?>(
            future: widget.app.license(),
            builder: (_, snap) {
              final c = snap.data;
              final days = c?.expiresAt.difference(DateTime.now()).inDays;
              return StepRow('Ride license', days == null ? 'none' : '$days days', state: c == null ? RowState.todo : RowState.done);
            },
          ),
          const SizedBox(height: 16),
          BigButton(_busy ? 'Checking...' : 'Start ride', onPressed: _busy ? null : _startRide),
        ]),
      ),
    );
  }
}
