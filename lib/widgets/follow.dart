import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../pages/profile_page.dart';
import '../pages/user_page.dart';
import '../theme.dart';
import 'avatar.dart';
import 'ui.dart';

SupabaseClient get _db => Supabase.instance.client;

/// Nombre d'abonnés et d'abonnements d'un membre.
class FollowStats extends StatelessWidget {
  const FollowStats({
    super.key,
    required this.followers,
    required this.following,
    this.userId,
    this.name,
  });

  final int followers;
  final int following;

  /// Si fourni, toucher un compteur ouvre la liste des abonnés / abonnements.
  final String? userId;
  final String? name;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    Widget stat(int n, String label, int tab) {
      final content = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Column(
          children: [
            Text('$n', style: text.titleLarge),
            Text(
              label,
              style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      );
      final id = userId;
      if (id == null) return content;
      return InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) =>
                FollowListPage(userId: id, name: name, initialTab: tab),
          ),
        ),
        child: content,
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        stat(followers, followers > 1 ? 'abonnés' : 'abonné', 0),
        Container(
          width: 1,
          height: 28,
          margin: const EdgeInsets.symmetric(horizontal: 16),
          color: scheme.outlineVariant,
        ),
        stat(following, following > 1 ? 'abonnements' : 'abonnement', 1),
      ],
    );
  }
}

/// Charge les compteurs d'un membre et si je le suis.
Future<({int followers, int following, bool iFollow})> loadFollowInfo(
  String userId,
) async {
  final me = _db.auth.currentUser!.id;
  final results = await Future.wait([
    _db
        .from('follows')
        .select('follower_id')
        .eq('followed_id', userId)
        .count(CountOption.exact),
    _db
        .from('follows')
        .select('followed_id')
        .eq('follower_id', userId)
        .count(CountOption.exact),
  ]);
  final followers = results[0];
  return (
    followers: followers.count,
    following: results[1].count,
    iFollow: followers.data.any((f) => f['follower_id'] == me),
  );
}

/// Bouton « Suivre » / « Abonné ». Mise à jour immédiate, annulée si le serveur refuse.
class FollowButton extends StatefulWidget {
  const FollowButton({
    super.key,
    required this.userId,
    required this.following,
    this.onChanged,
    this.compact = false,
  });

  final String userId;
  final bool following;
  final ValueChanged<bool>? onChanged;

  /// Petit bouton pour les listes.
  final bool compact;

  @override
  State<FollowButton> createState() => _FollowButtonState();
}

class _FollowButtonState extends State<FollowButton> {
  late bool _following = widget.following;
  bool _busy = false;

  @override
  void didUpdateWidget(FollowButton old) {
    super.didUpdateWidget(old);
    if (!_busy && old.following != widget.following) {
      _following = widget.following;
    }
  }

  Future<void> _toggle() async {
    final me = _db.auth.currentUser!.id;
    final was = _following;
    setState(() {
      _busy = true;
      _following = !was;
    });
    widget.onChanged?.call(!was);
    try {
      if (was) {
        await _db
            .from('follows')
            .delete()
            .eq('follower_id', me)
            .eq('followed_id', widget.userId);
      } else {
        await _db.from('follows').insert({
          'follower_id': me,
          'followed_id': widget.userId,
        });
      }
    } catch (_) {
      if (mounted) setState(() => _following = was);
      widget.onChanged?.call(was);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.compact) {
      // Taille fixe : le thème rend les boutons pleine largeur par défaut.
      const size = Size(104, 38);
      const pad = EdgeInsets.symmetric(horizontal: 12);
      return SizedBox(
        width: 104,
        height: 38,
        child: _following
            ? OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: size,
                  maximumSize: size,
                  padding: pad,
                ),
                onPressed: _busy ? null : _toggle,
                child: const Text('Abonné'),
              )
            : FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: Brand.violet,
                  foregroundColor: Colors.white,
                  minimumSize: size,
                  maximumSize: size,
                  padding: pad,
                ),
                onPressed: _busy ? null : _toggle,
                child: const Text('Suivre'),
              ),
      );
    }
    if (_following) {
      return OutlinedButton.icon(
        onPressed: _busy ? null : _toggle,
        icon: const Icon(Icons.check_rounded, size: 18),
        label: const Text('Abonné'),
      );
    }
    return GradientButton(
      label: 'Suivre',
      icon: Icons.person_add_alt_1_rounded,
      onPressed: _busy ? null : _toggle,
    );
  }
}

