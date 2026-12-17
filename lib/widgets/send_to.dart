import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../pages/activity_page.dart';
import '../pages/main_shell.dart';
import '../services/photos.dart';
import '../services/voice_rooms.dart';
import 'avatar.dart';
import 'ui.dart';

/// Ce qu'on envoie en message privé.
class SharedItem {
  const SharedItem.activity(String id, this.title)
    : kind = 'activity',
      activityId = id,
      storyId = null,
      voiceRoom = null;
  const SharedItem.story(int id, this.title)
    : kind = 'story',
      activityId = null,
      storyId = id,
      voiceRoom = null;
  const SharedItem.voice(String room, this.title)
    : kind = 'voice',
      activityId = null,
      storyId = null,
      voiceRoom = room;

  final String kind;
  final String? activityId;
  final int? storyId;
  final String? voiceRoom;

  /// Affiché en haut de la fenêtre d'envoi.
  final String title;

  Map<String, dynamic> toRow() => {
    'shared_kind': kind,
    'activity_id': activityId,
    'story_id': storyId,
    'voice_room': voiceRoom,
  };
}

/// Fenêtre « Envoyer à… » (comme sur Instagram) : choisir des amis et
/// leur envoyer l'élément en message privé, avec un petit mot facultatif.
Future<void> showSendSheet(
  BuildContext context,
  SharedItem item, {
  VoidCallback? onShareElsewhere,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _SendSheet(item: item, onShareElsewhere: onShareElsewhere),
  );
}

class _SendSheet extends StatefulWidget {
  const _SendSheet({required this.item, this.onShareElsewhere});

  final SharedItem item;
  final VoidCallback? onShareElsewhere;

  @override
  State<_SendSheet> createState() => _SendSheetState();
}

class _SendSheetState extends State<_SendSheet> {
  final _db = Supabase.instance.client;
  late final String _me = _db.auth.currentUser!.id;
  final _search = TextEditingController();
  final _note = TextEditingController();
  Timer? _debounce;

  List<Map<String, dynamic>> _people = [];
  List<Map<String, dynamic>>? _found;
  final _sent = <String>{};
  final _sending = <String>{};
  bool _loading = true;

