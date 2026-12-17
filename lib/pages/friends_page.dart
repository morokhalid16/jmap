import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/photos.dart';
import '../services/presence.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/follow.dart';
import '../widgets/ui.dart';
import 'search_people_page.dart';
import 'user_page.dart';

/// Onglet « Amis » : recherche, suggestions de la communauté, abonnés et abonnements.
class FriendsPage extends StatefulWidget {
  const FriendsPage({super.key});

  @override
  State<FriendsPage> createState() => _FriendsPageState();
}

class _Suggestion {
  _Suggestion(this.profile, this.reason, this.icon, this.score);
  final Map<String, dynamic> profile;
  String reason;
  IconData icon;
  int score;
}

class _FriendsData {
  _FriendsData({
    required this.suggestions,
    required this.followers,
    required this.following,
    required this.iFollow,
  });
  final List<_Suggestion> suggestions;
  final List<Map<String, dynamic>> followers;
  final List<Map<String, dynamic>> following;
  final Set<String> iFollow;
}

class _FriendsPageState extends State<FriendsPage> {
  final _db = Supabase.instance.client;
  late final String _me = _db.auth.currentUser!.id;
  late Future<_FriendsData> _future = _load();
  int _tab = 0; // 0 = abonnés, 1 = abonnements

  static const _fields =
      'id, display_name, username, city, avatar_path, interests';

  Future<_FriendsData> _load() async {
    final r = await Future.wait<dynamic>([
      _db
          .from('follows')
          .select('profile:profiles!follows_follower_id_fkey($_fields)')
          .eq('followed_id', _me)
          .order('created_at', ascending: false)
          .limit(500),
      _db
          .from('follows')
          .select('profile:profiles!follows_followed_id_fkey($_fields)')
          .eq('follower_id', _me)
          .order('created_at', ascending: false)
          .limit(500),
      _db.from('blocks').select('blocked_id').eq('blocker_id', _me),
      _db.from('participants').select('activity_id').eq('user_id', _me),
      _db.from('activities').select('id').eq('host_id', _me),
      _db
          .from('profiles')
          .select(_fields)
          .neq('id', _me)
          .order('created_at', ascending: false)
          .limit(40),
      _db.from('profiles').select('city').eq('id', _me).maybeSingle(),
    ]);
    final myCity = ((r[6] as Map?)?['city'] as String? ?? '').trim();
    final blocked = {for (final b in r[2] as List) b['blocked_id'] as String};
    List<Map<String, dynamic>> people(List rows) => [
      for (final f in rows)
        if (f['profile'] != null && !blocked.contains(f['profile']['id']))
          f['profile'] as Map<String, dynamic>,
    ];
    final followers = people(r[0] as List);
    final following = people(r[1] as List);
    final iFollow = {for (final p in following) p['id'] as String};

    // --- Suggestions : membres que je ne suis pas encore, avec une raison ---
    final sugg = <String, _Suggestion>{};
    void add(Map<String, dynamic> p, String reason, IconData icon, int score) {
      final id = p['id'] as String;
      if (id == _me || iFollow.contains(id) || blocked.contains(id)) return;
      final s = sugg[id];
      if (s == null) {
        sugg[id] = _Suggestion(p, reason, icon, score);
      } else {
        s.score += score;
        if (score > 2) {
          s.reason = reason;
          s.icon = icon;
        }
      }
    }

    // 1. Ils me suivent, je ne les suis pas encore
    for (final p in followers) {
      add(p, 'Te suit', Icons.favorite_rounded, 10);
    }

    // 2. Suivis par les membres que je suis (amis d'amis)
    if (iFollow.isNotEmpty) {
      try {
        final fof = await _db
            .from('follows')
            .select(
              'follower_id, profile:profiles!follows_followed_id_fkey($_fields)',
            )
            .inFilter('follower_id', iFollow.toList())
            .limit(300);
        final names = {
          for (final p in following)
            p['id'] as String: (p['display_name'] as String?)?.trim() ?? '',
        };
        for (final f in fof) {
          final p = f['profile'] as Map<String, dynamic>?;
          if (p == null) continue;
          final via = names[f['follower_id']] ?? '';
          add(
            p,
            via.isEmpty ? 'Ami d\'un ami' : 'Suivi par $via',
            Icons.people_alt_rounded,
            4,
          );
        }
      } catch (e) {
        debugPrint('Suggestions (amis d\'amis) : $e');
      }
    }

    // 3. Ont participé aux mêmes activités que moi
    final myActivities = {
      for (final p in r[3] as List) p['activity_id'] as String,
      for (final a in r[4] as List) a['id'] as String,
    };
    if (myActivities.isNotEmpty) {
      try {
        final co = await _db
            .from('participants')
            .select('profile:profiles!participants_user_id_fkey($_fields)')
            .inFilter('activity_id', myActivities.toList())
            .limit(300);
        for (final c in co) {
          final p = c['profile'] as Map<String, dynamic>?;
          if (p != null) {
            add(p, 'Même activité que toi', Icons.event_available_rounded, 3);
          }
        }
      } catch (e) {
        debugPrint('Suggestions (activités) : $e');
      }
    }

    // 4. Nouveaux membres de la communauté
    for (final p in r[5] as List) {
      add(
        p as Map<String, dynamic>,
        'Nouveau sur JMAP',
        Icons.waving_hand_rounded,
        1,
      );
    }

    // 5. Habitent dans la même ville
    if (myCity.isNotEmpty) {
      try {
        final same = await _db
            .from('profiles')
            .select(_fields)
            .ilike('city', myCity)
            .neq('id', _me)
            .limit(40);
        for (final p in same) {
          add(p, 'Habite aussi à $myCity', Icons.home_rounded, 3);
        }
      } catch (e) {
        debugPrint('Suggestions (ville) : $e');
      }
    }

    final suggestions = sugg.values.toList()
      ..sort((a, b) => b.score.compareTo(a.score));
    return _FriendsData(
      suggestions: suggestions.take(20).toList(),
      followers: followers,
      following: following,
      iFollow: iFollow,
    );
  }