/// Liste des abonnés et des abonnements d'un membre (visible par tous les connectés).
class FollowListPage extends StatefulWidget {
  const FollowListPage({
    super.key,
    required this.userId,
    this.name,
    this.initialTab = 0,
  });

  final String userId;
  final String? name;
  final int initialTab;

  @override
  State<FollowListPage> createState() => _FollowListPageState();
}

class _FollowListPageState extends State<FollowListPage> {
  late final String _me = _db.auth.currentUser!.id;
  late Future<_FollowLists> _future = _load();

  Future<_FollowLists> _load() async {
    final r = await Future.wait<dynamic>([
      _db
          .from('follows')
          .select(
            'created_at, profile:profiles!follows_follower_id_fkey(id, display_name, avatar_path)',
          )
          .eq('followed_id', widget.userId)
          .order('created_at', ascending: false)
          .limit(500),
      _db
          .from('follows')
          .select(
            'created_at, profile:profiles!follows_followed_id_fkey(id, display_name, avatar_path)',
          )
          .eq('follower_id', widget.userId)
          .order('created_at', ascending: false)
          .limit(500),
      _db.from('follows').select('followed_id').eq('follower_id', _me),
      _db.from('blocks').select('blocked_id').eq('blocker_id', _me),
    ]);
    final blocked = {for (final b in r[3] as List) b['blocked_id'] as String};
    List<Map<String, dynamic>> people(List rows) => [
      for (final f in rows)
        if (f['profile'] != null && !blocked.contains(f['profile']['id']))
          f['profile'] as Map<String, dynamic>,
    ];
    return _FollowLists(
      followers: people(r[0] as List),
      following: people(r[1] as List),
      iFollow: {for (final f in r[2] as List) f['followed_id'] as String},
    );
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.name?.trim() ?? '';
    return DefaultTabController(
      length: 2,
      initialIndex: widget.initialTab,
      child: Scaffold(
        appBar: AppBar(
          title: Text(n.isEmpty ? 'Abonnements' : n),
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Abonnés'),
              Tab(text: 'Abonnements'),
            ],
          ),
        ),
        body: FutureBuilder<_FollowLists>(
          future: _future,
          builder: (context, snap) {
            if (snap.hasError) {
              return Center(
                child: TextButton.icon(
                  onPressed: () => setState(() => _future = _load()),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Impossible de charger. Réessayer'),
                ),
              );
            }
            final d = snap.data;
            if (d == null) {
              return const Center(child: CircularProgressIndicator());
            }
            return TabBarView(
              children: [
                _list(d.followers, d.iFollow, 'Aucun abonné pour l\'instant.'),
                _list(
                  d.following,
                  d.iFollow,
                  'Aucun abonnement pour l\'instant.',
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _list(
    List<Map<String, dynamic>> people,
    Set<String> iFollow,
    String empty,
  ) {
    if (people.isEmpty) {
      return Center(
        child: Text(
          empty,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: people.length,
      itemBuilder: (context, i) {
        final p = people[i];
        final id = p['id'] as String;
        final dn = (p['display_name'] as String?)?.trim() ?? '';
        final isMe = id == _me;
        return ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          leading: Avatar(
            path: p['avatar_path'] as String?,
            radius: 22,
            userId: id,
          ),
          title: Text(
            isMe ? 'Toi' : (dn.isEmpty ? 'Membre' : dn),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          trailing: isMe
              ? null
              : FollowButton(
                  userId: id,
                  following: iFollow.contains(id),
                  compact: true,
                  onChanged: (f) => f ? iFollow.add(id) : iFollow.remove(id),
                ),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => isMe ? const ProfilePage() : UserPage(userId: id),
            ),
          ),
        );
      },
    );
  }
}

class _FollowLists {
  _FollowLists({
    required this.followers,
    required this.following,
    required this.iFollow,
  });

  final List<Map<String, dynamic>> followers;
  final List<Map<String, dynamic>> following;
  final Set<String> iFollow;
}
