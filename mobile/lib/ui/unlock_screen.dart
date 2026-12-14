import 'package:flutter/material.dart';

import '../app/app_controller.dart';
import '../app/backend_api.dart';
import 'pal.dart';
import 'widgets.dart';

class _Product {
  const _Product(this.id, this.title, this.detail, this.price);
  final String id;
  final String title;
  final String detail;
  final String price;
}

const _products = [
  _Product('day', 'Day pass', '24 hours, this region', '₹49'),
  _Product('trip', 'Trip pass', '7 days, this region, best for tours', '₹129'),
  _Product('region', 'Full region', 'Forever, all routes, free updates', '₹299'),
];

/// Shown at "Get route ready" when a route crosses regions the rider has not unlocked. Never during a ride.
class UnlockScreen extends StatefulWidget {
  const UnlockScreen({super.key, required this.app, required this.regions});

  final AppController app;
  final List<Crossing> regions;

  @override
  State<UnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends State<UnlockScreen> {
  String _product = 'trip';
  bool _busy = false;
  String? _error;

  Future<void> _unlock() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      for (final r in widget.regions) {
        await widget.app.purchase(r.id, _product);
      }
      if (mounted) Navigator.pop(context, true);
    } on Object catch (e) {
      if (mounted) setState(() => _error = 'Could not unlock: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    final names = widget.regions.length == 1 ? widget.regions.first.name : '${widget.regions.length} areas';
    return Scaffold(
      appBar: AppBar(backgroundColor: p.bg, elevation: 0),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Unlock $names', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(
              widget.regions.length > 1 ? '${widget.regions.map((r) => r.name).join(', ')}. Unlock now, at home. You are never asked mid-ride, and planning stays free.' : 'Unlock now, at home. You are never asked mid-ride, and planning stays free.',
              style: TextStyle(color: p.mut, fontSize: 13),
            ),
            const SizedBox(height: 16),
            for (final pr in _products)
              GestureDetector(
                onTap: () => setState(() => _product = pr.id),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: _product == pr.id ? p.tint(p.acc, .1) : p.surf2,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: _product == pr.id ? p.acc : Colors.transparent, width: 2),
                  ),
                  child: Row(children: [
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(pr.title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                      Text(pr.detail, style: TextStyle(color: p.mut, fontSize: 12)),
                    ])),
                    Text(pr.price, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: p.acc)),
                  ]),
                ),
              ),
            const Spacer(),
            Text('Sample prices. Store billing is not connected yet, so this unlocks for free.', style: TextStyle(color: p.mut, fontSize: 11)),
            const SizedBox(height: 8),
            Wrap(spacing: 6, children: [
              const Tag('Home region already free', kind: TagKind.accent),
              Tag('Restore purchases', onTap: () async {
                final messenger = ScaffoldMessenger.of(context);
                await widget.app.restorePurchases();
                messenger.showSnackBar(const SnackBar(content: Text('Purchases refreshed')));
              }),
            ]),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Banner2(_error!)),
            const SizedBox(height: 8),
            BigButton(_busy ? 'Unlocking...' : 'Unlock & download', onPressed: _busy ? null : _unlock),
          ]),
        ),
      ),
    );
  }
}
