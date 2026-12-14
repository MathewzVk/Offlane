import 'package:flutter/material.dart';

import '../app/app_controller.dart';
import '../app/trip.dart';
import '../packs/pack_state.dart';
import 'pal.dart';
import 'prepare_screen.dart';
import 'ready_screen.dart';
import 'storage_screen.dart';
import 'unlock_screen.dart';
import 'widgets.dart';

class PlanScreen extends StatefulWidget {
  const PlanScreen({super.key, required this.app, required this.trip});

  final AppController app;
  final Trip trip;

  @override
  State<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends State<PlanScreen> {
  Future<TripPlan>? _plan;
  late Trip _trip = widget.trip;

  @override
  void initState() {
    super.initState();
    _plan = _load();
  }

  /// Finds the road route first, then plans on it, so sizes and areas match what will really be downloaded.
  Future<TripPlan> _load() async {
    final t = await widget.app.withRoad(widget.trip);
    if (mounted) {
      setState(() {
        _trip = t;
      });
    }
    return widget.app.plan(t);
  }

  Future<void> _getReady(TripPlan? plan) async {
    var p = plan;
    if (p != null && p.needsUnlock.isNotEmpty) {
      final unlocked = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => UnlockScreen(app: widget.app, regions: p!.needsUnlock)));
      if (unlocked != true || !mounted) return;
      setState(() {
      _plan = widget.app.plan(widget.trip);
    });
      p = await _plan;
    }
    if (!mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => PrepareScreen(app: widget.app, trip: _trip)));
  }

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    final trip = _trip;
    return ListenableBuilder(
      listenable: widget.app,
      builder: (context, _) {
        final record = widget.app.recordFor(trip.packId);
        final ready = record.isOfflineReady(DateTime.now());
        return Scaffold(
          appBar: AppBar(
            backgroundColor: p.bg,
            elevation: 0,
            title: Text('Ridgeline', style: TextStyle(color: p.acc, fontWeight: FontWeight.w800)),
            actions: [IconButton(icon: const Icon(Icons.storage_outlined), tooltip: 'Storage', onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => StorageScreen(app: widget.app))))],
          ),
          body: SafeArea(
            child: FutureBuilder<TripPlan>(
              future: _plan,
              builder: (context, snap) {
                final plan = snap.data;
                return ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 20), children: [
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(color: p.surf, borderRadius: BorderRadius.circular(28), border: Border.all(color: p.line)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(trip.name, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                      Text(trip.subtitle, style: TextStyle(color: p.mut, fontSize: 12)),
                      const SizedBox(height: 14),
                      Row(children: [
                        Expanded(child: StatBox(trip.distanceKm.toStringAsFixed(0), 'km')),
                        const SizedBox(width: 8),
                        if (trip.durationMin != null) ...[
                          Expanded(child: StatBox('${trip.durationMin! ~/ 60}:${(trip.durationMin! % 60).toString().padLeft(2, '0')}', 'ride time')),
                          const SizedBox(width: 8),
                        ],
                        Expanded(child: StatBox(plan == null ? '...' : mb(plan.estimateBytes), 'download')),
                      ]),
                      const SizedBox(height: 12),
                      if (trip.approximate && snap.connectionState == ConnectionState.done) const Banner2('Roads are not available right now, so this route is a rough straight line. Connect once to get the road route.'),
                      if (snap.hasError && !ready) Banner2('Planning needs a connection. Connect once to prepare this route.'),
                      if (plan != null)
                        for (final c in plan.crossings)
                          Banner2(
                            c.owned ? '${c.name}: unlocked (${c.approxKm.toStringAsFixed(0)} km)' : 'Crosses into ${c.name} (${c.approxKm.toStringAsFixed(0)} km). Offline navigation needs unlock.',
                            kind: c.owned ? TagKind.accent : TagKind.warn,
                            onTap: c.owned ? null : () => _getReady(plan),
                          ),
                      if (record.status == PackStatus.stale) const Banner2('This pack is over 30 days old. Refresh it on Wi-Fi for the latest roads.'),
                      if (record.effectiveStatus(DateTime.now()) == PackStatus.expired) const Banner2('This pack has expired. Download it again before your ride.'),
                      const SizedBox(height: 4),
                      if (ready) ...[
                        const Wrap(spacing: 6, children: [Tag('Offline ready', kind: TagKind.accent)]),
                        const SizedBox(height: 10),
                        BigButton('Start ride', onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ReadyScreen(app: widget.app, trip: trip)))),
                      ] else ...[
                        if (record.status == PackStatus.paused || record.status == PackStatus.downloading || record.status == PackStatus.queued)
                          Tag('${(record.progress * 100).round()}% downloaded', kind: TagKind.accent),
                        const SizedBox(height: 10),
                        BigButton(
                          record.status == PackStatus.paused || record.status == PackStatus.downloading ? 'See download' : 'Get route ready',
                          onPressed: snap.connectionState == ConnectionState.waiting ? null : () => _getReady(plan),
                        ),
                      ],
                    ]),
                  ),
                ]);
              },
            ),
          ),
        );
      },
    );
  }
}
