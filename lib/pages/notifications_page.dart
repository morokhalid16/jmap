import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/sounds.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/ui.dart';
import 'activity_page.dart';
import 'messages_page.dart';
import 'profile_page.dart';
import 'user_page.dart';

/// Cloche avec pastille du nombre de notifications non lues, mise à jour en temps réel.
class NotificationBell extends StatefulWidget {
  const NotificationBell({super.key, this.onReturn});

  /// Appelé au retour de la page des notifications (pour rafraîchir l'accueil).
  final VoidCallback? onReturn;

  @override
  State<NotificationBell> createState() => _NotificationBellState();
}

class _NotificationBellState extends State<NotificationBell> {
  StreamSubscription<List<Map<String, dynamic>>>? _sub;
  Set<Object>?
  _seenUnread; // null tant que le premier chargement n'est pas arrivé
  int _unread = 0;

  @override
  void initState() {
    super.initState();
    _sub = Supabase.instance.client
        .from('notifications')
        .stream(primaryKey: ['id'])
        .eq('user_id', Supabase.instance.client.auth.currentUser!.id)
        .order('created_at')
        .limit(100)
        .listen((rows) {
          final unread = {
            for (final n in rows)
              if (n['read_at'] == null) n['id'] as Object,
          };
          // Son seulement pour une notification arrivée pendant que l'app est ouverte
          final seen = _seenUnread;
          if (seen != null && unread.difference(seen).isNotEmpty) {
            Sounds.notification();
            // Bandeau en haut de l'écran pour un nouvel avis anonyme
            final fresh = rows.where(
              (n) => n['read_at'] == null && !seen.contains(n['id']),
            );
            if (fresh.any((n) => n['type'] == 'profile_note') && mounted) {
              final navigator = Navigator.of(context);
              showTopAlert(
                navigator,
                name: 'Nouvel avis anonyme',
                avatarPath: null,
                text: 'Quelqu\'un a donné son avis sur ton profil 💭',
                onTap: () => navigator.push(
                  MaterialPageRoute(builder: (_) => const ProfilePage()),
                ),
              );
            }
          }
          _seenUnread = unread;
          if (mounted) setState(() => _unread = unread.length);
        }, onError: (e) => debugPrint('Notifications : $e'));
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final unread = _unread;
    return HeaderIconButton(
      icon: Icons.notifications_rounded,
      count: unread,
      tooltip: unread == 0
          ? 'Notifications'
          : '$unread nouvelle(s) notification(s)',
      onPressed: () async {
        await Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => const NotificationsPage()));
        widget.onReturn?.call();
      },
    );
  }
}

/// Liste des notifications. Les marque comme lues à l'ouverture.
class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key});

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  final _db = Supabase.instance.client;
  late Future<List<Map<String, dynamic>>> _future = _load();

  String get _me => _db.auth.currentUser!.id;

  Future<List<Map<String, dynamic>>> _load() async {
    final rows = await _db
        .from('notifications')
        .select(
          'id, type, read_at, created_at, activity_id, actor_id, '
          'actor:profiles!notifications_actor_id_fkey(display_name, avatar_path), '
          'activity:activities(title), '
          'comment:activity_comments(body)',
        )
        .eq('user_id', _me)
        .order('created_at', ascending: false)
        .limit(100);
    // Marque tout comme lu (la pastille de la cloche disparaît).
    if (rows.any((n) => n['read_at'] == null)) {
      _db
          .from('notifications')
          .update({'read_at': DateTime.now().toUtc().toIso8601String()})
          .eq('user_id', _me)
          .isFilter('read_at', null)
          .then((_) {}, onError: (_) {});
    }
    return rows;
  }

  Future<void> _refresh() async {
    final f = _load();
    setState(() => _future = f);
    await f;
  }

  Future<void> _clearAll() async {
    try {
      await _db.from('notifications').delete().eq('user_id', _me);
      await _refresh();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          TextButton(onPressed: _clearAll, child: const Text('Tout effacer')),
          const SizedBox(width: 8),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(
              child: EmptyState(
                icon: Icons.wifi_off_rounded,
                title: 'Impossible de charger',
                action: OutlinedButton(
                  onPressed: _refresh,
                  child: const Text('Réessayer'),
                ),
              ),
            );
          }
          final rows = snap.data!;
          if (rows.isEmpty) {
            return const Center(
              child: EmptyState(
                icon: Icons.notifications_none_rounded,
                title: 'Rien de neuf',
                message:
                    'Tu seras prévenu ici quand quelqu\'un aime, commente ou rejoint tes activités, ou commence à te suivre.',
              ),
            );
          }
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: rows.length,
              separatorBuilder: (_, _) => const SizedBox(height: 2),
              itemBuilder: (context, i) => _NotificationTile(
                n: rows[i],
                onTap: () async {
                  final n = rows[i];
                  // « X te suit » ouvre son profil, le reste ouvre l'activité.
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => n['type'] == 'profile_note'
                          ? const ProfilePage()
                          : n['activity_id'] == null
                          ? UserPage(userId: n['actor_id'] as String)
                          : ActivityPage(
                              activityId: n['activity_id'] as String,
                            ),
                    ),
                  );
                },
              ),
            ),
          );
        },
      ),
    );
  }
}

