import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/sounds.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/chat_bubble.dart';
import '../widgets/report_dialog.dart';
import '../widgets/ui.dart';
import '../widgets/voice.dart';
import 'user_page.dart';
import '../widgets/send_to.dart';

SupabaseClient get _db => Supabase.instance.client;
String get _me => _db.auth.currentUser!.id;

/// Bouton « Messages » avec la pastille des messages privés non lus (temps réel).
class InboxButton extends StatefulWidget {
  const InboxButton({super.key});

  @override
  State<InboxButton> createState() => _InboxButtonState();
}

class _InboxButtonState extends State<InboxButton> {
  late final Stream<List<Map<String, dynamic>>> _stream = _db
      .from('direct_messages')
      .stream(primaryKey: ['id'])
      .eq('recipient_id', _me)
      .order('created_at')
      .limit(200);

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _stream,
      builder: (context, snap) {
        final unread = (snap.data ?? [])
            .where((m) => m['read_at'] == null)
            .length;
        return HeaderIconButton(
          icon: Icons.chat_bubble_rounded,
          count: unread,
          tooltip: unread == 0 ? 'Messages' : '$unread message(s) non lu(s)',
          onPressed: () => Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const InboxPage())),
        );
      },
    );
  }
}

/// Ouvre la conversation avec un membre.
Future<void> openConversation(BuildContext context, String peerId) =>
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => ConversationPage(peerId: peerId)));

/// Boîte de réception : une ligne par personne, la plus récente en haut.
class InboxPage extends StatefulWidget {
  const InboxPage({super.key});

  @override
  State<InboxPage> createState() => _InboxPageState();
}

class _InboxPageState extends State<InboxPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();
  RealtimeChannel? _channel;

  @override
  void initState() {
    super.initState();
    // Recharge la liste quand un nouveau message arrive.
    _channel = _db
        .channel('inbox-$_me')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'direct_messages',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'recipient_id',
            value: _me,
          ),
          callback: (_) {
            if (mounted) _refresh();
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    if (_channel != null) _db.removeChannel(_channel!);
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final results = await Future.wait<dynamic>([
      _db.rpc('my_conversations'),
      _db.from('blocks').select('blocked_id').eq('blocker_id', _me),
    ]);
    final blocked = {
      for (final b in results[1] as List) b['blocked_id'] as String,
    };
    final convs =
        List<Map<String, dynamic>>.from(
          results[0] as List,
        ).where((c) => !blocked.contains(c['peer_id'])).toList()..sort(
          (a, b) => (b['last_at'] as String).compareTo(a['last_at'] as String),
        );
    if (convs.isEmpty) return convs;
    final profiles = await _db
        .from('profiles')
        .select('id, display_name, avatar_path')
        .inFilter('id', [for (final c in convs) c['peer_id']]);
    final byId = {for (final p in profiles) p['id']: p};
    for (final c in convs) {
      c['peer'] = byId[c['peer_id']];
    }
    return convs;
  }

  Future<void> _refresh() async {
    final f = _load();
    setState(() => _future = f);
    await f;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Messages')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done && !snap.hasData) {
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
          final convs = snap.data ?? [];
          if (convs.isEmpty) {
            return const Center(
              child: EmptyState(
                icon: Icons.forum_outlined,
                title: 'Aucun message',
                message:
                    'Ouvre le profil d\'un membre et touche « Message » pour lui écrire.',
              ),
            );
          }
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: convs.length,
              itemBuilder: (context, i) {
                final c = convs[i];
                final peer = c['peer'] as Map<String, dynamic>?;
                final n = (peer?['display_name'] as String?)?.trim() ?? '';
                final unread = (c['unread'] as num).toInt();
                final at = DateTime.parse(c['last_at'] as String).toLocal();
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 4,
                  ),
                  leading: Avatar(
                    path: peer?['avatar_path'] as String?,
                    radius: 26,
                    userId: c['peer_id'] as String,
                  ),
                  title: Text(
                    n.isEmpty ? 'Membre' : n,
                    style: text.titleMedium?.copyWith(
                      fontWeight: unread > 0
                          ? FontWeight.w800
                          : FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    '${c['last_from_me'] == true ? 'Toi : ' : ''}${(c['last_body'] as String).isEmpty ? '🎤 Message vocal' : c['last_body']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: unread > 0
                          ? scheme.onSurface
                          : scheme.onSurfaceVariant,
                      fontWeight: unread > 0 ? FontWeight.w600 : null,
                    ),
                  ),
                  trailing: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        timeAgo(at),
                        style: text.labelSmall?.copyWith(
                          color: unread > 0
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                      if (unread > 0) ...[
                        const SizedBox(height: 4),
                        Badge(
                          label: Text('$unread'),
                          backgroundColor: Brand.pink,
                        ),
                      ],
                    ],
                  ),
                  onTap: () async {
                    await openConversation(context, c['peer_id'] as String);
                    if (mounted) _refresh();
                  },
                );
              },
            ),
          );
        },
      ),
    );
  }
}

