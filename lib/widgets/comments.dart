import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../pages/user_page.dart';
import 'avatar.dart';
import 'report_dialog.dart';
import 'ui.dart';

/// Commentaires publics d'une activité : liste + champ pour écrire.
/// Appui long sur un commentaire : voir le profil, signaler ou supprimer.
class CommentsSection extends StatefulWidget {
  const CommentsSection({
    super.key,
    required this.activityId,
    required this.hostId,
    this.onCountChanged,
    this.focusNode,
  });

  final String activityId;
  final String hostId;
  final ValueChanged<int>? onCountChanged;

  /// Permet au bouton « Commenter » de placer le curseur dans le champ.
  final FocusNode? focusNode;

  @override
  State<CommentsSection> createState() => _CommentsSectionState();
}

class _CommentsSectionState extends State<CommentsSection> {
  static const _pageSize = 20;

  final _db = Supabase.instance.client;
  final _input = TextEditingController();
  List<Map<String, dynamic>> _comments = [];
  Set<String> _blocked = {};
  bool _loading = true;
  bool _sending = false;
  bool _showAll = false;

  String get _me => _db.auth.currentUser!.id;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait<dynamic>([
        _db
            .from('activity_comments')
            .select(
              'id, user_id, body, created_at, profiles(display_name, avatar_path)',
            )
            .eq('activity_id', widget.activityId)
            .order('created_at')
            .limit(200),
        _db.from('blocks').select('blocked_id').eq('blocker_id', _me),
      ]);
      if (!mounted) return;
      setState(() {
        _blocked = {
          for (final b in results[1] as List) b['blocked_id'] as String,
        };
        _comments = List<Map<String, dynamic>>.from(
          results[0] as List,
        ).where((c) => !_blocked.contains(c['user_id'])).toList();
        _loading = false;
      });
      widget.onCountChanged?.call(_comments.length);
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _send() async {
    final body = _input.text.trim();
    if (body.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      await _db.from('activity_comments').insert({
        'activity_id': widget.activityId,
        'user_id': _me,
        'body': body,
      });
      _input.clear();
      FocusManager.instance.primaryFocus?.unfocus();
      _showAll = true;
      await _load();
    } catch (_) {
      _toast('Commentaire non envoyé. Réessaie.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _actions(Map<String, dynamic> c) async {
    final author = c['user_id'] as String;
    final mine = author == _me;
    final canDelete = mine || widget.hostId == _me;
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!mine)
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: const Text('Voir le profil'),
                onTap: () => Navigator.pop(ctx, 'profile'),
              ),
            if (!mine)
              ListTile(
                leading: const Icon(Icons.flag_outlined),
                title: const Text('Signaler ce commentaire'),
                onTap: () => Navigator.pop(ctx, 'report'),
              ),
            if (canDelete)
              ListTile(
                leading: Icon(
                  Icons.delete_outline,
                  color: Theme.of(ctx).colorScheme.error,
                ),
                title: Text(
                  'Supprimer le commentaire',
                  style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                ),
                onTap: () => Navigator.pop(ctx, 'delete'),
              ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'profile':
        await Navigator.of(
          context,
        ).push(MaterialPageRoute(builder: (_) => UserPage(userId: author)));
        _load(); // au cas où le membre vient d'être bloqué
      case 'report':
        await showReportDialog(
          context,
          userId: author,
          activityId: widget.activityId,
          quote: c['body'] as String,
        );
      case 'delete':
        try {
          await _db.from('activity_comments').delete().eq('id', c['id']);
          await _load();
        } catch (_) {
          _toast('Impossible de supprimer le commentaire.');
        }
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final hidden = _showAll
        ? 0
        : (_comments.length - _pageSize).clamp(0, 1 << 30);
    final visible = _comments.skip(hidden).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(
          'Commentaires',
          trailing: Text(
            '${_comments.length}',
            style: text.titleMedium?.copyWith(color: scheme.primary),
          ),
        ),
        if (_loading)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_comments.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'Pas encore de commentaire. Une question ? Pose-la ici !',
              style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
          )
        else ...[
          if (hidden > 0)
            TextButton(
              onPressed: () => setState(() => _showAll = true),
              child: Text('Voir les $hidden commentaires précédents'),
            ),
          for (final c in visible)
            _CommentTile(
              comment: c,
              isHost: c['user_id'] == widget.hostId,
              mine: c['user_id'] == _me,
              onLongPress: () => _actions(c),
            ),
        ],
        const SizedBox(height: 12),
        // Champ de saisie
        Container(
          padding: const EdgeInsets.only(left: 16, right: 6),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(100),
            border: Border.all(color: scheme.outlineVariant),
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  focusNode: widget.focusNode,
                  maxLength: 500,
                  minLines: 1,
                  maxLines: 4,
                  textCapitalization: TextCapitalization.sentences,
                  onSubmitted: (_) => _send(),
                  decoration: const InputDecoration(
                    hintText: 'Ajouter un commentaire…',
                    counterText: '',
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(vertical: 14),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Publier',
                onPressed: _sending ? null : _send,
                icon: _sending
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(Icons.send_rounded, color: scheme.primary),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CommentTile extends StatelessWidget {
  const _CommentTile({
    required this.comment,
    required this.isHost,
    required this.mine,
    required this.onLongPress,
  });

  final Map<String, dynamic> comment;
  final bool isHost;
  final bool mine;
  final VoidCallback onLongPress;

  String _ago(DateTime d) {
    final diff = DateTime.now().difference(d);
    if (diff.inMinutes < 1) return 'à l\'instant';
    if (diff.inMinutes < 60) return 'il y a ${diff.inMinutes} min';
    if (diff.inHours < 24) return 'il y a ${diff.inHours} h';
    if (diff.inDays < 7) return 'il y a ${diff.inDays} j';
    return '${d.day}/${d.month}/${d.year}';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final p = comment['profiles'] as Map<String, dynamic>?;
    final n = (p?['display_name'] as String?)?.trim() ?? '';
    final name = mine ? 'Toi' : (n.isEmpty ? 'Membre' : n);
    final at = DateTime.parse(comment['created_at'] as String).toLocal();

    return InkWell(
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Avatar(path: p?['avatar_path'] as String?, radius: 18),
            const SizedBox(width: 12),
            Expanded(
              child: Container(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainer,
                  borderRadius: const BorderRadius.only(
                    topRight: Radius.circular(18),
                    bottomLeft: Radius.circular(18),
                    bottomRight: Radius.circular(18),
                    topLeft: Radius.circular(6),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            name,
                            overflow: TextOverflow.ellipsis,
                            style: text.labelLarge?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        if (isHost) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(100),
                            ),
                            child: Text(
                              'Organisateur',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w700,
                                color: scheme.primary,
                              ),
                            ),
                          ),
                        ],
                        const Spacer(),
                        Text(
                          _ago(at),
                          style: text.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(comment['body'] as String, style: text.bodyMedium),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
