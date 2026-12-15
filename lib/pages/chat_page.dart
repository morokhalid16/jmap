import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme.dart';
import '../widgets/report_dialog.dart';
import 'user_page.dart';

/// Discussion d'une activité, en temps réel. Réservée aux participants et à l'organisateur
/// (les règles RLS de la table `messages` l'imposent côté serveur).
class ChatPage extends StatefulWidget {
  const ChatPage({super.key, required this.activityId, required this.title});

  final String activityId;
  final String title;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _db = Supabase.instance.client;
  final _input = TextEditingController();
  late final Stream<List<Map<String, dynamic>>> _messages;
  final Map<String, String> _names = {};
  final Set<String> _pendingNames = {};
  Set<String> _blocked = {};
  bool _sending = false;

  String get _me => _db.auth.currentUser!.id;

  @override
  void initState() {
    super.initState();
    _messages = _db
        .from('messages')
        .stream(primaryKey: ['id'])
        .eq('activity_id', widget.activityId)
        .order('created_at', ascending: false)
        .limit(200);
    _loadBlocked();
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _loadBlocked() async {
    try {
      final rows = await _db
          .from('blocks')
          .select('blocked_id')
          .eq('blocker_id', _me);
      if (mounted) {
        setState(
          () => _blocked = {for (final r in rows) r['blocked_id'] as String},
        );
      }
    } catch (_) {
      // Pas bloquant : on affiche simplement tous les messages.
    }
  }

  /// Va chercher les prénoms des auteurs qu'on ne connaît pas encore.
  void _fetchNames(Iterable<String> ids) {
    final missing = ids
        .where((id) => !_names.containsKey(id) && !_pendingNames.contains(id))
        .toSet();
    if (missing.isEmpty) return;
    _pendingNames.addAll(missing);
    unawaited(() async {
      try {
        final rows = await _db
            .from('profiles')
            .select('id, display_name')
            .inFilter('id', missing.toList());
        if (!mounted) return;
        setState(() {
          for (final r in rows) {
            final n = (r['display_name'] as String).trim();
            _names[r['id'] as String] = n.isEmpty ? 'Membre' : n;
          }
        });
      } catch (_) {
        // On réessaiera au prochain message.
      } finally {
        _pendingNames.removeAll(missing);
      }
    }());
  }

  Future<void> _send() async {
    final body = _input.text.trim();
    if (body.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await _db.from('messages').insert({
        'activity_id': widget.activityId,
        'user_id': _me,
        'body': body,
      });
      _input.clear();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Message non envoyé. Réessaie.')),
        );
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _messageActions(String author, String body) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: Text('Voir le profil de ${_names[author] ?? 'ce membre'}'),
              onTap: () => Navigator.pop(ctx, 'profile'),
            ),
            ListTile(
              leading: const Icon(Icons.flag_outlined),
              title: const Text('Signaler ce message'),
              onTap: () => Navigator.pop(ctx, 'report'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (action == 'profile') {
      await Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => UserPage(userId: author)));
      _loadBlocked(); // au cas où le membre vient d'être bloqué
    } else if (action == 'report') {
      await showReportDialog(
        context,
        userId: author,
        activityId: widget.activityId,
        quote: body,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title, overflow: TextOverflow.ellipsis),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: StreamBuilder<List<Map<String, dynamic>>>(
                stream: _messages,
                builder: (context, snap) {
                  if (snap.hasError) {
                    return const Center(
                      child: Text('Impossible de charger la discussion.'),
                    );
                  }
                  if (!snap.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final msgs = snap.data!
                      .where((m) => !_blocked.contains(m['user_id']))
                      .toList();
                  if (msgs.isEmpty) {
                    return const Center(
                      child: Text('Lance la conversation 👋'),
                    );
                  }
                  _fetchNames(msgs.map((m) => m['user_id'] as String));
                  return ListView.builder(
                    reverse: true, // le plus récent en bas
                    padding: const EdgeInsets.all(12),
                    itemCount: msgs.length,
                    itemBuilder: (context, i) {
                      final m = msgs[i];
                      final author = m['user_id'] as String;
                      // Affiche le prénom seulement quand l'auteur change.
                      final showName =
                          author != _me &&
                          (i == msgs.length - 1 ||
                              msgs[i + 1]['user_id'] != author);
                      return _Bubble(
                        body: m['body'] as String,
                        at: DateTime.parse(m['created_at'] as String).toLocal(),
                        mine: author == _me,
                        name: showName ? (_names[author] ?? '…') : null,
                        onLongPress: author == _me
                            ? null
                            : () =>
                                  _messageActions(author, m['body'] as String),
                      );
                    },
                  );
                },
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _input,
                      maxLength: 1000,
                      minLines: 1,
                      maxLines: 5,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        hintText: 'Écris un message…',
                        counterText: '',
                        border: InputBorder.none,
                      ),
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Envoyer',
                    onPressed: _sending ? null : _send,
                    icon: const Icon(Icons.send),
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

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.body,
    required this.at,
    required this.mine,
    this.name,
    this.onLongPress,
  });

  final String body;
  final DateTime at;
  final bool mine;
  final String? name;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: mine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          if (name != null)
            Padding(
              padding: const EdgeInsets.only(left: 8, top: 8, bottom: 2),
              child: Text(name!, style: text.labelSmall),
            ),
          GestureDetector(
            onLongPress: onLongPress,
            child: Container(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.of(context).size.width * 0.75,
              ),
              margin: const EdgeInsets.symmetric(vertical: 2),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                gradient: mine ? Brand.gradient : null,
                color: mine ? null : colors.surfaceContainerLow,
                border: mine ? null : Border.all(color: colors.outlineVariant),
                // Coin « pointe » du côté de l'auteur
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(20),
                  topRight: const Radius.circular(20),
                  bottomLeft: Radius.circular(mine ? 20 : 6),
                  bottomRight: Radius.circular(mine ? 6 : 20),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    body,
                    style: TextStyle(
                      color: mine ? colors.onPrimary : colors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${at.hour}h${at.minute.toString().padLeft(2, '0')}',
                    style: text.labelSmall?.copyWith(
                      color: (mine ? colors.onPrimary : colors.onSurface)
                          .withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
