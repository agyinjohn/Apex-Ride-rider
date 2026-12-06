import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/driver_state.dart';
import 'core/push.dart';
import 'core/theme.dart';
import 'screens/driver_home.dart';
import 'screens/login_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Push.instance.init();
  runApp(ChangeNotifierProvider(create: (_) => DriverState()..load(), child: const ApexDriverApp()));
}

class ApexDriverApp extends StatelessWidget {
  const ApexDriverApp({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<DriverState>();
    return MaterialApp(
      title: 'Apex Driver',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      home: !s.ready
          ? const Scaffold(body: Center(child: CircularProgressIndicator()))
          : s.signedIn
              ? const DriverHome()
              : const LoginScreen(),
    );
  }
}
