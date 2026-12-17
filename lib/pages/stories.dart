import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/photos.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/report_dialog.dart';
import '../widgets/ui.dart';
import 'user_page.dart';
import '../widgets/mentions.dart';
import '../widgets/send_to.dart';

SupabaseClient get _db => Supabase.instance.client;
String get _me => _db.auth.currentUser!.id;

/// Les stories d'un membre (de la plus ancienne à la plus récente).
class StoryGroup {
  StoryGroup(this.userId, this.profile, this.stories);

  final String userId;
  final Map<String, dynamic>? profile;
  final List<Map<String, dynamic>> stories;

  String get name {
    final n = (profile?['display_name'] as String?)?.trim() ?? '';
    return n.isEmpty ? 'Membre' : n;
  }
}

/// Bandeau horizontal des stories en haut de l'accueil :
/// « Ta story » d'abord, puis les membres suivis, puis les autres.
class StoriesBar extends StatefulWidget {
  const StoriesBar({super.key, this.myAvatar});

  final String? myAvatar;

  @override
  State<StoriesBar> createState() => _StoriesBarState();
}

class _StoriesBarState extends State<StoriesBar> {
  List<StoryGroup> _groups = [];
  Set<int> _seen = {};
  bool _ready = false;
  String? _error;
  RealtimeChannel? _channel;

  @override
  void initState() {
    super.initState();
    _cleanupMine();
    _load();
    // Une nouvelle story publiée par quelqu'un apparaît tout de suite.
    _channel = _db
        .channel('stories-bar-$_me-${identityHashCode(this)}')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'stories',
          callback: (_) {
            if (mounted) _load();
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    if (_channel != null) _db.removeChannel(_channel!);
    super.dispose();
  }

  /// Supprime mes stories expirées et leurs photos (la base ne peut pas
  /// effacer les fichiers elle-même).
  Future<void> _cleanupMine() async {
    try {
      final old = await _db
          .from('stories')
          .select('id, photo_path')
          .eq('user_id', _me)
          .lt('expires_at', DateTime.now().toUtc().toIso8601String());
      if (old.isEmpty) return;
      await deletePhotos([for (final s in old) s['photo_path'] as String]);
      await _db.from('stories').delete().inFilter('id', [
        for (final s in old) s['id'],
      ]);
    } catch (_) {}
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait<dynamic>([
        _db
            .from('stories')
            .select(
              'id, user_id, photo_path, caption, created_at, '
              'profiles!stories_user_id_fkey(display_name, avatar_path)',
            )
            .gt('expires_at', DateTime.now().toUtc().toIso8601String())
            .order('created_at')
            .limit(300),
        _db.from('story_views').select('story_id').eq('viewer_id', _me),
        _db.from('follows').select('followed_id').eq('follower_id', _me),
        _db.from('blocks').select('blocked_id').eq('blocker_id', _me),
      ]);
      final seen = {
        for (final v in results[1] as List) (v['story_id'] as num).toInt(),
      };
      final follows = {
        for (final f in results[2] as List) f['followed_id'] as String,
      };
      final blocked = {
        for (final b in results[3] as List) b['blocked_id'] as String,
      };
      final byUser = <String, StoryGroup>{};
      for (final s in results[0] as List) {
        final uid = s['user_id'] as String;
        if (blocked.contains(uid)) continue;
        byUser
            .putIfAbsent(
              uid,
              () => StoryGroup(uid, s['profiles'] as Map<String, dynamic>?, []),
            )
            .stories
            .add(s as Map<String, dynamic>);
      }
      bool allSeen(StoryGroup g) =>
          g.stories.every((s) => seen.contains((s['id'] as num).toInt()));
      final others = byUser.values.where((g) => g.userId != _me).toList()
        // Non vues d'abord, puis membres suivis, puis les plus récentes
        ..sort((a, b) {
          final sa = allSeen(a) ? 1 : 0, sb = allSeen(b) ? 1 : 0;
          if (sa != sb) return sa - sb;
          final fa = follows.contains(a.userId) ? 0 : 1;
          final fb = follows.contains(b.userId) ? 0 : 1;
          if (fa != fb) return fa - fb;
          return (b.stories.last['created_at'] as String).compareTo(
            a.stories.last['created_at'] as String,
          );
        });
      if (!mounted) return;
      setState(() {
        _seen = seen;
        _groups = [?byUser[_me], ...others];
        _ready = true;
        _error = null;
      });
    } catch (e) {
      debugPrint('Chargement des stories : $e');
      if (mounted) {
        setState(() {
          _ready = true;
          _error = '$e';
        });
      }
    }
  }

