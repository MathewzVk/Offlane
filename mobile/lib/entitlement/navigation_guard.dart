class NavigationActiveError implements Exception {
  const NavigationActiveError();
  @override
  String toString() => 'Entitlement network calls are blocked while navigating';
}

/// Tracks whether turn-by-turn guidance is running. While it is, entitlement code must not touch the network.
class NavigationGuard {
  int _depth = 0;

  bool get active => _depth > 0;

  void begin() => _depth++;

  void end() {
    if (_depth > 0) _depth--;
  }

  void assertIdle() {
    if (active) throw const NavigationActiveError();
  }
}