  Future<void> _refresh() async {
    final f = _load();
    setState(() => _future = f);
    await f;
  }

  void _openUser(String id) => Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => UserPage(userId: id)));

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _refresh,
          child: FutureBuilder<_FriendsData>(
            future: _future,
            builder: (context, snap) {
              final d = snap.data;
              return ListView(
                padding: const EdgeInsets.only(bottom: 24),
                children: [
                  // En-tête centré
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
                    child: Column(
                      children: [
                        Text(
                          'Communauté',
                          style: text.headlineSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Rencontre d\'autres personnes',
                          style: text.bodyLarge?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  // Fausse barre de recherche : ouvre la recherche
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                    child: Material(
                      color: scheme.surfaceContainer,
                      shape: const StadiumBorder(),
                      child: InkWell(
                        customBorder: const StadiumBorder(),
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const SearchPeoplePage(),
                            ),
                          );
                          _refresh();
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 15,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.search_rounded,
                                color: scheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 10),
                              Text(
                                'Rechercher des personnes…',
                                style: text.bodyLarge?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (snap.hasError)
                    Padding(
                      padding: const EdgeInsets.all(32),
                      child: EmptyState(
                        icon: Icons.wifi_off_rounded,
                        title: 'Oups',
                        message: 'Impossible de charger la communauté.',
                        action: OutlinedButton(
                          onPressed: _refresh,
                          child: const Text('Réessayer'),
                        ),
                      ),
                    )
                  else if (d == null)
                    const Padding(
                      padding: EdgeInsets.all(48),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else ...[
                    _sectionTitle(
                      text,
                      Icons.people_alt_rounded,
                      'Suggestions',
                    ),
                    if (d.suggestions.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Text(
                          'Pas de suggestion pour l\'instant. Invite tes amis à rejoindre JMAP !',
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      )
                    else
                      SizedBox(
                        height: 440,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          itemCount: d.suggestions.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 14),
                          itemBuilder: (context, i) => _SuggestionCard(
                            s: d.suggestions[i],
                            onTap: () => _openUser(
                              d.suggestions[i].profile['id'] as String,
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: 12),
                    _sectionTitle(text, Icons.favorite_rounded, 'Tes amis'),
                    _friendsTabs(scheme, d),
                    ..._friendsList(scheme, d),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _sectionTitle(TextTheme text, IconData icon, String label) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
    child: Row(
      children: [
        Icon(icon, size: 24),
        const SizedBox(width: 10),
        Text(label, style: text.titleLarge),
      ],
    ),
  );

  Widget _friendsTabs(ColorScheme scheme, _FriendsData d) {
    Widget tab(int i, String label, int n) {
      final selected = _tab == i;
      return Expanded(
        child: GestureDetector(
          onTap: () => setState(() => _tab = i),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(vertical: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? scheme.surfaceContainerLow : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '$label · $n',
              style: TextStyle(
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: scheme.surfaceContainer,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            tab(0, 'Abonnés', d.followers.length),
            tab(1, 'Abonnements', d.following.length),
          ],
        ),
      ),
    );
  }

  List<Widget> _friendsList(ColorScheme scheme, _FriendsData d) {
    final people = _tab == 0 ? d.followers : d.following;
    if (people.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: Text(
            _tab == 0
                ? 'Personne ne te suit encore. Partage ton @identifiant (dans ton profil) !'
                : 'Tu ne suis personne pour l\'instant. Regarde les suggestions ci-dessus.',
            textAlign: TextAlign.center,
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
        ),
      ];
    }
    return [
      for (final p in people)
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          leading: Avatar(
            path: p['avatar_path'] as String?,
            radius: 24,
            userId: p['id'] as String,
          ),
          title: Text(
            _name(p),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          subtitle: Text(
            [
              if (p['username'] != null) '@${p['username']}',
              if (((p['city'] as String?) ?? '').trim().isNotEmpty)
                (p['city'] as String).trim(),
            ].join(' · '),
          ),
          trailing: FollowButton(
            userId: p['id'] as String,
            following: d.iFollow.contains(p['id']),
            compact: true,
            onChanged: (f) => f
                ? d.iFollow.add(p['id'] as String)
                : d.iFollow.remove(p['id']),
          ),
          onTap: () => _openUser(p['id'] as String),
        ),
    ];
  }
}

String _name(Map<String, dynamic> p) {
  final n = (p['display_name'] as String?)?.trim() ?? '';
  return n.isEmpty ? 'Membre' : n;
}

/// Grande carte de suggestion : photo, identifiant, raison, centres d'intérêt, Suivre.
class _SuggestionCard extends StatelessWidget {
  const _SuggestionCard({required this.s, required this.onTap});

  final _Suggestion s;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final p = s.profile;
    final id = p['id'] as String;
    final avatar = p['avatar_path'] as String?;
    final username = p['username'] as String?;
    final interests = List<String>.from(p['interests'] as List? ?? const []);
    final city = ((p['city'] as String?) ?? '').trim();

    return SizedBox(
      width: 260,
      child: Material(
        color: scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Photo en grand (ou initiale sur fond coloré)
              SizedBox(
                height: 220,
                width: double.infinity,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    avatar != null
                        ? Image.network(
                            photoUrl(avatar),
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => _initial(p, id),
                          )
                        : _initial(p, id),
                    // Pastille « En ligne » si le membre est connecté
                    Positioned(
                      left: 12,
                      top: 12,
                      child: ValueListenableBuilder<Set<String>>(
                        valueListenable: OnlineUsers.ids,
                        builder: (context, online, _) => online.contains(id)
                            ? Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.94),
                                  borderRadius: BorderRadius.circular(100),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    CircleAvatar(
                                      radius: 4,
                                      backgroundColor: Color(0xFF22C55E),
                                    ),
                                    SizedBox(width: 6),
                                    Text(
                                      'En ligne',
                                      style: TextStyle(
                                        color: Color(0xFF1D1D1F),
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: username ?? _name(p),
                            style: text.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                              fontSize: 18,
                            ),
                          ),
                          if (username != null)
                            TextSpan(
                              text: '  ${_name(p)}',
                              style: text.bodyMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (city.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Icon(
                            Icons.place_outlined,
                            size: 16,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              city,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: scheme.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Icon(s.icon, size: 16, color: scheme.onSurfaceVariant),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            s.reason,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 30,
                      child: interests.isEmpty
                          ? const SizedBox.shrink()
                          : ListView(
                              scrollDirection: Axis.horizontal,
                              children: [
                                for (final i in interests.take(3))
                                  Container(
                                    margin: const EdgeInsets.only(right: 6),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      color: scheme.surfaceContainer,
                                      borderRadius: BorderRadius.circular(100),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          activityIcon(i),
                                          size: 14,
                                          color: scheme.onSurfaceVariant,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          i,
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FollowButton(userId: id, following: false),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _initial(Map<String, dynamic> p, String id) {
    final n = _name(p);
    return DecoratedBox(
      decoration: BoxDecoration(gradient: Brand.coverFor(id)),
      child: Center(
        child: Text(
          n.characters.first.toUpperCase(),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 72,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }
}