/// Conversation privée avec un membre, en temps réel.
class ConversationPage extends StatefulWidget {
  const ConversationPage({super.key, required this.peerId});

  final String peerId;

  /// Membre dont la conversation est ouverte à l'écran (pas d'alerte pour lui).
  static String? openPeer;

  @override
  State<ConversationPage> createState() => _ConversationPageState();
}

class _ConversationPageState extends State<ConversationPage> {
  final List<Map<String, dynamic>> _messages =
      []; // du plus récent au plus ancien
  Map<String, dynamic>? _peer;
  bool _loading = true;
  bool _blocked = false; // bloqué dans un sens ou dans l'autre
  RealtimeChannel? _channel;

  @override
  void initState() {
    super.initState();
    ConversationPage.openPeer = widget.peerId;
    _load();
    _channel = _db
        .channel('dm-$_me-${widget.peerId}')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'direct_messages',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'recipient_id',
            value: _me,
          ),
          callback: (payload) {
            final m = payload.newRecord;
            if (m['sender_id'] != widget.peerId || !mounted) return;
            setState(() => _add(m));
            _markRead();
          },
        )
        .subscribe();
  }

  @override
  void dispose() {
    if (ConversationPage.openPeer == widget.peerId) {
      ConversationPage.openPeer = null;
    }
    if (_channel != null) _db.removeChannel(_channel!);
    super.dispose();
  }

  void _add(Map<String, dynamic> m) {
    if (_messages.any((x) => x['id'] == m['id'])) return;
    _messages.insert(0, m);
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait<dynamic>([
        _db
            .from('profiles')
            .select('display_name, avatar_path')
            .eq('id', widget.peerId)
            .maybeSingle(),
        _db
            .from('direct_messages')
            .select()
            .or(
              'and(sender_id.eq.$_me,recipient_id.eq.${widget.peerId}),'
              'and(sender_id.eq.${widget.peerId},recipient_id.eq.$_me)',
            )
            .order('created_at', ascending: false)
            .limit(200),
        _db
            .from('blocks')
            .select('blocked_id')
            .eq('blocker_id', _me)
            .eq('blocked_id', widget.peerId),
      ]);
      if (!mounted) return;
      setState(() {
        _peer = results[0] as Map<String, dynamic>?;
        // Profil invisible = ce membre m'a bloqué (ou a supprimé son compte).
        _blocked = _peer == null || (results[2] as List).isNotEmpty;
        _messages
          ..clear()
          ..addAll(List<Map<String, dynamic>>.from(results[1] as List));
        _loading = false;
      });
      _markRead();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _markRead() {
    _db
        .from('direct_messages')
        .update({'read_at': DateTime.now().toUtc().toIso8601String()})
        .eq('recipient_id', _me)
        .eq('sender_id', widget.peerId)
        .isFilter('read_at', null)
        .then((_) {}, onError: (_) {});
  }

  /// Envoie un message texte et/ou vocal. Renvoie true si réussi.
  Future<bool> _send({String body = '', String? audio, int? seconds}) async {
    try {
      final m = await _db
          .from('direct_messages')
          .insert({
            'sender_id': _me,
            'recipient_id': widget.peerId,
            'body': body,
            'audio_path': audio,
            'audio_seconds': seconds,
          })
          .select()
          .single();
      if (mounted) setState(() => _add(m));
      return true;
    } catch (e) {
      debugPrint('Message privé : $e');
      _toast('Message non envoyé. Réessaie.');
      return false;
    }
  }

  Future<void> _openProfile() async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => UserPage(userId: widget.peerId)));
    _load(); // le membre a peut-être été bloqué entre-temps
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final n = (_peer?['display_name'] as String?)?.trim() ?? '';
    final name = n.isEmpty ? 'Membre' : n;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: InkWell(
          onTap: _peer == null ? null : _openProfile,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
            child: Row(
              children: [
                Avatar(
                  path: _peer?['avatar_path'] as String?,
                  radius: 18,
                  userId: widget.peerId,
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    name,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleMedium,
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          if (_peer != null)
            PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'profile') _openProfile();
                if (v == 'report') {
                  showReportDialog(
                    context,
                    userId: widget.peerId,
                    quote: _messages
                        .where((m) => m['sender_id'] == widget.peerId)
                        .take(3)
                        .map((m) => m['body'] as String)
                        .toList()
                        .reversed
                        .join(' / '),
                  );
                }
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'profile',
                  child: Text('Voir le profil (bloquer)'),
                ),
                PopupMenuItem(
                  value: 'report',
                  child: Text('Signaler la conversation'),
                ),
              ],
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _messages.isEmpty
                  ? Center(
                      child: EmptyState(
                        icon: Icons.waving_hand_outlined,
                        title: 'Dis bonjour à $name',
                        message:
                            'Reste courtois : tout abus peut être signalé.',
                      ),
                    )
                  : ListView.builder(
                      reverse: true,
                      padding: const EdgeInsets.all(12),
                      itemCount: _messages.length,
                      itemBuilder: (context, i) {
                        final m = _messages[i];
                        final mine = m['sender_id'] == _me;
                        if (m['shared_kind'] != null) {
                          final note = m['body'] as String;
                          return Column(
                            crossAxisAlignment: mine
                                ? CrossAxisAlignment.end
                                : CrossAxisAlignment.start,
                            children: [
                              SharedMessageCard(message: m, mine: mine),
                              if (note.isNotEmpty)
                                ChatBubble(
                                  body: note,
                                  at: DateTime.parse(
                                    m['created_at'] as String,
                                  ).toLocal(),
                                  mine: mine,
                                ),
                            ],
                          );
                        }
                        return ChatBubble(
                          body: m['body'] as String,
                          audioPath: m['audio_path'] as String?,
                          audioSeconds: m['audio_seconds'] as int?,
                          at: DateTime.parse(
                            m['created_at'] as String,
                          ).toLocal(),
                          mine: mine,
                          onLongPress: mine
                              ? null
                              : () => showReportDialog(
                                  context,
                                  userId: widget.peerId,
                                  quote: m['body'] as String,
                                ),
                        );
                      },
                    ),
            ),
            if (_blocked)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(16),
                color: scheme.surfaceContainer,
                child: Text(
                  'Tu ne peux pas écrire à ce membre.',
                  textAlign: TextAlign.center,
                  style: text.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              MessageComposer(
                margin: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                hint: 'Écris un message…',
                maxLength: 1000,
                onSendText: (t) => _send(body: t),
                onSendVoice: (path, sec) => _send(audio: path, seconds: sec),
              ),
          ],
        ),
      ),
    );
  }
}

