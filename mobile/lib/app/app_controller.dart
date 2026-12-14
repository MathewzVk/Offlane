import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../entitlement/entitlement_api.dart';
import '../entitlement/entitlement_service.dart';
import '../entitlement/navigation_guard.dart';
import '../entitlement/network_info.dart';
import '../entitlement/ride_controller.dart';
import '../entitlement/token.dart';
import '../entitlement/token_renewer.dart';
import '../entitlement/trusted_clock.dart';
import '../map/offline_map.dart';
import '../packs/downloader.dart';
import '../packs/pack_manager.dart';
import '../packs/pack_repository.dart';
import '../packs/pack_state.dart';
import 'backend_api.dart';
import 'location.dart';
import 'session.dart';
import 'trip.dart';

class TripPlan {
  const TripPlan({required this.estimateBytes, required this.crossings});
  final int estimateBytes;
  final List<Crossing> crossings;

  List<Crossing> get needsUnlock => [for (final c in crossings) if (!c.owned) c];
}

/// The one object the UI talks to. It owns the pack manager, entitlement service, renewer and ride controller,
/// and wires them to the backend and the network.
class AppController extends ChangeNotifier {
  AppController._({
    required this.session,
    required this.backend,
    required this.manager,
    required this.entitlements,
    required this.renewer,
    required this.rides,
    required this.guard,
    required this.network,
    required this.dir,
    required this.entitlementApi,
    required this.location,
  });

  final Session session;
  final BackendApi backend;
  final PackManager manager;
  final EntitlementService entitlements;
  final TokenRenewer renewer;
  final RideController rides;
  final NavigationGuard guard;
  final NetworkInfo network;
  final Directory dir;
  final HttpEntitlementApi entitlementApi;
  final LocationProvider location;

  final records = <String, PackRecord>{};
  final _tripRegions = <String, List<String>>{};
  final _names = <String, String>{};
  final _resolvers = <String, Future<ResolvedPack> Function()>{};
  final _subs = <StreamSubscription<dynamic>>[];
  Trip? _riding;

  Stream<CellularNotice> get notices => manager.notices;

  static Future<AppController> create({
    required Directory dir,
    required Uri baseUrl,
    NetworkInfo? network,
    LocationProvider? location,
    FreeSpace? freeSpace,
    Downloader? downloader,
    DateTime Function()? now,
    int cellularAutoBytes = 10 * 1000 * 1000,
  }) async {
    await dir.create(recursive: true);
    final session = await Session.load(File(p.join(dir.path, 'session.json')));
    final net = network ?? ConnectivityNetworkInfo();
    final guard = NavigationGuard();
    final clock = TrustedClock(File(p.join(dir.path, 'clock.json')), deviceNow: now);
    final entitlements = EntitlementService(file: File(p.join(dir.path, 'entitlement.json')), clock: clock);
    final entApi = HttpEntitlementApi(baseUrl: baseUrl, userId: () => session.userId, guard: guard);
    final renewer = TokenRenewer(service: entitlements, api: entApi, network: net, guard: guard, now: now);

    late final AppController self;
    final manager = PackManager(
      repo: FilePackRepository(File(p.join(dir.path, 'packs.json'))),
      root: Directory(p.join(dir.path, 'packs')),
      manifestProvider: (id) {
        final r = self._resolvers[id];
        if (r == null) throw StateError('No source known for pack $id');
        return r();
      },
      downloader: downloader ?? Downloader(),
      freeSpace: freeSpace ?? () async => 1 << 40,
      baseUrl: baseUrl,
      network: net,
      cellularAutoBytes: cellularAutoBytes,
      now: now,
    );
    self = AppController._(
      session: session,
      backend: BackendApi(baseUrl: baseUrl, userId: () => session.userId),
      manager: manager,
      entitlements: entitlements,
      renewer: renewer,
      rides: RideController(service: entitlements, renewer: renewer, guard: guard),
      guard: guard,
      network: net,
      dir: dir,
      entitlementApi: entApi,
      location: location ?? GeolocatorLocation(),
    );
    await self._init();
    return self;
  }

  File get _tripRegionsFile => File(p.join(dir.path, 'trip-regions.json'));

  Future<void> _init() async {
    if (await _tripRegionsFile.exists()) {
      try {
        final j = jsonDecode(await _tripRegionsFile.readAsString()) as Map<String, dynamic>;
        for (final e in (j['trips'] as Map<String, dynamic>? ?? {}).entries) {
          _tripRegions[e.key] = List<String>.from(e.value as List);
        }
        _names.addAll(Map<String, String>.from(j['names'] as Map? ?? {}));
      } on Object {
        // a damaged cache just means the regions are looked up again
      }
    }
    await manager.recover();
    for (final r in await manager.repo.all()) {
      records[r.id] = r;
    }
    _subs.add(manager.updates.listen((r) {
      records[r.id] = r;
      notifyListeners();
    }));
    manager.watchNetwork();
    _subs.add(network.changes.listen((_) => unawaited(renewer.renew())));
    _startup = renewer.renew();
    unawaited(_startup);
  }

  Future<Object?>? _startup;

  /// Completes when the renewal started at launch has finished. Tests use it to avoid racing file writes.
  Future<void> get idle async {
    await _startup;
  }