  Future<void> _open(int index) async {
    await Navigator.of(context).push(
      PageRouteBuilder(
        opaque: true,
        pageBuilder: (_, _, _) =>
            StoryViewer(groups: _groups, initialGroup: index),
        transitionsBuilder: (_, anim, _, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
    _load();
  }

  Future<void> _create() async {
    final published = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => const CreateStoryPage()));
    if (published == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    final mine = _groups.isNotEmpty && _groups.first.userId == _me;
    final others = mine ? _groups.skip(1).toList() : _groups;
    return SizedBox(
      height: 104,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          // Ma story : ajouter, ou voir les miennes (avec un « + » pour en ajouter)
          _StoryCircle(
            label: 'Ta story',
            avatarPath: widget.myAvatar,
            ring: mine
                ? (_groups.first.stories.every(
                        (s) => _seen.contains((s['id'] as num).toInt()),
                      )
                      ? _Ring.seen
                      : _Ring.unseen)
                : _Ring.none,
            showAdd: true,
            onTap: mine ? () => _open(0) : _create,
            onAdd: _create,
          ),
          if (!_ready)
            const Padding(
              padding: EdgeInsets.all(28),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: SizedBox(
                width: 70,
                child: Column(
                  children: [
                    RoundGradientButton(
                      size: 58,

                      tooltip: 'Réessayer',
                      onPressed: () {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Stories : $_error'),
                            duration: const Duration(seconds: 10),
                          ),
                        );
                        _load();
                      },
                      icon: Icons.refresh_rounded,
                    ),
                    const SizedBox(height: 6),
                    const Text('Erreur', style: TextStyle(fontSize: 12)),
                  ],
                ),
              ),
            ),
          for (final g in others)
            _StoryCircle(
              label: g.name,
              avatarPath: g.profile?['avatar_path'] as String?,
              ring:
                  g.stories.every(
                    (s) => _seen.contains((s['id'] as num).toInt()),
                  )
                  ? _Ring.seen
                  : _Ring.unseen,
              onTap: () => _open(_groups.indexOf(g)),
            ),
        ],
      ),
    );
  }
}

enum _Ring { none, unseen, seen }

class _StoryCircle extends StatelessWidget {
  const _StoryCircle({
    required this.label,
    required this.avatarPath,
    required this.ring,
    required this.onTap,
    this.showAdd = false,
    this.onAdd,
  });

