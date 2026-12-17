import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/social.dart';
import '../widgets/ui.dart';
import 'activity_page.dart';
import 'create_activity_page.dart';
import 'stories.dart';

enum _When { all, today, tomorrow, weekend }

enum _Tab { all, joined, following, mine }

/// Onglet « Activités » : en-tête, stories, puis une feuille avec les
/// activités à venir groupées par jour.
class HomePage extends StatefulWidget {
  const HomePage({super.key, this.version = 0, this.onOpenTab});

  /// Change quand on revient sur l'onglet (recharge le profil affiché).
  final int version;

  /// Ouvre un autre onglet de la barre de navigation (4 = profil).
  final ValueChanged<int>? onOpenTab;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _db = Supabase.instance.client;
  late final String _uid = _db.auth.currentUser!.id;
  final _search = TextEditingController();
  late Future<List<Map<String, dynamic>>> _future = _fetch();
  Map<String, dynamic>? _me;
  _When _when = _When.all;
  _Tab _tab = _Tab.all;
  Set<String> _liked = {}; // activités que j'aime
  Set<String> _following = {}; // membres que je suis
  Set<String> _joined = {}; // activités où je participe
  int _storiesVersion = 0; // change pour recharger le bandeau des stories

  @override
  void initState() {
    super.initState();
    _loadMe();
  }