  PackRecord recordFor(String id) => records[id] ?? PackRecord(id: id);

  bool get isRiding => rides.isRiding;

  // ---- account ----

  /// Creates the rider's free home area from an approximate location and fetches the first entitlement token.
  Future<HomeArea> signUp({required double lng, required double lat}) async {
    final home = await backend.signup(lng: lng, lat: lat);
    await session.setHome(id: home.id, name: home.name, lng: home.lng, lat: home.lat);
    _names[home.id] = home.name;
    await renewer.renew(force: true, allowCellular: true);
    notifyListeners();
    return home;
  }

  /// The sample trip nearest to the rider's home area.
  Trip get suggestedTrip => nearestTrip(session.homeLng, session.homeLat);

  /// A readable name for an area id, from what planning and sign-up told us.
  String areaName(String id) => _names[id] ?? 'this area';

  Future<void> purchase(String regionId, String product) async {
    await backend.purchase(regionId, product);
    await renewer.renew(force: true, allowCellular: true);
    notifyListeners();
  }

  Future<void> restorePurchases() async {
    await renewer.renew(force: true, allowCellular: true);
    notifyListeners();
  }

  Future<TokenClaims?> license() => entitlements.currentClaims();

  // ---- trips ----

  File get _roadsFile => File(p.join(dir.path, 'roads.json'));

  /// The trip with a road-following route: from the saved copy if there is one (so it works offline), otherwise
  /// from the routing service. If neither is available the trip is returned unchanged, still approximate.
  Future<Trip> withRoad(Trip trip) async {
    if (!trip.approximate) return trip;
    final saved = <String, dynamic>{};
    if (await _roadsFile.exists()) {
      try {
        saved.addAll(jsonDecode(await _roadsFile.readAsString()) as Map<String, dynamic>);
      } on Object {
        // a damaged cache is just refetched
      }
    }
    final hit = saved[trip.id] as Map<String, dynamic>?;
    if (hit != null) return trip.withRoad(hit['route'] as Map<String, dynamic>, km: (hit['km'] as num).toDouble(), minutes: (hit['min'] as num).toInt());
    try {
      final r = await backend.planRoute(trip.coordinates);
      saved[trip.id] = {'route': r.route, 'km': r.km, 'min': r.minutes};
      await _roadsFile.writeAsString(jsonEncode(saved), flush: true);
      return trip.withRoad(r.route, km: r.km, minutes: r.minutes);
    } on Object {
      return trip;
    }
  }

  Future<TripPlan> plan(Trip trip) async {
    final results = await Future.wait([backend.estimateBytes(trip.route), backend.routeRegions(trip.route)]);
    final crossings = results[1] as List<Crossing>;
    _tripRegions[trip.packId] = [for (final c in crossings) c.id];
    for (final c in crossings) {
      _names[c.id] = c.name;
    }
    await _tripRegionsFile.writeAsString(jsonEncode({'trips': _tripRegions, 'names': _names}), flush: true);
    return TripPlan(estimateBytes: results[0] as int, crossings: crossings);
  }

  Future<PackRecord> prepare(Trip trip, {bool allowCellular = false}) {
    _resolvers[trip.packId] = () => backend.buildRoutePack(trip.route);
    return manager.start(trip.packId, allowCellular: allowCellular);
  }

  Future<PackRecord> pause(Trip trip) => manager.pause(trip.packId);

  /// Decides entitlement for every region the route crosses (remembered from planning, so it works offline),
  /// then begins guidance if allowed.
  Future<RideStart> startRide(Trip trip) async {
    final regionIds = _tripRegions[trip.packId] ?? [if (session.homeRegionId != null) session.homeRegionId!];
    final start = await rides.startRideFor(regionIds);
    if (start.decision == StartDecision.allowed) _riding = trip;
    notifyListeners();
    return start;
  }

  void endRide() {
    rides.endRide();
    _riding = null;
    notifyListeners();
  }

  Trip? get ridingTrip => _riding;

  /// West, south, east, north of the downloaded map, so the camera can be kept inside it.
  List<double>? boundsFor(String packId) => records[packId]?.manifest?.bounds;

  Future<OfflineMapStyle> mapStyleFor(String packId) =>
      OfflineMapStyle.forPack(packDir: manager.packDir(packId), assetsDir: Directory(p.join(dir.path, 'map')));

  // ---- storage ----

  Future<void> deletePack(String id) async {
    await manager.delete(id);
    records.remove(id);
    notifyListeners();
  }

  /// Removes every finished pack. In-progress, paused and failed packs are left alone.
  Future<int> clearCompleted() async {
    var freed = 0;
    for (final r in records.values.toList()) {
      if (r.status == PackStatus.ready || r.status == PackStatus.stale || r.status == PackStatus.expired) {
        freed += r.manifest?.totalBytes ?? 0;
        await deletePack(r.id);
      }
    }
    return freed;
  }

  int get storageBytes => records.values.where((r) => r.manifest != null).fold(0, (a, r) => a + (r.manifest!.totalBytes));

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    unawaited(manager.dispose());
    backend.close();
    entitlementApi.close();
    super.dispose();
  }
}
