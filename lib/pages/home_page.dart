import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/presence.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/social.dart';
import '../widgets/ui.dart';
import 'activity_page.dart';
import 'create_activity_page.dart';
import 'messages_page.dart';
import 'notifications_page.dart';
import 'profile_page.dart';
import 'search_people_page.dart';
import 'stories.dart';

enum _When { all, today, tomorrow, weekend }

/// Accueil : activités à venir, recherche et filtres par date.
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _db = Supabase.instance.client;
  final _search = TextEditingController();
  late Future<List<Map<String, dynamic>>> _future = _fetch();
  Map<String, dynamic>? _me;
  _When _when = _When.all;
  Set<String> _liked = {}; // activités que j'aime
  Set<String> _following = {}; // membres que je suis
  bool _onlyFollowing = false;
  int _storiesVersion = 0; // change pour recharger le bandeau des stories

  RealtimeChannel? _dmAlerts;

  @override
  void initState() {
    super.initState();
    _loadMe();
    // Alerte à l'écran quand un message privé arrive
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _dmAlerts = listenForDirectMessages(context);
      OnlineUsers.start();
    });
  }

  @override
  void dispose() {
    if (_dmAlerts != null) _db.removeChannel(_dmAlerts!);
    OnlineUsers.stop();
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadMe() async {
    try {
      final p = await _db
          .from('profiles')
          .select('display_name, avatar_path')
          .eq('id', _db.auth.currentUser!.id)
          .maybeSingle();
      if (mounted) setState(() => _me = p);
    } catch (_) {}
  }

  /// Activités à venir, sans celles des membres que j'ai bloqués.
  Future<List<Map<String, dynamic>>> _fetch() async {
    final results = await Future.wait([
      _db
          .from('activities')
          .select(
            'id, host_id, title, place_name, city, starts_at, photo_path, max_participants, '
            'host:profiles!activities_host_id_fkey(display_name, avatar_path), '
            'participants(count), activity_likes(count), activity_comments(count)',
          )
          .gte('starts_at', DateTime.now().toUtc().toIso8601String())
          .order('starts_at')
          .limit(50),
      _db
          .from('blocks')
          .select('blocked_id')
          .eq('blocker_id', _db.auth.currentUser!.id),
      _db
          .from('activity_likes')
          .select('activity_id')
          .eq('user_id', _db.auth.currentUser!.id),
      _db
          .from('follows')
          .select('followed_id')
          .eq('follower_id', _db.auth.currentUser!.id),
    ]);
    _following = {for (final f in results[3]) f['followed_id'] as String};
    final blocked = {for (final b in results[1]) b['blocked_id'] as String};
    _liked = {for (final l in results[2]) l['activity_id'] as String};
    return results[0].where((a) => !blocked.contains(a['host_id'])).toList();
  }

  Future<void> _refresh() async {
    final f = _fetch();
    setState(() {
      _future = f;
      _storiesVersion++;
    });
    _loadMe();
    await f;
  }

  Future<void> _open(Widget page) async {
    final changed = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => page));
    if (!mounted) return;
    if (changed == true) _refresh();
    if (page is ProfilePage) _loadMe();
  }

  bool _matches(Map<String, dynamic> a) {
    if (_onlyFollowing && !_following.contains(a['host_id'])) return false;
    final q = _search.text.trim().toLowerCase();
    if (q.isNotEmpty &&
        !'${a['title']} ${a['city']} ${a['place_name']}'.toLowerCase().contains(
          q,
        )) {
      return false;
    }
    final d = DateTime.parse(a['starts_at'] as String).toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final diff = day.difference(today).inDays;
    return switch (_when) {
      _When.all => true,
      _When.today => diff == 0,
      _When.tomorrow => diff == 1,
      // Le samedi et le dimanche qui viennent (le dimanche : samedi = hier)
      _When.weekend => () {
        final saturday = today.add(
          Duration(days: now.weekday == DateTime.sunday ? -1 : 6 - now.weekday),
        );
        final d = day.difference(saturday).inDays;
        return d == 0 || d == 1;
      }(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final name = (_me?['display_name'] as String?)?.trim() ?? '';

    return Scaffold(
      floatingActionButton: _CreateButton(
        onPressed: () => _open(const CreateActivityPage()),
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        edgeOffset: 120,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            // En-tête
            SliverSafeArea(
              bottom: false,
              sliver: SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                sliver: SliverToBoxAdapter(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name.isEmpty ? 'Salut 👋' : 'Salut $name 👋',
                              style: text.titleMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            ShaderMask(
                              shaderCallback: (r) =>
                                  Brand.gradient.createShader(r),
                              child: Text(
                                'On fait quoi\naujourd\'hui ?',
                                style: text.headlineMedium?.copyWith(
                                  color: Colors.white,
                                  height: 1.1,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      HeaderIconButton(
                        icon: Icons.person_search_rounded,
                        count: 0,
                        tooltip: 'Retrouver des amis',
                        onPressed: () => _open(const SearchPeoplePage()),
                      ),
                      const SizedBox(width: 2),
                      const InboxButton(),
                      const SizedBox(width: 2),
                      NotificationBell(onReturn: _refresh),
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: () => _open(const ProfilePage()),
                        child: Container(
                          padding: const EdgeInsets.all(2.5),
                          decoration: const BoxDecoration(
                            gradient: Brand.gradient,
                            shape: BoxShape.circle,
                          ),
                          child: Container(
                            padding: const EdgeInsets.all(2),
                            decoration: BoxDecoration(
                              color: scheme.surface,
                              shape: BoxShape.circle,
                            ),
                            child: Avatar(
                              path: _me?['avatar_path'] as String?,
                              radius: 22,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // Stories
            SliverPadding(
              padding: const EdgeInsets.only(top: 16),
              sliver: SliverToBoxAdapter(
                child: StoriesBar(
                  key: ValueKey(_storiesVersion),
                  myAvatar: _me?['avatar_path'] as String?,
                ),
              ),
            ),
            // Recherche + filtres
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 4),
              sliver: SliverToBoxAdapter(
                child: TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Rechercher une activité, une ville…',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Effacer',
                            icon: const Icon(Icons.close),
                            onPressed: () => setState(_search.clear),
                          ),
                  ),
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 56,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 10,
                  ),
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _FilterChip(
                        label: 'Abonnements',
                        selected: _onlyFollowing,
                        onTap: () =>
                            setState(() => _onlyFollowing = !_onlyFollowing),
                      ),
                    ),
                    for (final (w, label) in [
                      (_When.all, 'Tout'),
                      (_When.today, 'Aujourd\'hui'),
                      (_When.tomorrow, 'Demain'),
                      (_When.weekend, 'Ce week-end'),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: _FilterChip(
                          label: label,
                          selected: _when == w,
                          onTap: () => setState(() => _when = w),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            // Liste
            FutureBuilder<List<Map<String, dynamic>>>(
              future: _future,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                if (snap.hasError) {
                  return SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: EmptyState(
                        icon: Icons.wifi_off_rounded,
                        title: 'Oups, pas de connexion',
                        message: 'Impossible de charger les activités.',
                        action: OutlinedButton(
                          onPressed: _refresh,
                          child: const Text('Réessayer'),
                        ),
                      ),
                    ),
                  );
                }
                final all = snap.data ?? [];
                final rows = all.where(_matches).toList();
                if (rows.isEmpty) {
                  return SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: all.isEmpty
                          ? const EmptyState(
                              icon: Icons.celebration_outlined,
                              title: 'Rien de prévu pour l\'instant',
                              message:
                                  'Lance la première activité et invite du monde !',
                            )
                          : _onlyFollowing && _following.isEmpty
                          ? const EmptyState(
                              icon: Icons.person_add_alt_1_rounded,
                              title: 'Tu ne suis personne',
                              message:
                                  'Ouvre le profil d\'un membre et touche « Suivre » pour voir ses activités ici.',
                            )
                          : const EmptyState(
                              icon: Icons.search_off_rounded,
                              title: 'Aucun résultat',
                              message:
                                  'Essaie un autre mot ou une autre période.',
                            ),
                    ),
                  );
                }
                return SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 110),
                  sliver: SliverList.separated(
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 18),
                    itemBuilder: (context, i) => _ActivityCard(
                      key: ValueKey(rows[i]['id']),
                      activity: rows[i],
                      liked: _liked.contains(rows[i]['id']),
                      onLikeChanged: (liked) => liked
                          ? _liked.add(rows[i]['id'] as String)
                          : _liked.remove(rows[i]['id']),
                      onTap: () => _open(
                        ActivityPage(activityId: rows[i]['id'] as String),
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          gradient: selected ? Brand.gradient : null,
          color: selected ? null : scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(100),
          border: selected ? null : Border.all(color: scheme.outlineVariant),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : scheme.onSurface,
          ),
        ),
      ),
    );
  }
}

class _ActivityCard extends StatelessWidget {
  const _ActivityCard({
    super.key,
    required this.activity,
    required this.liked,
    required this.onLikeChanged,
    required this.onTap,
  });

  final Map<String, dynamic> activity;
  final bool liked;
  final ValueChanged<bool> onLikeChanged;
  final VoidCallback onTap;

  /// Lit un compteur renvoyé par Supabase sous la forme [{count: n}].
  static int _count(dynamic v) =>
      (v is List && v.isNotEmpty ? v.first['count'] as int? : null) ?? 0;

  @override
  Widget build(BuildContext context) {
    final a = activity;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final when = DateTime.parse(a['starts_at'] as String).toLocal();
    final max = a['max_participants'] as int?;
    final counts = a['participants'] as List?;
    final going =
        ((counts != null && counts.isNotEmpty ? counts.first['count'] : 0)
            as int) +
        1; // +1 = l'organisateur
    final hostName = (a['host']?['display_name'] as String?)?.trim() ?? '';
    final full = max != null && going >= max;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Hero(
                    tag: 'cover-${a['id']}',
                    child: ActivityCover(
                      id: a['id'] as String,
                      title: a['title'] as String,
                      photoPath: a['photo_path'] as String?,
                    ),
                  ),
                  // Voile sombre en haut pour la lisibilité des pastilles
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.center,
                        colors: [Color(0x55000000), Color(0x00000000)],
                      ),
                    ),
                  ),
                  Positioned(left: 12, top: 12, child: _DateBadge(when: when)),
                  Positioned(
                    right: 12,
                    top: 12,
                    child: InfoPill(
                      icon: Icons.group_rounded,
                      label: full
                          ? 'Complet'
                          : max == null
                          ? '$going inscrit${going > 1 ? 's' : ''}'
                          : '$going/$max',
                      onDark: true,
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
                  Text(
                    a['title'] as String,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(
                        Icons.place_outlined,
                        size: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          '${a['place_name']} · ${a['city']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Avatar(
                        path: a['host']?['avatar_path'] as String?,
                        radius: 12,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          hostName.isEmpty
                              ? 'Organisé par un membre'
                              : 'Organisé par $hostName',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodySmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Divider(color: scheme.outlineVariant),
                  const SizedBox(height: 4),
                  // J'aime · Commentaires · Partager
                  Row(
                    children: [
                      LikeButton(
                        activityId: a['id'] as String,
                        liked: liked,
                        count: _count(a['activity_likes']),
                        compact: true,
                        onChanged: (l, n) {
                          onLikeChanged(l);
                          a['activity_likes'] = [
                            {'count': n},
                          ];
                        },
                      ),
                      SocialAction(
                        tooltip: 'Commentaires',
                        compact: true,
                        icon: const Icon(Icons.mode_comment_outlined),
                        label: '${_count(a['activity_comments'])}',
                        onTap: onTap,
                      ),
                      const Spacer(),
                      Builder(
                        builder: (btnContext) => SocialAction(
                          tooltip: 'Partager',
                          compact: true,
                          icon: const Icon(Icons.ios_share_rounded),
                          onTap: () => shareActivity(btnContext, a),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DateBadge extends StatelessWidget {
  const _DateBadge({required this.when});

  final DateTime when;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(100),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.schedule_rounded, size: 14, color: Brand.violet),
          const SizedBox(width: 5),
          Text(
            formatWhen(when),
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1C1A27),
            ),
          ),
        ],
      ),
    );
  }
}

/// Bouton flottant « Créer » en dégradé.
class _CreateButton extends StatelessWidget {
  const _CreateButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: Brand.gradient,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Brand.violet.withValues(alpha: 0.4),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(20),
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 22, vertical: 16),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.add_rounded, color: Colors.white),
                SizedBox(width: 6),
                Text(
                  'Créer',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 16,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
