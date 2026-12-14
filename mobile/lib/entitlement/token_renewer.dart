import 'dart:async';

import 'entitlement_api.dart';
import 'entitlement_service.dart';
import 'navigation_guard.dart';
import 'network_info.dart';

enum RenewOutcome { renewed, notNeeded, blockedByNavigation, waitingForWifi, offline, throttled, failed }

/// Silent token renewal: runs when the token is close to expiry, only on Wi-Fi, never during navigation,
/// and backs off after failures. A ride start may force a renewal on any network, since it happens before
/// guidance begins.
class TokenRenewer {
  TokenRenewer({
    required this.service,
    required this.api,
    required this.network,
    required this.guard,
    DateTime Function()? now,
    this.retryAfter = const Duration(hours: 6),
  }) : _now = now ?? DateTime.now;

  final EntitlementService service;
  final EntitlementApi api;
  final NetworkInfo network;
  final NavigationGuard guard;
  final Duration retryAfter;
  final DateTime Function() _now;

  DateTime? _lastFailure;
  Future<RenewOutcome>? _inFlight;

  Future<RenewOutcome> renew({bool force = false, bool allowCellular = false}) {
    if (guard.active) return Future.value(RenewOutcome.blockedByNavigation);
    return _inFlight ??= _renew(force, allowCellular).whenComplete(() => _inFlight = null);
  }

  Future<RenewOutcome> _renew(bool force, bool allowCellular) async {
    if (!force) {
      if (!await service.needsRenewal()) return RenewOutcome.notNeeded;
      final failed = _lastFailure;
      if (failed != null && _now().difference(failed) < retryAfter) return RenewOutcome.throttled;
    }
    switch (await network.current()) {
      case NetworkKind.none:
        return RenewOutcome.offline;
      case NetworkKind.cellular when !allowCellular:
        return RenewOutcome.waitingForWifi;
      default:
    }
    try {
      final jwks = await api.fetchJwks();
      final token = await api.fetchToken();
      if (!(await service.install(token, jwks)).ok) return _fail();
      _lastFailure = null;
      return RenewOutcome.renewed;
    } on NavigationActiveError {
      return RenewOutcome.blockedByNavigation;
    } on Object {
      return _fail();
    }
  }

  RenewOutcome _fail() {
    _lastFailure = _now();
    return RenewOutcome.failed;
  }
}
