import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'login_screen.dart';
import 'home_page.dart';
import 'welcome_page.dart';
import 'sessions_page.dart';
import 'ip_config_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp();
  FirebaseDatabase.instance.setPersistenceEnabled(true);
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  // 🔹 Verifica si hay IP guardada
  Future<String?> getSavedIp() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('server_ip');
  }

  // 🔹 Verifica si hay sesión activa
  Future<bool> isLoggedIn() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('token');
    return token != null && token.isNotEmpty;
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Wearable BLE Controller',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
        useMaterial3: true,
      ),
      routes: {
        '/welcome': (context) => const WelcomePage(),
        '/home': (context) => const HomePage(),
        '/sessions': (context) => const SessionsPage(),
      },
      home: FutureBuilder<String?>(
        future: getSavedIp(),
        builder: (context, ipSnapshot) {
          if (ipSnapshot.connectionState == ConnectionState.waiting) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            );
          }

          // ❌ No hay IP → configurar IP
          if (ipSnapshot.data == null) {
            return const IpConfigScreen();
          }

          // ✅ Hay IP → verificar login
          return FutureBuilder<bool>(
            future: isLoggedIn(),
            builder: (context, loginSnapshot) {
              if (loginSnapshot.connectionState ==
                  ConnectionState.waiting) {
                return const Scaffold(
                  body: Center(child: CircularProgressIndicator()),
                );
              }

              if (loginSnapshot.data == true) {
                return const WelcomePage();
              } else {
                return const LoginScreen();
              }
            },
          );
        },
      ),
    );
  }
}
