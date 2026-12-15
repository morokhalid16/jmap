import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'pages/auth_page.dart';
import 'pages/home_page.dart';
import 'theme.dart';

// Les clés ne sont pas écrites dans le code : on les passe au lancement
//   flutter run --dart-define-from-file=env.json
const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('fr_FR');
  if (supabaseUrl.isNotEmpty) {
    await Supabase.initialize(
      url: supabaseUrl,
      publishableKey: supabaseAnonKey,
    );
  }
  runApp(const JmapApp());
}

class JmapApp extends StatelessWidget {
  const JmapApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'JMAP',
      debugShowCheckedModeBanner: false,
      // Calendriers, horloges et textes système en français
      locale: const Locale('fr', 'FR'),
      supportedLocales: const [Locale('fr', 'FR')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      // Suit le réglage clair / sombre du téléphone
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: supabaseUrl.isEmpty ? const MissingConfigPage() : const AuthGate(),
    );
  }
}

class MissingConfigPage extends StatelessWidget {
  const MissingConfigPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Padding(
        padding: EdgeInsets.all(24),
        child: Center(
          child: Text(
            'Configuration manquante.\n\nLance l\'app avec :\n'
            'flutter run --dart-define-from-file=env.json',
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}

/// Affiche la connexion ou l'accueil selon que l'utilisateur est connecté.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AuthState>(
      stream: Supabase.instance.client.auth.onAuthStateChange,
      builder: (context, _) {
        final session = Supabase.instance.client.auth.currentSession;
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 350),
          child: session == null
              ? const AuthPage(key: ValueKey('auth'))
              : const HomePage(key: ValueKey('home')),
        );
      },
    );
  }
}
