import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../widgets/report_dialog.dart';
import 'chat_page.dart';
import 'user_page.dart';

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

  String get _me => _db.auth.currentUser!.id;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        _db
            .from('activities')
            .select('*, host:profiles!activities_host_id_fkey(display_name)')
            .eq('id', widget.activityId)
            .maybeSingle(),
        _db
            .from('participants')
            .select('user_id, profiles(display_name)')
            .eq('activity_id', widget.activityId)
            .order('joined_at'),
      ]);
      if (!mounted) return;
      setState(() {
        _activity = results[0] as Map<String, dynamic>?;
        _participants = List<Map<String, dynamic>>.from(results[1] as List);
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
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await _db.from('activities').delete().eq('id', widget.activityId);
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      _toast('Impossible de supprimer l\'activité.');
      if (mounted) setState(() => _busy = false);
    }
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
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Activité'),
          actions: [
            if (_activity != null && _activity!['host_id'] != _me)
              PopupMenuButton<void>(
                itemBuilder: (_) => [
                  PopupMenuItem(
                    onTap: () => showReportDialog(
                      context,
                      userId: _activity!['host_id'] as String,
                      activityId: widget.activityId,
                    ),
                    child: const Text('Signaler l\'activité'),
                  ),
                ],
              ),
          ],
        ),
        body: _buildBody(context),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final a = _activity;
    if (a == null) {
      return const Center(child: Text('Cette activité n\'existe plus.'));
    }

    final isHost = a['host_id'] == _me;
    final joined = _participants.any((p) => p['user_id'] == _me);
    final max = a['max_participants'] as int?;
    final count = _participants.length + 1; // +1 = l'organisateur
    final full = max != null && count >= max;
    final when = DateTime.parse(a['starts_at'] as String).toLocal();
    final hostName = (a['host']?['display_name'] as String?)?.trim();
    final text = Theme.of(context).textTheme;

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(a['title'] as String, style: text.headlineSmall),
        const SizedBox(height: 16),
        _info(
          Icons.event,
          'Le ${when.day}/${when.month}/${when.year} à ${when.hour}h${when.minute.toString().padLeft(2, '0')}',
        ),
        _info(Icons.place, '${a['place_name']}, ${a['city']}'),
        InkWell(
          onTap: isHost ? null : () => _openUser(a['host_id'] as String),
          child: _info(
            Icons.person,
            'Organisé par ${hostName?.isNotEmpty == true ? hostName : 'un membre'}',
          ),
        ),
        _info(
          Icons.group,
          max == null ? '$count inscrit(s)' : '$count / $max places prises',
        ),
        if ((a['description'] as String).isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(a['description'] as String),
        ],
        const SizedBox(height: 24),
        if (isHost || joined) ...[
          FilledButton.icon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => ChatPage(
                  activityId: widget.activityId,
                  title: a['title'] as String,
                ),
              ),
            ),
            icon: const Icon(Icons.chat_bubble_outline),
            label: const Text('Discussion'),
          ),
          const SizedBox(height: 12),
        ],
        if (isHost)
          OutlinedButton.icon(
            onPressed: _busy ? null : _delete,
            icon: const Icon(Icons.delete_outline),
            label: const Text('Supprimer l\'activité'),
          )
        else if (joined)
          OutlinedButton(
            onPressed: _busy ? null : _leave,
            child: const Text('Quitter l\'activité'),
          )
        else
          FilledButton(
            onPressed: _busy || full ? null : _join,
            child: Text(full ? 'Complet' : 'Je participe'),
          ),
        const SizedBox(height: 24),
        Text('Participants', style: text.titleMedium),
        const SizedBox(height: 8),
        if (_participants.isEmpty)
          const Text('Personne pour l\'instant.')
        else
          for (final p in _participants)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const CircleAvatar(child: Icon(Icons.person)),
              title: Text(_name(p)),
              onTap: p['user_id'] == _me
                  ? null
                  : () => _openUser(p['user_id'] as String),
            ),
      ],
    );
  }

  Future<void> _openUser(String userId) async {
    final changed = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => UserPage(userId: userId)));
    if (changed == true) _changed = true;
  }

  String _name(Map<String, dynamic> p) {
    final n = (p['profiles']?['display_name'] as String?)?.trim();
    return (n == null || n.isEmpty) ? 'Membre' : n;
  }

  Widget _info(IconData icon, String label) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(
      children: [
        Icon(icon, size: 20),
        const SizedBox(width: 12),
        Expanded(child: Text(label)),
      ],
    ),
  );
}
