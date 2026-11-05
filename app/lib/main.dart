import 'package:flutter/material.dart';

import 'src/app_controller.dart';
import 'src/ui/home_shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = AppController();
  Object? initError;
  try {
    await controller.init();
  } catch (e) {
    initError = e;
  }
  runApp(AKeyApp(controller: controller, initError: initError));
}

class AKeyApp extends StatelessWidget {
  const AKeyApp({super.key, required this.controller, this.initError});

  final AppController controller;
  final Object? initError;

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF3D5AFE);
    return MaterialApp(
      title: 'AKey',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: seed, useMaterial3: true),
      darkTheme: ThemeData(colorSchemeSeed: seed, brightness: Brightness.dark, useMaterial3: true),
      home: initError != null
          ? Scaffold(body: Center(child: Text('起動できませんでした: $initError')))
          : HomeShell(controller: controller),
    );
  }
}