  final String label;
  final String? avatarPath;
  final _Ring ring;
  final VoidCallback onTap;
  final bool showAdd;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      child: SizedBox(
        width: 70,
        child: Column(
          children: [
            GestureDetector(
              onTap: onTap,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: ring == _Ring.unseen ? Brand.storyRing : null,
                      color: ring == _Ring.seen ? scheme.outlineVariant : null,
                    ),
                    child: Container(
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        shape: BoxShape.circle,
                      ),
                      child: Avatar(path: avatarPath, radius: 27),
                    ),
                  ),
                  if (showAdd)
                    Positioned(
                      right: -2,
                      bottom: -2,
                      child: GestureDetector(
                        onTap: onAdd,
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: Brand.violet,
                            shape: BoxShape.circle,
                            border: Border.all(color: scheme.surface, width: 2),
                          ),
                          child: const Icon(
                            Icons.add_rounded,
                            size: 16,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}

/// Lecture plein écran des stories, façon Instagram :
/// toucher à droite = suivante, à gauche = précédente, appui long = pause.
class StoryViewer extends StatefulWidget {
  const StoryViewer({
    super.key,
    required this.groups,
    required this.initialGroup,
  });

  final List<StoryGroup> groups;
  final int initialGroup;

  @override
  State<StoryViewer> createState() => _StoryViewerState();
}

class _StoryViewerState extends State<StoryViewer>
    with SingleTickerProviderStateMixin {
  static const _duration = Duration(seconds: 6);

  late int _group = widget.initialGroup;
  int _index = 0;
  late final AnimationController _progress =
      AnimationController(vsync: this, duration: _duration)
        ..addStatusListener((s) {
          if (s == AnimationStatus.completed) _next();
        });
  final Map<int, int> _viewCounts = {};

  StoryGroup get _g => widget.groups[_group];
  Map<String, dynamic> get _story => _g.stories[_index];
  bool get _mine => _g.userId == _me;

  @override
  void initState() {
    super.initState();
    _show();
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  void _show() {
    _progress
      ..reset()
      ..forward();
    final id = (_story['id'] as num).toInt();
    if (_mine) {
      _loadViews(id);
    } else {
      _db
          .from('story_views')
          .upsert(
            {'story_id': id, 'viewer_id': _me},
            onConflict: 'story_id,viewer_id',
            ignoreDuplicates: true,
          )
          .then((_) {}, onError: (_) {});
    }
  }

  Future<void> _loadViews(int id) async {
    try {
      final r = await _db
          .from('story_views')
          .select('viewer_id')
          .eq('story_id', id)
          .count(CountOption.exact);
      if (mounted) setState(() => _viewCounts[id] = r.count);
    } catch (_) {}
  }

  void _next() {
    if (_index < _g.stories.length - 1) {
      setState(() => _index++);
    } else if (_group < widget.groups.length - 1) {
      setState(() {
        _group++;
        _index = 0;
      });
    } else {
      Navigator.of(context).maybePop();
      return;
    }
    _show();
  }

  void _previous() {
    if (_index > 0) {
      setState(() => _index--);
    } else if (_group > 0) {
      setState(() {
        _group--;
        _index = widget.groups[_group].stories.length - 1;
      });
    }
    _show();
  }

  Future<void> _delete() async {
    _progress.stop();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer cette story ?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (ok != true) {
      _progress.forward();
      return;
    }
    try {
      final s = _story;
      await _db.from('stories').delete().eq('id', s['id']);
      await deletePhotos([s['photo_path'] as String]);
      _g.stories.removeAt(_index);
      if (!mounted) return;
      if (_g.stories.isEmpty) {
        Navigator.of(context).maybePop();
        return;
      }
      setState(() => _index = _index.clamp(0, _g.stories.length - 1));
      _show();
    } catch (_) {
      _progress.forward();
    }
  }

  Future<void> _report() async {
    _progress.stop();
    await showReportDialog(
      context,
      userId: _g.userId,
      quote:
          'Story : ${_story['photo_path']}${(_story['caption'] as String).isEmpty ? '' : ' — ${_story['caption']}'}',
    );
    if (mounted) _progress.forward();
  }

  Future<void> _openProfile() async {
    _progress.stop();
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => UserPage(userId: _g.userId)));
    if (mounted) _progress.forward();
  }

  @override
  Widget build(BuildContext context) {
    final s = _story;
    final caption = (s['caption'] as String).trim();
    final at = DateTime.parse(s['created_at'] as String).toLocal();
    final id = (s['id'] as num).toInt();

    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: GestureDetector(
          onTapUp: (d) {
            final w = MediaQuery.sizeOf(context).width;
            d.localPosition.dx < w / 3 ? _previous() : _next();
          },
          onLongPressStart: (_) => _progress.stop(),
          onLongPressEnd: (_) => _progress.forward(),
          onVerticalDragEnd: (d) {
            // Glisser vers le bas ferme les stories
            if ((d.primaryVelocity ?? 0) > 300) {
              Navigator.of(context).maybePop();
            }
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Photo
              Center(
                child: Image.network(
                  photoUrl(s['photo_path'] as String),
                  key: ValueKey(id),
                  fit: BoxFit.contain,
                  loadingBuilder: (_, child, p) => p == null
                      ? child
                      : const Center(
                          child: CircularProgressIndicator(color: Colors.white),
                        ),
                  errorBuilder: (_, _, _) => const Icon(
                    Icons.broken_image_outlined,
                    color: Colors.white54,
                    size: 48,
                  ),
                ),
              ),
              // Voile en haut pour la lisibilité
              const Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: 120,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x99000000), Color(0x00000000)],
                    ),
                  ),
                ),
              ),
              // Barres de progression + auteur
              Positioned(
                left: 10,
                right: 10,
                top: 8,
                child: Column(
                  children: [
                    Row(
                      children: [
                        for (var i = 0; i < _g.stories.length; i++)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 2,
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(2),
                                child: i == _index
                                    ? AnimatedBuilder(
                                        animation: _progress,
                                        builder: (_, _) =>
                                            LinearProgressIndicator(
                                              value: _progress.value,
                                              minHeight: 3,
                                              color: Colors.white,
                                              backgroundColor: Colors.white24,
                                            ),
                                      )
                                    : LinearProgressIndicator(
                                        value: i < _index ? 1 : 0,
                                        minHeight: 3,
                                        color: Colors.white,
                                        backgroundColor: Colors.white24,
                                      ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        GestureDetector(
                          onTap: _mine ? null : _openProfile,
                          child: Row(
                            children: [
                              Avatar(
                                path: _g.profile?['avatar_path'] as String?,
                                radius: 18,
                              ),
                              const SizedBox(width: 10),
                              Text(
                                _mine ? 'Ta story' : _g.name,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                timeAgo(at),
                                style: const TextStyle(color: Colors.white70),
                              ),
                            ],
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: 'Envoyer à un ami',
                          icon: const Icon(
                            Icons.send_rounded,
                            color: Colors.white,
                          ),
                          onPressed: () async {
                            _progress.stop();
                            await showSendSheet(
                              context,
                              SharedItem.story(
                                id,
                                _mine ? 'Ta story' : 'Story de ${_g.name}',
                              ),
                            );
                            if (mounted) _progress.forward();
                          },
                        ),
                        PopupMenuButton<String>(
                          icon: const Icon(
                            Icons.more_horiz,
                            color: Colors.white,
                          ),
                          onOpened: () => _progress.stop(),
                          onCanceled: () => _progress.forward(),
                          onSelected: (v) {
                            if (v == 'delete') _delete();
                            if (v == 'report') _report();
                          },
                          itemBuilder: (_) => [
                            if (_mine)
                              const PopupMenuItem(
                                value: 'delete',
                                child: Text('Supprimer la story'),
                              )
                            else
                              const PopupMenuItem(
                                value: 'report',
                                child: Text('Signaler la story'),
                              ),
                          ],
                        ),
                        IconButton(
                          tooltip: 'Fermer',
                          icon: const Icon(Icons.close, color: Colors.white),
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              // Légende + vues
              if (caption.isNotEmpty || _mine)
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 24,
                  child: Column(
                    children: [
                      if (caption.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: MentionText(
                            caption,
                            textAlign: TextAlign.center,
                            linkColor: Colors.white,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                            ),
                          ),
                        ),
                      if (_mine) ...[
                        const SizedBox(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.visibility_outlined,
                              color: Colors.white70,
                              size: 18,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Vu par ${_viewCounts[id] ?? 0}',
                              style: const TextStyle(color: Colors.white70),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Publication d'une story : photo + légende facultative, visible 24 h.
class CreateStoryPage extends StatefulWidget {
  const CreateStoryPage({super.key});

  @override
  State<CreateStoryPage> createState() => _CreateStoryPageState();
}

class _CreateStoryPageState extends State<CreateStoryPage> {
  final _caption = TextEditingController();
  XFile? _photo;
  Uint8List? _preview;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    // Ouvre directement la galerie
    WidgetsBinding.instance.addPostFrameCallback((_) => _pick());
  }

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final f = await pickPhoto();
    if (f == null) {
      if (_photo == null && mounted) Navigator.of(context).pop();
      return;
    }
    final bytes = await f.readAsBytes();
    if (!mounted) return;
    setState(() {
      _photo = f;
      _preview = bytes;
    });
  }

  Future<void> _publish() async {
    if (_photo == null) return;
    setState(() => _saving = true);
    String? path;
    try {
      path = await uploadPhoto(_photo!, prefix: 'story');
      await _db.from('stories').insert({
        'user_id': _me,
        'photo_path': path,
        'caption': _caption.text.trim(),
      });
      if (mounted) Navigator.of(context).pop(true);
    } on PhotoException catch (e) {
      _toast(e.message);
    } catch (e) {
      debugPrint('Publication de la story : $e');
      if (path != null) deletePhotos([path]);
      _toast('Impossible de publier la story : $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text(
          'Nouvelle story',
          style: TextStyle(color: Colors.white),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : _pick,
            child: const Text('Changer', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _preview == null
                  ? const Center(
                      child: CircularProgressIndicator(color: Colors.white),
                    )
                  : Center(child: Image.memory(_preview!, fit: BoxFit.contain)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                children: [
                  TextField(
                    controller: _caption,
                    maxLength: 200,
                    style: const TextStyle(color: Colors.white),
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      hintText: 'Ajoute une légende… (facultatif)',
                      hintStyle: const TextStyle(color: Colors.white54),
                      counterStyle: const TextStyle(color: Colors.white54),
                      fillColor: Colors.white.withValues(alpha: 0.1),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  GradientButton(
                    label: 'Partager ma story (24 h)',
                    icon: Icons.send_rounded,
                    loading: _saving,
                    onPressed: _photo == null ? null : _publish,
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
