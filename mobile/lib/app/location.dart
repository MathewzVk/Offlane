import 'package:geolocator/geolocator.dart';

enum LocationStatus { granted, denied, deniedForever, serviceOff, failed }

class LocationResult {
  const LocationResult.ok(double this.lng, double this.lat) : status = LocationStatus.granted;
  const LocationResult.fail(this.status)
      : lng = null,
        lat = null;

  final LocationStatus status;
  final double? lng;
  final double? lat;

  bool get ok => status == LocationStatus.granted;
}

abstract class LocationProvider {
  Future<LocationResult> current();
  Future<void> openSettings();
}

/// One approximate fix, used only to pick the rider's free home area. Only coarse location is requested.
class GeolocatorLocation implements LocationProvider {
  @override
  Future<LocationResult> current() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return const LocationResult.fail(LocationStatus.serviceOff);
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.deniedForever) return const LocationResult.fail(LocationStatus.deniedForever);
      if (permission == LocationPermission.denied) return const LocationResult.fail(LocationStatus.denied);
      final p = await Geolocator.getCurrentPosition(locationSettings: const LocationSettings(accuracy: LocationAccuracy.low, timeLimit: Duration(seconds: 20)));
      return LocationResult.ok(p.longitude, p.latitude);
    } on Object {
      return const LocationResult.fail(LocationStatus.failed);
    }
  }

  @override
  Future<void> openSettings() async {
    await Geolocator.openAppSettings();
  }
}
