import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'pages/activity_page.dart';
import 'pages/create_activity_page.dart';
import 'pages/legal_page.dart';
import 'pages/profile_page.dart';

// Les clés ne sont pas écrites dans le code : on les passe au lancement
//   flutter run --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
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
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF6C5CE7)),
        useMaterial3: true,
      ),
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
            'flutter run --dart-define=SUPABASE_URL=... '
            '--dart-define=SUPABASE_ANON_KEY=...',
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}

/// Affiche la connexion ou la liste des activités selon que l'utilisateur est connecté.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AuthState>(
      stream: Supabase.instance.client.auth.onAuthStateChange,
      builder: (context, _) {
        final session = Supabase.instance.client.auth.currentSession;
        return session == null ? const AuthPage() : const ActivitiesPage();
      },
    );
  }
}

class AuthPage extends StatefulWidget {
  const AuthPage({super.key});

  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _name = TextEditingController();
  bool _signUp = false;
  bool _accepted = false;
  bool _loading = false;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_signUp) {
      if (_name.text.trim().isEmpty) {
        _toast('Indique ton prénom.');
        return;
      }
      if (!_accepted) {
        _toast(
          'Tu dois avoir 18 ans et accepter les conditions pour t\'inscrire.',
        );
        return;
      }
    }
    setState(() => _loading = true);
    final auth = Supabase.instance.client.auth;
    try {
      if (_signUp) {
        await auth.signUp(
          email: _email.text.trim(),
          password: _password.text,
          data: {
            'display_name': _name.text.trim(),
            // Enregistré dans le profil par le trigger handle_new_user
            'terms_version': termsVersion,
          },
        );
        if (mounted && auth.currentSession == null) {
          _toast('Vérifie ta boîte mail pour confirmer ton compte.');
        }
      } else {
        await auth.signInWithPassword(
          email: _email.text.trim(),
          password: _password.text,
        );
      }
    } on AuthException catch (e) {
      _toast(e.message);
    } catch (_) {
      _toast('Une erreur est survenue. Réessaie.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Widget _termsCheckbox(BuildContext context) {
    final link = TextStyle(
      color: Theme.of(context).colorScheme.primary,
      decoration: TextDecoration.underline,
    );
    Widget linkTo(String label, LegalDoc doc) => InkWell(
      onTap: () => openLegal(context, doc),
      child: Text(label, style: link),
    );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Checkbox(
          value: _accepted,
          onChanged: (v) => setState(() => _accepted = v ?? false),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text.rich(
              TextSpan(
                children: [
                  const TextSpan(
                    text: 'J\'ai 18 ans ou plus et j\'accepte les ',
                  ),
                  WidgetSpan(
                    child: linkTo('conditions d\'utilisation', LegalDoc.terms),
                  ),
                  const TextSpan(text: ' et la '),
                  WidgetSpan(
                    child: linkTo(
                      'politique de confidentialité',
                      LegalDoc.privacy,
                    ),
                  ),
                  const TextSpan(text: '.'),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'JMAP',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.displaySmall,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Trouve des gens pour faire des trucs ensemble.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 32),
                  if (_signUp) ...[
                    TextField(
                      controller: _name,
                      decoration: const InputDecoration(labelText: 'Prénom'),
                    ),
                    const SizedBox(height: 12),
                  ],
                  TextField(
                    controller: _email,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(labelText: 'E-mail'),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _password,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'Mot de passe',
                    ),
                  ),
                  if (_signUp) ...[
                    const SizedBox(height: 16),
                    _termsCheckbox(context),
                  ],
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: _loading ? null : _submit,
                    child: Text(_signUp ? 'Créer mon compte' : 'Se connecter'),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      _signUp = !_signUp;
                      _accepted = false;
                    }),
                    child: Text(
                      _signUp
                          ? 'J\'ai déjà un compte'
                          : 'Pas de compte ? S\'inscrire',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ActivitiesPage extends StatefulWidget {
  const ActivitiesPage({super.key});

  @override
  State<ActivitiesPage> createState() => _ActivitiesPageState();
}

class _ActivitiesPageState extends State<ActivitiesPage> {
  final _db = Supabase.instance.client;
  late Future<List<Map<String, dynamic>>> _future = _fetch();

  /// Activités à venir, sans celles des membres que j'ai bloqués.
  Future<List<Map<String, dynamic>>> _fetch() async {
    final results = await Future.wait([
      _db
          .from('activities')
          .select('id, host_id, title, place_name, city, starts_at')
          .gte('starts_at', DateTime.now().toUtc().toIso8601String())
          .order('starts_at')
          .limit(50),
      _db
          .from('blocks')
          .select('blocked_id')
          .eq('blocker_id', _db.auth.currentUser!.id),
    ]);
    final blocked = {for (final b in results[1]) b['blocked_id'] as String};
    return results[0].where((a) => !blocked.contains(a['host_id'])).toList();
  }

  Future<void> _refresh() async {
    final f = _fetch();
    setState(() => _future = f);
    await f;
  }

  Future<void> _open(Widget page) async {
    final changed = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => page));
    if (changed == true && mounted) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Activités'),
        actions: [
          IconButton(
            tooltip: 'Mon profil',
            icon: const Icon(Icons.account_circle_outlined),
            onPressed: () => _open(const ProfilePage()),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _open(const CreateActivityPage()),
        icon: const Icon(Icons.add),
        label: const Text('Créer'),
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return _scrollable(
              const Text('Impossible de charger les activités.'),
            );
          }
          final rows = snap.data ?? [];
          if (rows.isEmpty) {
            return _scrollable(
              const Text('Aucune activité pour l\'instant. Crée la première !'),
            );
          }
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              itemCount: rows.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) {
                final a = rows[i];
                final when = DateTime.parse(a['starts_at'] as String).toLocal();
                return ListTile(
                  title: Text(a['title'] as String),
                  subtitle: Text(
                    '${a['place_name']}, ${a['city']} · ${when.day}/${when.month} à ${when.hour}h${when.minute.toString().padLeft(2, '0')}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () =>
                      _open(ActivityPage(activityId: a['id'] as String)),
                );
              },
            ),
          );
        },
      ),
    );
  }

  /// Message centré qu'on peut quand même tirer vers le bas pour rafraîchir.
  Widget _scrollable(Widget child) => RefreshIndicator(
    onRefresh: _refresh,
    child: LayoutBuilder(
      builder: (context, c) => SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        child: SizedBox(
          height: c.maxHeight,
          child: Center(child: child),
        ),
      ),
    ),
  );
}