class _NotificationTile extends StatelessWidget {
  const _NotificationTile({required this.n, required this.onTap});

  final Map<String, dynamic> n;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final unread = n['read_at'] == null;
    final actor = (n['actor']?['display_name'] as String?)?.trim();
    final anonymous = n['type'] == 'profile_note';
    final who = anonymous
        ? 'Quelqu\'un'
        : (actor == null || actor.isEmpty)
        ? 'Un membre'
        : actor;
    final title = n['activity']?['title'] as String? ?? 'ton activité';
    final rawComment = n['comment']?['body'] as String?;
    final comment = rawComment == null
        ? null
        : (rawComment.isEmpty ? '🎤 Commentaire vocal' : rawComment);
    final (IconData icon, Color color, String action) = switch (n['type']) {
      'like' => (Icons.favorite_rounded, Brand.pink, 'a aimé'),
      'comment' => (Icons.mode_comment_rounded, Brand.violet, 'a commenté'),
      'follow' => (Icons.person_add_rounded, Brand.orange, 'te suit'),
      'mention' => (
        Icons.alternate_email_rounded,
        Brand.violet,
        n['comment_id'] == null
            ? 't\'a identifié dans'
            : 't\'a identifié dans un commentaire sur',
      ),
      'profile_note' => (
        Icons.visibility_off_rounded,
        const Color(0xFF6C5CE7),
        'a laissé un avis anonyme sur ton profil',
      ),
      'new_activity' => (
        Icons.auto_awesome_rounded,
        const Color(0xFF0984E3),
        'a publié',
      ),
      _ => (
        Icons.person_add_alt_1_rounded,
        const Color(0xFF00B894),
        'a rejoint',
      ),
    };

    return Material(
      color: unread
          ? scheme.primary.withValues(alpha: 0.06)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Photo de l'auteur avec la petite icône de l'action
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Avatar(
                    path: n['actor']?['avatar_path'] as String?,
                    radius: 24,
                  ),
                  Positioned(
                    right: -4,
                    bottom: -4,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                        border: Border.all(color: scheme.surface, width: 2),
                      ),
                      child: Icon(icon, size: 12, color: Colors.white),
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(
                      TextSpan(
                        style: text.bodyMedium,
                        children: [
                          TextSpan(
                            text: who,
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          TextSpan(text: ' $action'),
                          if (n['type'] != 'follow' && !anonymous)
                            TextSpan(
                              text: ' « $title »',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (comment != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        comment,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      timeAgo(
                        DateTime.parse(n['created_at'] as String).toLocal(),
                      ),
                      style: text.labelSmall?.copyWith(
                        color: unread
                            ? scheme.primary
                            : scheme.onSurfaceVariant,
                        fontWeight: unread ? FontWeight.w700 : null,
                      ),
                    ),
                  ],
                ),
              ),
              if (unread)
                Container(
                  margin: const EdgeInsets.only(top: 6, left: 8),
                  width: 10,
                  height: 10,
                  decoration: const BoxDecoration(
                    color: Brand.pink,
                    shape: BoxShape.circle,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
