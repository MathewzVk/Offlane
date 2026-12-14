import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app/app_controller.dart';
import '../app/backend_api.dart';
import '../app/location.dart';
import 'pal.dart';
import 'widgets.dart';

class _Place {
  const _Place(this.name, this.lng, this.lat);
  final String name;
  final double lng;
  final double lat;
}

/// Development-only stand-ins for a GPS fix, for emulators and riders who decline location.
const _debugPlaces = [
  _Place('Nilambur, India', 76.2262, 11.2745),
  _Place('Munich, Germany', 11.575, 48.137),
  _Place('Nairobi, Kenya', 36.82, -1.29),
];

/// First launch: one approximate GPS fix picks the rider's free home area. From there the map grows by unlocking
/// neighbouring areas. Only the area is kept, not the coordinates.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.app, this.allowManualPlaces = kDebugMode});

  final AppController app;

  /// Offer sample places when location is unavailable. Meant for development builds only.
  final bool allowManualPlaces;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  bool _busy = false;
  String? _error;
  LocationStatus? _problem;

  Future<void> _signUp(double lng, double lat) async {
    try {
      await widget.app.signUp(lng: lng, lat: lat);
    } on BackendError catch (e) {
      _error = e.status == 422 ? e.message : 'Could not set up your area: ${e.message}';
    } on Object {
      _error = 'Could not reach the server. Check your connection and try again.';
    }
  }

  Future<void> _useLocation() async {
    setState(() {
      _busy = true;
      _error = null;
      _problem = null;
    });
    final fix = await widget.app.location.current();
    if (fix.ok) {
      await _signUp(fix.lng!, fix.lat!);
    } else {
      _problem = fix.status;
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _usePlace(_Place p) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    await _signUp(p.lng, p.lat);
    if (mounted) setState(() => _busy = false);
  }

  String get _problemText => switch (_problem) {
        LocationStatus.deniedForever => 'Location is turned off for Ridgeline. Turn it on in Settings to find your home area.',
        LocationStatus.denied => 'Ridgeline needs your approximate location once, to choose your free home area.',
        LocationStatus.serviceOff => 'Location services are off on this phone. Turn them on and try again.',
        _ => 'Could not get your location. Try again, outdoors if possible.',
      };

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    return Scaffold(
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(22), children: [
          Text('Ridgeline', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: p.acc)),
          const SizedBox(height: 4),
          Text('Offline rides, in nature', style: TextStyle(color: p.mut)),
          const SizedBox(height: 32),
          const Text('Start where you are', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text(
            'Your home area is free. It is the 45 km hexagon of map around you. Later you can grow your map by unlocking the areas next to it, at home, never mid-ride.',
            style: TextStyle(color: p.mut, fontSize: 13.5, height: 1.4),
          ),
          const SizedBox(height: 14),
          Text('We use your approximate location once, and keep only your home area, not your coordinates.', style: TextStyle(color: p.mut, fontSize: 12)),
          const SizedBox(height: 24),
          if (_problem != null) ...[
            Banner2(_problemText),
            if (_problem == LocationStatus.deniedForever) BigButton('Open settings', kind: ButtonKind.ghost, onPressed: widget.app.location.openSettings),
            const SizedBox(height: 8),
          ],
          if (_error != null) ...[Banner2(_error!), const SizedBox(height: 8)],
          BigButton(_busy ? 'Finding your area...' : (_problem == null ? 'Use my location' : 'Try again'), onPressed: _busy ? null : _useLocation),
          if (widget.allowManualPlaces && (_problem != null || kDebugMode)) ...[
            const SizedBox(height: 28),
            Text('DEVELOPMENT: pretend to be in', style: TextStyle(color: p.mut, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: .6)),
            const SizedBox(height: 8),
            for (final place in _debugPlaces)
              Padding(padding: const EdgeInsets.only(bottom: 8), child: BigButton(place.name, kind: ButtonKind.ghost, onPressed: _busy ? null : () => _usePlace(place))),
          ],
        ]),
      ),
    );
  }
}