  @override
  void didUpdateWidget(HomePage old) {
    super.didUpdateWidget(old);
    if (old.version != widget.version) _loadMe();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadMe() async {
    try {
      final p = await _db
          .from('profiles')
          .select('display_name, username, avatar_path')
          .eq('id', _uid)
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
            'host:profiles!activities_host_id_fkey(display_name, username, avatar_path), '
            'participants(count), activity_likes(count)',
          )
          .gte('starts_at', DateTime.now().toUtc().toIso8601String())
          .order('starts_at')
          .limit(100),
      _db.from('blocks').select('blocked_id').eq('blocker_id', _uid),
      _db.from('activity_likes').select('activity_id').eq('user_id', _uid),
      _db.from('follows').select('followed_id').eq('follower_id', _uid),
      _db.from('participants').select('activity_id').eq('user_id', _uid),
    ]);
    _following = {for (final f in results[3]) f['followed_id'] as String};
    final blocked = {for (final b in results[1]) b['blocked_id'] as String};
    _liked = {for (final l in results[2]) l['activity_id'] as String};
    _joined = {for (final p in results[4]) p['activity_id'] as String};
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
  }

  bool get _filtered => _when != _When.all || _search.text.trim().isNotEmpty;

  bool _matches(Map<String, dynamic> a) {
    final ok = switch (_tab) {
      _Tab.all => true,
      _Tab.joined => _joined.contains(a['id']),
      _Tab.following => _following.contains(a['host_id']),
      _Tab.mine => a['host_id'] == _uid,
    };
    if (!ok) return false;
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

  /// Recherche et période, dans une feuille qui monte du bas.
  Future<void> _openFilters() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          void update(VoidCallback f) {
            setState(f);
            setSheet(() {});
          }

          return Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              0,
              20,
              24 + MediaQuery.of(ctx).viewInsets.bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Filtrer', style: Theme.of(ctx).textTheme.titleLarge),
                const SizedBox(height: 16),
                TextField(
                  controller: _search,
                  onChanged: (_) => update(() {}),
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => Navigator.pop(ctx),
                  decoration: InputDecoration(
                    hintText: 'Activité, ville, lieu…',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Effacer',
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () => update(_search.clear),
                          ),
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (w, label) in [
                      (_When.all, 'Toutes les dates'),
                      (_When.today, 'Aujourd\'hui'),
                      (_When.tomorrow, 'Demain'),
                      (_When.weekend, 'Ce week-end'),
                    ])
                      _Choice(
                        label: label,
                        selected: _when == w,
                        onTap: () => update(() => _when = w),
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    if (_filtered)
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => update(() {
                            _search.clear();
                            _when = _When.all;
                          }),
                          child: const Text('Réinitialiser'),
                        ),
                      ),
                    if (_filtered) const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('Voir les activités'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final sheet = scheme.surfaceContainerLow;
    final name = (_me?['display_name'] as String?)?.trim() ?? '';
    final username = _me?['username'] as String?;

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: _refresh,
        edgeOffset: 100,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            // En-tête : photo, identifiant, filtres, créer
            SliverSafeArea(
              bottom: false,
              sliver: SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
                sliver: SliverToBoxAdapter(
                  child: Row(
                    children: [
                      GestureDetector(
                        onTap: () => widget.onOpenTab?.call(5),
                        child: Avatar(
                          path: _me?['avatar_path'] as String?,
                          radius: 28,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              username ?? (name.isEmpty ? 'JMAP' : name),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            if (username != null && name.isNotEmpty)
                              Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: text.bodyLarge?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                      _CircleButton(
                        tooltip: 'Filtrer',
                        icon: Icons.tune_rounded,
                        dot: _filtered,
                        onPressed: _openFilters,
                      ),
                      const SizedBox(width: 10),
                      _CircleButton(
                        tooltip: 'Créer une activité',
                        icon: Icons.add_rounded,
                        primary: true,
                        onPressed: () => _open(const CreateActivityPage()),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // Stories
            SliverPadding(
              padding: const EdgeInsets.only(top: 14, bottom: 14),
              sliver: SliverToBoxAdapter(
                child: StoriesBar(
                  key: ValueKey(_storiesVersion),
                  myAvatar: _me?['avatar_path'] as String?,
                ),
              ),
            ),
            // Feuille arrondie : onglets + activités groupées par jour
            DecoratedSliver(
              decoration: BoxDecoration(
                color: sheet,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(36),
                ),
                boxShadow: dark
                    ? null
                    : [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.05),
                          blurRadius: 24,
                          offset: const Offset(0, -4),
                        ),
                      ],
              ),
              sliver: SliverMainAxisGroup(
                slivers: [
                  SliverToBoxAdapter(child: _tabs(scheme)),
                  _list(scheme, text),
                ],
              ),
            ),
            SliverFillRemaining(
              hasScrollBody: false,
              child: ColoredBox(color: sheet),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tabs(ColorScheme scheme) {
    return SizedBox(
      height: 76,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 10),
        children: [
          for (final (t, label) in [
            (_Tab.all, 'Tout'),
            (_Tab.joined, 'Participations'),
            (_Tab.following, 'Abonnements'),
            (_Tab.mine, 'Mes activités'),
          ])
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: GestureDetector(
                onTap: () => setState(() => _tab = t),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _tab == t
                        ? scheme.surfaceContainer
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: _tab == t ? FontWeight.w700 : FontWeight.w500,
                      color: _tab == t
                          ? scheme.onSurface
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _list(ColorScheme scheme, TextTheme text) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _future,
      builder: (context, snap) {
        Widget center(Widget child) => SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 48),
            child: Center(child: child),
          ),
        );
        if (snap.connectionState != ConnectionState.done) {
          return center(const CircularProgressIndicator());
        }
        if (snap.hasError) {
          return center(
            EmptyState(
              icon: Icons.wifi_off_rounded,
              title: 'Oups, pas de connexion',
              message: 'Impossible de charger les activités.',
              action: OutlinedButton(
                onPressed: _refresh,
                child: const Text('Réessayer'),
              ),
            ),
          );
        }
        final all = snap.data ?? [];
        final rows = all.where(_matches).toList();
        if (rows.isEmpty) {
          final (icon, title, message) = switch (_tab) {
            _ when _filtered => (
              Icons.search_off_rounded,
              'Aucun résultat',
              'Essaie un autre mot ou une autre période.',
            ),
            _Tab.joined => (
              Icons.event_available_rounded,
              'Aucune participation',
              'Rejoins une activité pour la retrouver ici.',
            ),
            _Tab.following when _following.isEmpty => (
              Icons.person_add_alt_1_rounded,
              'Tu ne suis personne',
              'Suis des membres pour voir leurs activités ici.',
            ),
            _Tab.following => (
              Icons.people_outline_rounded,
              'Rien de prévu',
              'Les membres que tu suis n\'ont pas d\'activité à venir.',
            ),
            _Tab.mine => (
              Icons.add_circle_outline_rounded,
              'Aucune activité créée',
              'Touche « + » en haut pour en lancer une.',
            ),
            _ => (
              Icons.celebration_outlined,
              'Rien de prévu pour l\'instant',
              'Lance la première activité et invite du monde !',
            ),
          };
          return center(EmptyState(icon: icon, title: title, message: message));
        }

        // Liste à plat : séparateur de jour, puis les activités de ce jour.
        final items = <Object>[];
        DateTime? lastDay;
        for (final a in rows) {
          final d = DateTime.parse(a['starts_at'] as String).toLocal();
          final day = DateTime(d.year, d.month, d.day);
          if (day != lastDay) {
            items.add(day);
            lastDay = day;
          }
          items.add(a);
        }
        return SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          sliver: SliverList.builder(
            itemCount: items.length,
            itemBuilder: (context, i) {
              final item = items[i];
              if (item is DateTime) return _DaySeparator(day: item);
              final a = item as Map<String, dynamic>;
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _ActivityCard(
                  key: ValueKey(a['id']),
                  activity: a,
                  liked: _liked.contains(a['id']),
                  onLikeChanged: (liked) => liked
                      ? _liked.add(a['id'] as String)
                      : _liked.remove(a['id']),
                  onTap: () =>
                      _open(ActivityPage(activityId: a['id'] as String)),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

/// Bouton rond de l'en-tête : blanc (filtres) ou couleur d'accent (créer).
class _CircleButton extends StatelessWidget {
  const _CircleButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.primary = false,
    this.dot = false,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onPressed;
  final bool primary;
  final bool dot;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Material(
            color: primary ? scheme.primary : scheme.surfaceContainerLow,
            shape: CircleBorder(
              side: primary
                  ? BorderSide.none
                  : BorderSide(color: scheme.outlineVariant),
            ),
            elevation: 0,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onPressed,
              child: SizedBox(
                width: 48,
                height: 48,
                child: Icon(
                  icon,
                  size: primary ? 28 : 24,
                  color: primary ? Colors.white : scheme.onSurface,
                ),
              ),
            ),
          ),
          if (dot)
            Positioned(
              right: 2,
              top: 2,
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: scheme.primary,
                  shape: BoxShape.circle,
                  border: Border.all(color: scheme.surface, width: 2),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Choix d'une période dans la feuille de filtres.
class _Choice extends StatelessWidget {
  const _Choice({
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
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? scheme.onSurface : scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(100),
          border: Border.all(
            color: selected ? scheme.onSurface : scheme.outlineVariant,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: selected ? scheme.surface : scheme.onSurface,
          ),
        ),
      ),
    );
  }
}

/// « ——  Vendredi 18 décembre  —— »
class _DaySeparator extends StatelessWidget {
  const _DaySeparator({required this.day});

  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final diff = day.difference(DateTime(now.year, now.month, now.day)).inDays;
    final raw = DateFormat('EEEE d MMMM', 'fr_FR').format(day);
    final label = diff == 0
        ? 'Aujourd\'hui'
        : diff == 1
        ? 'Demain'
        : raw[0].toUpperCase() + raw.substring(1);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 8, 16),
      child: Row(
        children: [
          Expanded(child: Divider(color: scheme.outlineVariant)),
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 12),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
            decoration: BoxDecoration(
              color: scheme.surfaceContainer,
              borderRadius: BorderRadius.circular(100),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(child: Divider(color: scheme.outlineVariant)),
        ],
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

  /// « 2j 6h », « 5h 20min », « 12 min »
  static String _countdown(DateTime when) {
    final d = when.difference(DateTime.now());
    if (d.isNegative) return 'En cours';
    if (d.inDays > 0) return '${d.inDays}j ${d.inHours % 24}h';
    if (d.inHours > 0) return '${d.inHours}h ${d.inMinutes % 60}min';
    return '${d.inMinutes.clamp(1, 59)} min';
  }

  @override
  Widget build(BuildContext context) {
    final a = activity;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final card = dark ? scheme.surfaceContainer : const Color(0xFFF7F7F9);
    final pill = dark ? scheme.surfaceContainerHighest : Colors.white;
    final when = DateTime.parse(a['starts_at'] as String).toLocal();
    final max = a['max_participants'] as int?;
    final going = _count(a['participants']) + 1; // +1 = l'organisateur
    final host = a['host'] as Map<String, dynamic>?;
    final hostLabel = host?['username'] != null
        ? '@${host!['username']}'
        : ((host?['display_name'] as String?)?.trim() ?? 'Membre');
    final full = max != null && going >= max;

    Widget chip(
      IconData icon,
      String label, {
      Color? color,
      bool flex = false,
    }) {
      final content = Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: pill,
          borderRadius: BorderRadius.circular(100),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: color ?? scheme.onSurfaceVariant),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                  color: color ?? scheme.onSurface,
                ),
              ),
            ),
          ],
        ),
      );
      return flex ? Flexible(child: content) : content;
    }

    return Material(
      color: card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(28),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Pastille ronde : photo, ou icône devinée d'après le titre
                  Hero(
                    tag: 'cover-${a['id']}',
                    child: Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: pill, width: 3),
                      ),
                      child: ClipOval(
                        child: ActivityCover(
                          id: a['id'] as String,
                          title: a['title'] as String,
                          photoPath: a['photo_path'] as String?,
                          iconSize: 28,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            a['title'] as String,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: text.titleLarge?.copyWith(fontSize: 19),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            hostLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.schedule_rounded,
                          size: 16,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _countdown(when),
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  chip(
                    Icons.access_time_rounded,
                    DateFormat('HH:mm').format(when),
                  ),
                  const SizedBox(width: 8),
                  chip(
                    Icons.group_outlined,
                    max == null ? '$going' : '$going/$max',
                    color: full ? Brand.orange : null,
                  ),
                  const SizedBox(width: 8),
                  chip(
                    Icons.place_outlined,
                    '${a['place_name']} · ${a['city']}',
                    color: null,
                    flex: true,
                  ),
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
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
