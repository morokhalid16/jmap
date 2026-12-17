import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/photos.dart';
import '../widgets/avatar.dart';
import '../widgets/comments.dart';
import '../widgets/report_dialog.dart';
import '../widgets/social.dart';
import '../widgets/ui.dart';
import 'chat_page.dart';
import 'create_activity_page.dart';
import 'user_page.dart';
import '../widgets/mentions.dart';
import '../widgets/send_to.dart';

/// Détail d'une activité : infos, participants, rejoindre / quitter / supprimer.
/// Renvoie `true` si quelque chose a changé (pour rafraîchir la liste).
class ActivityPage extends StatefulWidget {
  const ActivityPage({super.key, required this.activityId});

  final String activityId;

  @override
  State<ActivityPage> createState() => _ActivityPageState();
}

class _ActivityPageState extends State<ActivityPage> {
  final _db = Supabase.instance.client;
  Map<String, dynamic>? _activity;
  List<Map<String, dynamic>> _participants = [];
  bool _loading = true;
  bool _busy = false;
  bool _changed = false;
  int _likes = 0;
  bool _liked = false;
  int _comments = 0;
  final _commentFocus = FocusNode();

  String get _me => _db.auth.currentUser!.id;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _commentFocus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        _db
            .from('activities')
            .select(
              '*, host:profiles!activities_host_id_fkey(display_name, avatar_path)',
            )
            .eq('id', widget.activityId)
            .maybeSingle(),
        _db
            .from('participants')
            .select('user_id, profiles(display_name, avatar_path)')
            .eq('activity_id', widget.activityId)
            .order('joined_at'),
        _db
            .from('activity_likes')
            .select('user_id')
            .eq('activity_id', widget.activityId),
      ]);
      if (!mounted) return;
      setState(() {
        _activity = results[0] as Map<String, dynamic>?;
        _participants = List<Map<String, dynamic>>.from(results[1] as List);
        final likes = results[2] as List;
        _likes = likes.length;
        _liked = likes.any((l) => l['user_id'] == _me);
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
      _toast('Impossible de charger l\'activité.');
    }
  }

  Future<void> _run(Future<void> Function() action, String errorMsg) async {
    setState(() => _busy = true);
    try {
      await action();
      _changed = true;
      await _load();
    } on PostgrestException catch (e) {
      _toast(e.message.contains('complète') ? 'Activité complète.' : errorMsg);
    } catch (_) {
      _toast(errorMsg);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _join() => _run(
    () => _db.from('participants').insert({
      'activity_id': widget.activityId,
      'user_id': _me,
    }),
    'Impossible de rejoindre l\'activité.',
  );

  Future<void> _leave() => _run(
    () => _db
        .from('participants')
        .delete()
        .eq('activity_id', widget.activityId)
        .eq('user_id', _me),
    'Impossible de quitter l\'activité.',
  );

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer l\'activité ?'),
        content: const Text(
          'Les participants et la discussion seront supprimés aussi.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await _db.from('activities').delete().eq('id', widget.activityId);
      final photo = _activity?['photo_path'] as String?;
      if (photo != null) await deletePhotos([photo]);
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      _toast('Impossible de supprimer l\'activité.');
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CreateActivityPage(
          activity: _activity,
          goingCount: _participants.length + 1,
        ),
      ),
    );
    if (saved == true) {
      _changed = true;
      await _load();
      _toast('Activité mise à jour.');
    }
  }

  void _openChat() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => ChatPage(
          activityId: widget.activityId,
          title: _activity!['title'] as String,
        ),
      ),
    );
  }

  Future<void> _openUser(String userId) async {
    final changed = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => UserPage(userId: userId)));
    if (changed == true) _changed = true;
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(body: _buildBody(context)),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final a = _activity;
    if (a == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(
          child: EmptyState(
            icon: Icons.event_busy_rounded,
            title: 'Activité introuvable',
            message: 'Elle a peut-être été supprimée.',
          ),
        ),
      );
    }

    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final isHost = a['host_id'] == _me;
    final joined = _participants.any((p) => p['user_id'] == _me);
    final max = a['max_participants'] as int?;
    final count = _participants.length + 1; // +1 = l'organisateur
    final full = max != null && count >= max;
    final left = max == null ? 0 : max - count;
    final when = DateTime.parse(a['starts_at'] as String).toLocal();
    final hostName = (a['host']?['display_name'] as String?)?.trim() ?? '';
    final description = (a['description'] as String).trim();

    return Stack(
      children: [
        CustomScrollView(
          slivers: [
            SliverAppBar(
              expandedHeight: 300,
              pinned: true,
              stretch: true,
              backgroundColor: scheme.surface,
              leading: _CircleButton(
                icon: Icons.arrow_back_rounded,
                tooltip: 'Retour',
                onTap: () => Navigator.of(context).maybePop(),
              ),
              actions: [
                if (isHost)
                  _CircleButton(
                    icon: Icons.delete_outline_rounded,
                    tooltip: 'Supprimer l\'activité',
                    onTap: _busy ? () {} : _delete,
                  ),
                if (!isHost)
                  _CircleButton(
                    icon: Icons.flag_outlined,
                    tooltip: 'Signaler l\'activité',
                    onTap: () => showReportDialog(
                      context,
                      userId: a['host_id'] as String,
                      activityId: widget.activityId,
                    ),
                  ),
                const SizedBox(width: 8),
              ],
              flexibleSpace: FlexibleSpaceBar(
                stretchModes: const [StretchMode.zoomBackground],
                background: Stack(
                  fit: StackFit.expand,
                  children: [
                    Hero(
                      tag: 'cover-${a['id']}',
                      child: ActivityCover(
                        id: a['id'] as String,
                        title: a['title'] as String,
                        photoPath: a['photo_path'] as String?,
                        iconSize: 72,
                      ),
                    ),
                    // L'organisateur peut changer la photo directement
                    if (isHost)
                      Positioned(
                        right: 16,
                        bottom: 40,
                        child: GestureDetector(
                          onTap: _edit,
                          child: InfoPill(
                            icon: Icons.photo_camera_rounded,
                            label: a['photo_path'] == null
                                ? 'Ajouter une photo'
                                : 'Changer la photo',
                            onDark: true,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Container(
                // Remonte légèrement sur la photo avec des coins arrondis
                transform: Matrix4.translationValues(0, -24, 0),
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 140),
                decoration: BoxDecoration(
                  color: scheme.surface,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(28),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(a['title'] as String, style: text.headlineMedium),
                    const SizedBox(height: 8),
                    // J'aime · Commenter · Partager
                    Row(
                      children: [
                        LikeButton(
                          activityId: widget.activityId,
                          liked: _liked,
                          count: _likes,
                          onChanged: (liked, count) {
                            _liked = liked;
                            _likes = count;
                            _changed = true;
                          },
                        ),
                        SocialAction(
                          tooltip: 'Commenter',
                          icon: const Icon(Icons.mode_comment_outlined),
                          label: _comments > 0 ? '$_comments' : 'Commenter',
                          onTap: () => _commentFocus.requestFocus(),
                        ),
                        const Spacer(),
                        Builder(
                          builder: (btnContext) => SocialAction(
                            tooltip: 'Partager',
                            icon: const Icon(Icons.ios_share_rounded),
                            label: 'Partager',
                            onTap: () => showSendSheet(
                              context,
                              SharedItem.activity(
                                widget.activityId,
                                a['title'] as String,
                              ),
                              onShareElsewhere: () =>
                                  shareActivity(btnContext, a),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    InfoRow(
                      icon: Icons.event_rounded,
                      title: formatWhen(when, long: true),
                      subtitle: 'Date et heure',
                    ),
                    InfoRow(
                      icon: Icons.place_rounded,
                      title: a['place_name'] as String,
                      subtitle: a['city'] as String,
                    ),
                    InfoRow(
                      icon: Icons.group_rounded,
                      title: max == null
                          ? '$count participant${count > 1 ? 's' : ''}'
                          : '$count / $max places prises',
                      subtitle: full
                          ? 'Complet'
                          : max == null
                          ? 'Places illimitées'
                          : '$left place${left > 1 ? 's' : ''} restante${left > 1 ? 's' : ''}',
                    ),
                    if (max != null) ...[
                      const SizedBox(height: 4),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(100),
                        child: LinearProgressIndicator(
                          value: (count / max).clamp(0, 1).toDouble(),
                          minHeight: 6,
                          backgroundColor: scheme.surfaceContainerHighest,
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    // Organisateur
                    Card(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: isHost
                            ? null
                            : () => _openUser(a['host_id'] as String),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            children: [
                              Avatar(
                                path: a['host']?['avatar_path'] as String?,
                                radius: 24,
                                userId: a['host_id'] as String,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Organisé par',
                                      style: text.bodySmall?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                    Text(
                                      isHost
                                          ? 'Toi'
                                          : hostName.isEmpty
                                          ? 'Un membre'
                                          : hostName,
                                      style: text.titleMedium,
                                    ),
                                  ],
                                ),
                              ),
                              if (!isHost)
                                Icon(
                                  Icons.chevron_right,
                                  color: scheme.onSurfaceVariant,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (description.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      const SectionTitle('À propos'),
                      MentionText(
                        description,
                        style: text.bodyLarge?.copyWith(height: 1.5),
                      ),
                    ],
                    const SizedBox(height: 24),
                    SectionTitle(
                      'Participants',
                      trailing: Text(
                        '${_participants.length}',
                        style: text.titleMedium?.copyWith(
                          color: scheme.primary,
                        ),
                      ),
                    ),
                    if (_participants.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          'Personne pour l\'instant. Lance-toi !',
                          style: text.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    else
                      for (final p in _participants)
                        ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 4,
                          ),
                          leading: Avatar(
                            path: p['profiles']?['avatar_path'] as String?,
                            userId: p['user_id'] as String,
                          ),
                          title: Text(
                            p['user_id'] == _me ? 'Toi' : _name(p),
                            style: text.titleMedium,
                          ),
                          trailing: p['user_id'] == _me
                              ? null
                              : const Icon(Icons.chevron_right),
                          onTap: p['user_id'] == _me
                              ? null
                              : () => _openUser(p['user_id'] as String),
                        ),
                    const SizedBox(height: 24),
                    CommentsSection(
                      activityId: widget.activityId,
                      hostId: a['host_id'] as String,
                      focusNode: _commentFocus,
                      onCountChanged: (n) {
                        if (n != _comments) {
                          setState(() => _comments = n);
                          _changed = true;
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        // Barre d'actions fixe en bas
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            padding: EdgeInsets.fromLTRB(
              20,
              14,
              20,
              14 + MediaQuery.of(context).padding.bottom,
            ),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              border: Border(top: BorderSide(color: scheme.outlineVariant)),
            ),
            child: Row(
              children: [
                if (isHost || joined) ...[
                  Expanded(
                    child: isHost
                        ? OutlinedButton.icon(
                            onPressed: _busy ? null : _edit,
                            icon: const Icon(Icons.edit_rounded, size: 18),
                            label: const Text('Modifier'),
                          )
                        : OutlinedButton(
                            onPressed: _busy ? null : _leave,
                            child: const Text('Quitter'),
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: GradientButton(
                      label: 'Discussion',
                      icon: Icons.chat_bubble_rounded,
                      onPressed: _openChat,
                    ),
                  ),
                ] else
                  Expanded(
                    child: GradientButton(
                      label: full ? 'Complet' : 'Je participe',
                      icon: full ? null : Icons.bolt_rounded,
                      loading: _busy,
                      onPressed: full ? null : _join,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  String _name(Map<String, dynamic> p) {
    final n = (p['profiles']?['display_name'] as String?)?.trim();
    return (n == null || n.isEmpty) ? 'Membre' : n;
  }
}

/// Bouton rond semi-transparent posé sur la photo.
class _CircleButton extends StatelessWidget {
  const _CircleButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(6),
      child: Material(
        color: Colors.black.withValues(alpha: 0.35),
        shape: const CircleBorder(),
        child: IconButton(
          tooltip: tooltip,
          icon: Icon(icon, color: Colors.white, size: 22),
          onPressed: onTap,
        ),
      ),
    );
  }
}
