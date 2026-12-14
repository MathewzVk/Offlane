import 'entitlement_service.dart';
import 'navigation_guard.dart';
import 'token_renewer.dart';

enum StartDecision { allowed, needsUnlock, needsOnline }

class RideStart {
  const RideStart(this.decision, {this.regionId});
  final StartDecision decision;
  final String? regionId;
}

/// Entitlement is decided once, when a ride starts. After that the ride is never re-checked or interrupted,
/// and the navigation guard keeps every entitlement network call off until [endRide].
class RideController {
  RideController({required this.service, required this.renewer, required this.guard});

  final EntitlementService service;
  final TokenRenewer renewer;
  final NavigationGuard guard;

  bool _riding = false;

  bool get isRiding => _riding;

  Future<StartDecision> startRide(String regionId) async => (await startRideFor([regionId])).decision;

  /// Starts a ride that must be allowed in every one of [regionIds]. When a region is not owned, [RideStart.regionId]
  /// names the first one to unlock.
  Future<RideStart> startRideFor(Iterable<String> regionIds) async {
    final ids = regionIds.toList();
    if (_riding) return const RideStart(StartDecision.allowed);
    var results = await service.checkAll(ids);
    if (results.values.any((a) => a != Access.granted)) {
      await renewer.renew(force: true, allowCellular: true);
      results = await service.checkAll(ids);
    }
    final notOwned = results.entries.where((e) => e.value == Access.regionNotOwned).map((e) => e.key);
    if (notOwned.isNotEmpty) return RideStart(StartDecision.needsUnlock, regionId: notOwned.first);
    if (results.values.any((a) => a != Access.granted)) return const RideStart(StartDecision.needsOnline);
    _riding = true;
    guard.begin();
    return const RideStart(StartDecision.allowed);
  }

  void endRide() {
    if (!_riding) return;
    _riding = false;
    guard.end();
  }
}
