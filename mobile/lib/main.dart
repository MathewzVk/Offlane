import 'dart:io';

import 'package:disk_space_plus/disk_space_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app/app_controller.dart';
import 'ui/onboarding_screen.dart';
import 'ui/pal.dart';
import 'ui/plan_screen.dart';

const _backendUrl = String.fromEnvironment('BACKEND_URL');

Uri _defaultBackend() {
  if (_backendUrl.isNotEmpty) return Uri.parse(_backendUrl.endsWith('/') ? _backendUrl : '$_backendUrl/');
  return Uri.parse(!kIsWeb && Platform.isAndroid ? 'http://10.0.2.2:3111/' : 'http://127.0.0.1:3111/');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final support = await getApplicationSupportDirectory();
  final disk = DiskSpacePlus();
  final app = await AppController.create(
    dir: Directory(p.join(support.path, 'app')),
    baseUrl: _defaultBackend(),
    freeSpace: () async {
      final mbFree = await disk.getFreeDiskSpaceForPath(support.path);
      return mbFree == null ? 1 << 40 : (mbFree * 1024 * 1024).floor();
    },
  );
  runApp(RidgelineApp(app: app));
}

class RidgelineApp extends StatelessWidget {
  const RidgelineApp({super.key, required this.app});

  final AppController app;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Ridgeline',
        debugShowCheckedModeBanner: false,
        theme: Pal.light.theme(Brightness.light),
        darkTheme: Pal.dark.theme(Brightness.dark),
        home: ListenableBuilder(
          listenable: app,
          builder: (context, _) => app.session.signedUp ? PlanScreen(app: app, trip: app.suggestedTrip) : OnboardingScreen(app: app),
        ),
      );
}