/// Écoute les messages privés reçus et affiche une alerte EN HAUT de l'écran
/// (photo, prénom, début du message), où que l'on soit dans l'app.
/// Toucher l'alerte ouvre la conversation ; elle disparaît seule après 4 s.
RealtimeChannel listenForDirectMessages(BuildContext context) {
  final navigator = Navigator.of(context);
  return _db
      .channel('dm-alerts-$_me')
      .onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: 'direct_messages',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'recipient_id',
          value: _me,
        ),
        callback: (payload) async {
          final m = payload.newRecord;
          final from = m['sender_id'] as String;
          Sounds.notification();
          if (ConversationPage.openPeer == from) return;
          Map<String, dynamic>? p;
          try {
            p = await _db
                .from('profiles')
                .select('display_name, avatar_path')
                .eq('id', from)
                .maybeSingle();
          } catch (_) {}
          final n = (p?['display_name'] as String?)?.trim() ?? '';
          final text = m['body'] as String;
          showTopAlert(
            navigator,
            name: n.isEmpty ? 'Membre' : n,
            avatarPath: p?['avatar_path'] as String?,
            text: text.isNotEmpty
                ? text
                : switch (m['shared_kind']) {
                    'activity' => '📅 T\'a envoyé une activité',
                    'story' => '📸 T\'a envoyé une story',
                    'voice' => '🎧 T\'invite dans un salon vocal',
                    _ => '🎤 Message vocal',
                  },
            onTap: () => navigator.push(
              MaterialPageRoute(builder: (_) => ConversationPage(peerId: from)),
            ),
          );
        },
      )
      .subscribe();
}