  static const _fields = 'id, display_name, username, avatar_path';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _note.dispose();
    super.dispose();
  }

  /// Conversations récentes, puis abonnements et abonnés.
  Future<void> _load() async {
    try {
      final results = await Future.wait<dynamic>([
        _db.rpc('my_conversations'),
        _db.from('follows').select('followed_id').eq('follower_id', _me),
        _db.from('follows').select('follower_id').eq('followed_id', _me),
        _db.from('blocks').select('blocked_id').eq('blocker_id', _me),
      ]);
      final convs = List<Map<String, dynamic>>.from(results[0] as List)
        ..sort(
          (a, b) => (b['last_at'] as String).compareTo(a['last_at'] as String),
        );
      final blocked = {
        for (final b in results[3] as List) b['blocked_id'] as String,
      };
      final order = <String>[
        for (final c in convs) c['peer_id'] as String,
        for (final f in results[1] as List) f['followed_id'] as String,
        for (final f in results[2] as List) f['follower_id'] as String,
      ];
      final ids = <String>[
        for (final id in order.toSet())
          if (id != _me && !blocked.contains(id)) id,
      ].take(60).toList();
      if (ids.isEmpty) {
        if (mounted) setState(() => _loading = false);
        return;
      }
      final rows = await _db
          .from('profiles')
          .select(_fields)
          .inFilter('id', ids);
      final byId = {for (final r in rows) r['id'] as String: r};
      if (!mounted) return;
      setState(() {
        _people = [
          for (final id in ids)
            if (byId[id] != null) Map<String, dynamic>.from(byId[id]!),
        ];
        _loading = false;
      });
    } catch (e) {
      debugPrint('Envoyer à : $e');
      if (mounted) setState(() => _loading = false);
    }
  }

  void _onSearch(String q) {
    _debounce?.cancel();
    final s = q.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9._ ]'), '');
    if (s.length < 2) {
      setState(() => _found = null);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      try {
        final rows = await _db
            .from('profiles')
            .select(_fields)
            .or('username.ilike.$s*,display_name.ilike.*$s*')
            .neq('id', _me)
            .limit(20);
        if (mounted) {
          setState(
            () => _found = [for (final r in rows) Map<String, dynamic>.from(r)],
          );
        }
      } catch (_) {}
    });
  }

  Future<void> _send(String peerId) async {
    setState(() => _sending.add(peerId));
    try {
      await _db.from('direct_messages').insert({
        'sender_id': _me,
        'recipient_id': peerId,
        'body': _note.text.trim(),
        ...widget.item.toRow(),
      });
      if (mounted) setState(() => _sent.add(peerId));
    } catch (e) {
      debugPrint('Envoyer à : $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Envoi impossible (membre bloqué ou connexion).'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _sending.remove(peerId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final list = _found ?? _people;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.75,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Text(
                'Envoyer à…',
                textAlign: TextAlign.center,
                style: text.titleLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Text(
                widget.item.title,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _search,
                onChanged: _onSearch,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded),
                  hintText: 'Rechercher un membre (@identifiant ou prénom)',
                ),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : list.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _found == null
                              ? 'Suis des membres ou écris-leur pour les retrouver ici. '
                                    'Tu peux aussi chercher un @identifiant.'
                              : 'Aucun membre trouvé.',
                          textAlign: TextAlign.center,
                          style: text.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (context, i) {
                        final p = list[i];
                        final id = p['id'] as String;
                        final n = (p['display_name'] as String?)?.trim() ?? '';
                        final u = p['username'] as String?;
                        final sent = _sent.contains(id);
                        return ListTile(
                          leading: Avatar(
                            path: p['avatar_path'] as String?,
                            userId: id,
                          ),
                          title: Text(
                            u == null ? (n.isEmpty ? 'Membre' : n) : '@$u',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          subtitle: n.isEmpty ? null : Text(n, maxLines: 1),
                          trailing: SizedBox(
                            width: 104,
                            height: 38,
                            child: sent
                                ? OutlinedButton(
                                    style: OutlinedButton.styleFrom(
                                      minimumSize: const Size(104, 38),
                                      padding: EdgeInsets.zero,
                                    ),
                                    onPressed: null,
                                    child: const Text('Envoyé ✓'),
                                  )
                                : FilledButton(
                                    style: FilledButton.styleFrom(
                                      minimumSize: const Size(104, 38),
                                      padding: EdgeInsets.zero,
                                    ),
                                    onPressed: _sending.contains(id)
                                        ? null
                                        : () => _send(id),
                                    child: _sending.contains(id)
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          )
                                        : const Text('Envoyer'),
                                  ),
                          ),
                        );
                      },
                    ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: scheme.outlineVariant)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _note,
                    maxLength: 300,
                    decoration: const InputDecoration(
                      hintText: 'Ajouter un message (facultatif)…',
                      counterText: '',
                    ),
                  ),
                  if (widget.onShareElsewhere != null)
                    TextButton.icon(
                      onPressed: () {
                        Navigator.of(context).pop();
                        widget.onShareElsewhere!();
                      },
                      icon: const Icon(Icons.ios_share_rounded),
                      label: const Text('Partager ailleurs (WhatsApp, SMS…)'),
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

// -----------------------------------------------------------------------------
// Affichage dans la conversation

/// Carte d'une activité, d'une story ou d'une invitation reçue en message privé.
class SharedMessageCard extends StatelessWidget {
  const SharedMessageCard({
    super.key,
    required this.message,
    required this.mine,
  });

  final Map<String, dynamic> message;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final card = switch (message['shared_kind']) {
      'activity' => _SharedActivity(id: message['activity_id'] as String?),
      'story' => _SharedStory(id: (message['story_id'] as num?)?.toInt()),
      _ => _VoiceInvite(room: message['voice_room'] as String?, mine: mine),
    };
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        width: 250,
        margin: const EdgeInsets.symmetric(vertical: 3),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
        child: card,
      ),
    );
  }
}

/// Évite de recharger la même activité / story à chaque défilement.
final _cache = <String, Future<Map<String, dynamic>?>>{};

Future<Map<String, dynamic>?> _fetch(
  String key,
  Future<dynamic> Function() q,
) => _cache.putIfAbsent(key, () async {
  try {
    final r = await q();
    return r == null ? null : Map<String, dynamic>.from(r as Map);
  } catch (_) {
    _cache.remove(key);
    return null;
  }
});

class _Unavailable extends StatelessWidget {
  const _Unavailable(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Row(
      children: [
        Icon(
          Icons.hide_image_outlined,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 10),
        Expanded(child: Text(label)),
      ],
    ),
  );
}

class _SharedActivity extends StatelessWidget {
  const _SharedActivity({required this.id});
  final String? id;

