import 'dart:async';

import 'package:flutter/material.dart';

import '../app/app_controller.dart';
import '../app/backend_api.dart';
import '../app/trip.dart';
import '../packs/manifest.dart';
import '../packs/pack_state.dart';
import 'pal.dart';
import 'ready_screen.dart';
import 'storage_screen.dart';
import 'widgets.dart';

String _label(ManifestFile f) => switch (f.kind) {
      'map' => 'Map corridor',
      'routing' => 'Routing and rejoin slice',
      'poi' => 'Fuel, food and medical stops',
      _ => f.name,
    };

class PrepareScreen extends StatefulWidget {
  const PrepareScreen({super.key, required this.app, required this.trip});

  final AppController app;
  final Trip trip;

  @override
  State<PrepareScreen> createState() => _PrepareScreenState();
}

class _PrepareScreenState extends State<PrepareScreen> {
  StreamSubscription<dynamic>? _notices;
  String? _startError;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    _notices = widget.app.notices.listen((n) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(n.message)));
    });
    _start();
  }

  Future<void> _start({bool allowCellular = false}) async {
    setState(() => _startError = null);
    try {
      await widget.app.prepare(widget.trip, allowCellular: allowCellular);
    } on BackendError catch (e) {
      if (mounted) setState(() => _startError = e.status == 403 ? 'Some areas on this route are not unlocked yet. Go back and unlock them first.' : e.message);
    } on Object {
      if (mounted) setState(() => _startError = 'Could not reach the server to prepare this route. Check your connection and retry.');
    }
  }

  @override
  void dispose() {
    _notices?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    return ListenableBuilder(
      listenable: widget.app,
      builder: (context, _) {
        final r = widget.app.recordFor(widget.trip.packId);
        if (r.status == PackStatus.ready && !_navigated) {
          _navigated = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => ReadyScreen(app: widget.app, trip: widget.trip)));
          });
        }
        final m = r.manifest;
        final total = m?.totalBytes ?? 0;
        var offset = 0;
        final rows = <Widget>[];
        var activeShown = false;
        for (final f in m?.files ?? const <ManifestFile>[]) {
          offset += f.bytes;
          final done = r.bytesDone >= offset;
          final state = done ? RowState.done : (!activeShown && r.status == PackStatus.downloading ? RowState.active : RowState.todo);
          if (!done) activeShown = true;
          rows.add(StepRow(_label(f), done ? 'done' : mb(f.bytes), state: state));
        }
        final err = r.error;
        return Scaffold(
          appBar: AppBar(backgroundColor: p.bg, elevation: 0),
          body: SafeArea(
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
              const Text('Packing your trail', textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
              Text('Resumable. Safe to leave the app.', textAlign: TextAlign.center, style: TextStyle(color: p.mut, fontSize: 12)),
              const SizedBox(height: 20),
              Center(child: ProgressRing(progress: r.progress, label: '${(r.progress * 100).round()}%', sub: '${mb(r.bytesDone)} / ${mb(total)}')),
              const SizedBox(height: 16),
              ...rows,
              if (_startError != null) ...[Banner2(_startError!), BigButton('Retry', kind: ButtonKind.ghost, onPressed: _start)],
              if (r.status == PackStatus.paused && err?.kind == PackErrorKind.needsWifi) ...[
                Banner2(err!.message),
                BigButton('Use mobile data', onPressed: () => _start(allowCellular: true)),
                const SizedBox(height: 8),
                BigButton('Wait for Wi-Fi', kind: ButtonKind.ghost, onPressed: () => Navigator.pop(context)),
              ] else if (r.status == PackStatus.paused) ...[
                if (err != null) Banner2(err.message),
                BigButton('Resume', onPressed: _start),
              ] else if (r.status == PackStatus.failed) ...[
                if (err != null) Banner2(err.message),
                BigButton('Retry', onPressed: _start),
                if (err?.kind == PackErrorKind.lowStorage) ...[
                  const SizedBox(height: 8),
                  BigButton('Manage storage', kind: ButtonKind.ghost, onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => StorageScreen(app: widget.app)))),
                ],
              ] else if (r.status == PackStatus.downloading || r.status == PackStatus.queued || r.status == PackStatus.verifying) ...[
                const SizedBox(height: 8),
                BigButton('Pause', kind: ButtonKind.ghost, onPressed: () => widget.app.pause(widget.trip)),
                const SizedBox(height: 8),
                BigButton('Continue in background', kind: ButtonKind.ghost, onPressed: () => Navigator.pop(context)),
              ],
            ]),
          ),
        );
      },
    );
  }
}
