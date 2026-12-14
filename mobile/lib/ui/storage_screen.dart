import 'package:flutter/material.dart';

import '../app/app_controller.dart';
import '../packs/pack_state.dart';
import 'pal.dart';
import 'widgets.dart';

class StorageScreen extends StatelessWidget {
  const StorageScreen({super.key, required this.app});

  final AppController app;

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final packs = app.records.values.where((r) => r.manifest != null).toList();
        return Scaffold(
          appBar: AppBar(backgroundColor: p.bg, elevation: 0, title: const Text('Storage', style: TextStyle(fontWeight: FontWeight.w800))),
          body: SafeArea(
            child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
              Row(children: [
                Expanded(child: StatBox(mb(app.storageBytes), 'used by packs')),
                const SizedBox(width: 8),
                Expanded(child: StatBox('${packs.length}', 'packs')),
              ]),
              const SizedBox(height: 14),
              if (packs.isEmpty) Padding(padding: const EdgeInsets.all(20), child: Text('No packs yet. Prepare a route and it will appear here.', textAlign: TextAlign.center, style: TextStyle(color: p.mut))),
              for (final r in packs)
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.fromLTRB(14, 8, 6, 8),
                  decoration: BoxDecoration(color: p.surf2, borderRadius: BorderRadius.circular(16)),
                  child: Row(children: [
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(r.id, style: const TextStyle(fontWeight: FontWeight.w700)),
                      Text('${mb(r.manifest!.totalBytes)}, ${r.effectiveStatus(DateTime.now()).name}', style: TextStyle(color: p.mut, fontSize: 12)),
                    ])),
                    IconButton(icon: const Icon(Icons.delete_outline), tooltip: 'Delete', onPressed: () => app.deletePack(r.id)),
                  ]),
                ),
              const SizedBox(height: 10),
              BigButton(
                'Clear completed packs',
                kind: ButtonKind.ghost,
                onPressed: packs.any((r) => r.status == PackStatus.ready || r.status == PackStatus.stale || r.status == PackStatus.expired)
                    ? () async {
                        final messenger = ScaffoldMessenger.of(context);
                        final freed = await app.clearCompleted();
                        messenger.showSnackBar(SnackBar(content: Text('Freed ${mb(freed)}')));
                      }
                    : null,
              ),
              const SizedBox(height: 8),
              Text('Only finished packs are removed. Downloads in progress and paused downloads are kept.', style: TextStyle(color: p.mut, fontSize: 11)),
            ]),
          ),
        );
      },
    );
  }
}