  @override
  Widget build(BuildContext context) {
    final aid = id;
    if (aid == null) {
      return const _Unavailable('Cette activité a été supprimée.');
    }
    return FutureBuilder<Map<String, dynamic>?>(
      future: _fetch(
        'a:$aid',
        () => Supabase.instance.client
            .from('activities')
            .select('id, title, starts_at, place_name, city, photo_path')
            .eq('id', aid)
            .maybeSingle(),
      ),
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const SizedBox(
            height: 90,
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final a = snap.data;
        if (a == null) {
          return const _Unavailable('Cette activité n\'est plus disponible.');
        }
        final text = Theme.of(context).textTheme;
        final scheme = Theme.of(context).colorScheme;
        final when = DateTime.parse(a['starts_at'] as String).toLocal();
        return InkWell(
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => ActivityPage(activityId: aid)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 120,
                child: a['photo_path'] == null
                    ? Container(
                        color: scheme.primary.withValues(alpha: 0.12),
                        alignment: Alignment.center,
                        child: Icon(
                          activityIcon(a['title'] as String),
                          size: 44,
                          color: scheme.primary,
                        ),
                      )
                    : Image.network(
                        photoUrl(a['photo_path'] as String),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox.shrink(),
                      ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      a['title'] as String,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: text.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '📅 ${formatWhen(when)}\n📍 ${a['place_name']}, ${a['city']}',
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Voir l\'activité ›',
                      style: text.labelLarge?.copyWith(color: scheme.primary),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SharedStory extends StatelessWidget {
  const _SharedStory({required this.id});
  final int? id;

  @override
  Widget build(BuildContext context) {
    final sid = id;
    if (sid == null) return const _Unavailable('Cette story a été supprimée.');
    return FutureBuilder<Map<String, dynamic>?>(
      future: _fetch(
        's:$sid',
        () => Supabase.instance.client
            .from('stories')
            .select(
              'id, photo_path, caption, expires_at, '
              'profiles!stories_user_id_fkey(display_name, avatar_path)',
            )
            .eq('id', sid)
            .maybeSingle(),
      ),
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const SizedBox(
            height: 160,
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final s = snap.data;
        final expired =
            s != null &&
            DateTime.parse(s['expires_at'] as String).isBefore(DateTime.now());
        if (s == null || expired) {
          return const _Unavailable('Cette story n\'est plus disponible.');
        }
        final author = s['profiles'] as Map?;
        final name = (author?['display_name'] as String?)?.trim() ?? '';
        final caption = (s['caption'] as String).trim();
        final url = photoUrl(s['photo_path'] as String);
        return InkWell(
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              fullscreenDialog: true,
              builder: (_) => _StoryPhoto(url: url, caption: caption),
            ),
          ),
          child: Stack(
            children: [
              AspectRatio(
                aspectRatio: 3 / 4,
                child: Image.network(
                  url,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
              Positioned(
                left: 10,
                top: 10,
                right: 10,
                child: Row(
                  children: [
                    Avatar(path: author?['avatar_path'] as String?, radius: 14),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        name.isEmpty ? 'Story' : 'Story de $name',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          shadows: [Shadow(blurRadius: 6)],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _StoryPhoto extends StatelessWidget {
  const _StoryPhoto({required this.url, required this.caption});
  final String url;
  final String caption;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
    ),
    body: Stack(
      children: [
        Center(child: InteractiveViewer(child: Image.network(url))),
        if (caption.isNotEmpty)
          Positioned(
            left: 16,
            right: 16,
            bottom: 32,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                caption,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 16),
              ),
            ),
          ),
      ],
    ),
  );
}

class _VoiceInvite extends StatelessWidget {
  const _VoiceInvite({required this.room, required this.mine});
  final String? room;
  final bool mine;

  Future<void> _join(BuildContext context, String id) async {
    final error = await VoiceRooms.join(id);
    if (!context.mounted) return;
    if (error != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error)));
      return;
    }
    // Retour à l'écran principal, onglet « Vocal ».
    Navigator.of(context).popUntil((r) => r.isFirst);
    openShellTab.value = MainShellTab.voice;
  }

  @override
  Widget build(BuildContext context) {
    final r = room;
    if (r == null) return const _Unavailable('Invitation invalide.');
    final v = VoiceRooms.roomById(r);
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFF34C759).withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Text(v.emoji, style: const TextStyle(fontSize: 22)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      mine ? 'Invitation envoyée' : 'Viens discuter !',
                      style: text.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '🎧 Salon vocal « ${v.name} »',
                      maxLines: 2,
                      style: text.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ValueListenableBuilder<String?>(
            valueListenable: VoiceRooms.current,
            builder: (context, current, _) => FilledButton.icon(
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(40),
                backgroundColor: const Color(0xFF34C759),
                foregroundColor: Colors.white,
              ),
              onPressed: current == r ? null : () => _join(context, r),
              icon: const Icon(Icons.headset_mic_rounded, size: 18),
              label: Text(current == r ? 'Tu es dans ce salon' : 'Rejoindre'),
            ),
          ),
        ],
      ),
    );
  }
}
