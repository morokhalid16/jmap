import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../widgets/avatar.dart';
import '../widgets/follow.dart';
import 'profile_page.dart';
import 'user_page.dart';

/// Retrouver un membre par son identifiant (@pseudo) ou son prénom.
class SearchPeoplePage extends StatefulWidget {
  const SearchPeoplePage({super.key, this.autofocus = true});

  /// Faux dans l'onglet « Amis » (pas de clavier à l'ouverture).
  final bool autofocus;

  @override
  State<SearchPeoplePage> createState() => _SearchPeoplePageState();
}

class _SearchPeoplePageState extends State<SearchPeoplePage> {
  final _db = Supabase.instance.client;
  late final String _me = _db.auth.currentUser!.id;
  final _input = TextEditingController();
  Timer? _debounce;

  List<Map<String, dynamic>> _results = [];
  Set<String> _iFollow = {};
  Set<String> _blocked = {};
  bool _loading = false;
  String _lastQuery = '';

  @override
  void initState() {
    super.initState();
    _loadMine();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _input.dispose();
    super.dispose();
  }

  Future<void> _loadMine() async {
    try {
      final r = await Future.wait<dynamic>([
        _db.from('follows').select('followed_id').eq('follower_id', _me),
        _db.from('blocks').select('blocked_id').eq('blocker_id', _me),
      ]);
      _iFollow = {for (final f in r[0] as List) f['followed_id'] as String};
      _blocked = {for (final b in r[1] as List) b['blocked_id'] as String};
    } catch (_) {}
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () => _search(v));
  }

  Future<void> _search(String raw) async {
    // « @khalid » ou « khalid » ; on retire les caractères spéciaux de la requête.
    final q = raw
        .trim()
        .replaceFirst(RegExp(r'^@'), '')
        .replaceAll(RegExp(r'[,()%*\\"]'), '');
    _lastQuery = q;
    if (q.length < 2) {
      setState(() {
        _results = [];
        _loading = false;
      });
      return;
    }
    setState(() => _loading = true);
    try {
      final rows = await _db
          .from('profiles')
          .select('id, display_name, username, avatar_path')
          .or('username.ilike.${q.toLowerCase()}*,display_name.ilike.*$q*')
          .limit(30);
      if (!mounted || q != _lastQuery) return;
      final list = [
        for (final r in rows)
          if (!_blocked.contains(r['id'])) r,
      ];
      // Identifiant exact en premier, puis ceux qui commencent par la recherche.
      int rank(Map<String, dynamic> r) {
        final u = (r['username'] as String?) ?? '';
        if (u == q.toLowerCase()) return 0;
        if (u.startsWith(q.toLowerCase())) return 1;
        return 2;
      }

      list.sort((a, b) => rank(a).compareTo(rank(b)));
      setState(() {
        _results = list;
        _loading = false;
      });
    } catch (e) {
      debugPrint('Recherche de membres : $e');
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final q = _input.text.trim();
    return Scaffold(
      appBar: AppBar(title: const Text('Retrouver des amis')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: TextField(
              controller: _input,
              autofocus: widget.autofocus,
              autocorrect: false,
              onChanged: _onChanged,
              textInputAction: TextInputAction.search,
              onSubmitted: _search,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search_rounded),
                hintText: '@identifiant ou prénom',
              ),
            ),
          ),
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: _results.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      q.length < 2
                          ? 'Demande son identifiant à ton ami (il le trouve sous son nom, dans son profil), puis tape-le ici.'
                          : (_loading ? '' : 'Aucun membre trouvé.'),
                      textAlign: TextAlign.center,
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  )
                : ListView.builder(
                    itemCount: _results.length,
                    itemBuilder: (context, i) {
                      final p = _results[i];
                      final id = p['id'] as String;
                      final isMe = id == _me;
                      final n = (p['display_name'] as String?)?.trim() ?? '';
                      return ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20,
                        ),
                        leading: Avatar(
                          path: p['avatar_path'] as String?,
                          radius: 22,
                          userId: id,
                        ),
                        title: Text(
                          isMe ? 'Toi' : (n.isEmpty ? 'Membre' : n),
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text('@${p['username']}'),
                        trailing: isMe
                            ? null
                            : FollowButton(
                                userId: id,
                                following: _iFollow.contains(id),
                                compact: true,
                                onChanged: (f) =>
                                    f ? _iFollow.add(id) : _iFollow.remove(id),
                              ),
                        onTap: () => Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => isMe
                                ? const ProfilePage()
                                : UserPage(userId: id),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