OverlayEntry? _currentAlert;

/// Affiche un bandeau en haut de l'écran (remplace le précédent).
void showTopAlert(
  NavigatorState navigator, {
  required String name,
  required String? avatarPath,
  required String text,
  required VoidCallback onTap,
}) {
  final overlay = navigator.overlay;
  if (overlay == null) return;
  _currentAlert?.remove();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _TopAlert(
      name: name,
      avatarPath: avatarPath,
      text: text,
      onTap: () {
        if (entry.mounted) entry.remove();
        if (_currentAlert == entry) _currentAlert = null;
        onTap();
      },
      onDone: () {
        if (entry.mounted) entry.remove();
        if (_currentAlert == entry) _currentAlert = null;
      },
    ),
  );
  _currentAlert = entry;
  overlay.insert(entry);
}

/// Bandeau qui descend du haut de l'écran (style notification de téléphone).
class _TopAlert extends StatefulWidget {
  const _TopAlert({
    required this.name,
    required this.avatarPath,
    required this.text,
    required this.onTap,
    required this.onDone,
  });

  final String name;
  final String? avatarPath;
  final String text;
  final VoidCallback onTap;
  final VoidCallback onDone;

  @override
  State<_TopAlert> createState() => _TopAlertState();
}

class _TopAlertState extends State<_TopAlert>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 300),
  )..forward();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 4), _hide);
  }

  Future<void> _hide() async {
    _timer?.cancel();
    if (!mounted) return;
    await _c.reverse();
    widget.onDone();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: SafeArea(
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, -1.2),
            end: Offset.zero,
          ).animate(CurvedAnimation(parent: _c, curve: Curves.easeOutCubic)),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: GestureDetector(
                  // Glisser vers le haut pour fermer
                  onVerticalDragEnd: (d) {
                    if ((d.primaryVelocity ?? 0) < 0) _hide();
                  },
                  child: Material(
                    color: scheme.surfaceContainerHighest,
                    elevation: 8,
                    shadowColor: Colors.black54,
                    borderRadius: BorderRadius.circular(20),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: widget.onTap,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            Avatar(path: widget.avatarPath, radius: 22),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '💬 ${widget.name}',
                                    style: text.titleMedium,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(
                                    widget.text,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: text.bodyMedium?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Text(
                              'Voir',
                              style: TextStyle(
                                color: scheme.primary,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
