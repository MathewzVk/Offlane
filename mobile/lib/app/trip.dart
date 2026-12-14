import 'dart:math';

class Trip {
  const Trip({required this.id, required this.name, required this.subtitle, required this.route, this.approximate = true, this.roadKm, this.durationMin});

  final String id;
  final String name;
  final String subtitle;

  /// GeoJSON LineString Feature. Straight lines between waypoints until the road route is known.
  final Map<String, dynamic> route;

  /// True while [route] is only straight lines between waypoints, not a road-following route.
  final bool approximate;
  final double? roadKm;
  final int? durationMin;

  /// Packs are keyed by geometry, so a pack built for the rough line is never reused for the road route.
  String get packId => approximate ? id : '$id-road';

  Trip withRoad(Map<String, dynamic> road, {double? km, int? minutes}) =>
      Trip(id: id, name: name, subtitle: subtitle, route: road, approximate: false, roadKm: km, durationMin: minutes);

  List<List<double>> get coordinates => [
        for (final c in (route['geometry'] as Map<String, dynamic>)['coordinates'] as List) [for (final n in c as List) (n as num).toDouble()],
      ];

  double get distanceKm {
    if (roadKm != null) return roadKm!;
    final c = coordinates;
    var km = 0.0;
    for (var i = 1; i < c.length; i++) {
      km += _haversine(c[i - 1][1], c[i - 1][0], c[i][1], c[i][0]);
    }
    return km;
  }

  double get centerLng => coordinates.map((c) => c[0]).reduce((a, b) => a + b) / coordinates.length;
  double get centerLat => coordinates.map((c) => c[1]).reduce((a, b) => a + b) / coordinates.length;
}

double _haversine(double lat1, double lon1, double lat2, double lon2) {
  const r = 6371.0;
  double rad(double d) => d * pi / 180;
  final dLat = rad(lat2 - lat1);
  final dLon = rad(lon2 - lon1);
  final a = pow(sin(dLat / 2), 2) + cos(rad(lat1)) * cos(rad(lat2)) * pow(sin(dLon / 2), 2);
  return 2 * r * asin(sqrt(a));
}

/// Sample route used until riders can create their own.
const sampleTrip = Trip(
  id: 'nilambur-gudalur',
  name: 'Nilambur to Gudalur Ghat',
  subtitle: 'Hill road, forest reserve',
  route: {
    'type': 'Feature',
    'properties': {},
    'geometry': {
      'type': 'LineString',
      'coordinates': [
        [76.2262, 11.2745],
        [76.2650, 11.3140],
        [76.3300, 11.3600],
        [76.4100, 11.4300],
        [76.4900, 11.5000],
      ],
    },
  },
);

const munichTrip = Trip(
  id: 'munich-garmisch',
  name: 'Munich to Garmisch',
  subtitle: 'Alpine foothills',
  route: {
    'type': 'Feature',
    'properties': {},
    'geometry': {
      'type': 'LineString',
      'coordinates': [
        [11.575, 48.137],
        [11.1, 47.49],
      ],
    },
  },
);

const sampleTrips = [sampleTrip, munichTrip];

/// The sample trip closest to a point, used until riders can plan their own routes.
Trip nearestTrip(double? lng, double? lat) {
  if (lng == null || lat == null) return sampleTrip;
  Trip best = sampleTrips.first;
  var bestKm = double.infinity;
  for (final t in sampleTrips) {
    final start = t.coordinates.first;
    final km = _haversine(lat, lng, start[1], start[0]);
    if (km < bestKm) {
      bestKm = km;
      best = t;
    }
  }
  return best;
}
