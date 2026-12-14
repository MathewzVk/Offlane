import 'package:connectivity_plus/connectivity_plus.dart';

enum NetworkKind { none, wifi, cellular }

abstract class NetworkInfo {
  Future<NetworkKind> current();
  Stream<NetworkKind> get changes;
}

class ConnectivityNetworkInfo implements NetworkInfo {
  ConnectivityNetworkInfo([Connectivity? connectivity]) : _c = connectivity ?? Connectivity();

  final Connectivity _c;

  static NetworkKind _kind(List<ConnectivityResult> r) {
    if (r.contains(ConnectivityResult.wifi) || r.contains(ConnectivityResult.ethernet)) return NetworkKind.wifi;
    if (r.contains(ConnectivityResult.mobile) || r.contains(ConnectivityResult.vpn) || r.contains(ConnectivityResult.other)) return NetworkKind.cellular;
    return NetworkKind.none;
  }

  @override
  Future<NetworkKind> current() async => _kind(await _c.checkConnectivity());

  @override
  Stream<NetworkKind> get changes => _c.onConnectivityChanged.map(_kind).distinct();
}
