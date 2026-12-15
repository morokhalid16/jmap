import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../widgets/report_dialog.dart';

/// Profil d'un autre membre : bio, centres d'intérêt, bloquer / signaler.
/// Renvoie `true` si le blocage a changé.
class UserPage extends StatefulWidget {
  const UserPage({super.key, required this.userId});

  final String userId;

  @override
  State<UserPage> createState() => _UserPageState();
}

class _UserPageState extends State<UserPage> {
  final _db = Supabase.instance.client;
  Map<String, dynamic>? _profile;
  bool _blocked = false;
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
      final results = await Future.wait<dynamic>([
        _db
            .from('profiles')
            .select('display_name, bio, interests')
            .eq('id', widget.userId)
            .maybeSingle(),
        _db
            .from('blocks')
            .select('blocked_id')
            .eq('blocker_id', _me)
            .eq('blocked_id', widget.userId),
      ]);
      if (!mounted) return;
      setState(() {
        _profile = results[0] as Map<String, dynamic>?;
        _blocked = (results[1] as List).isNotEmpty;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _toggleBlock() async {
    if (!_blocked) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Bloquer ce membre ?'),
          content: const Text(
            'Tu ne verras plus ses activités ni ses messages, et il ne verra plus ton profil ni tes activités.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Annuler'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Bloquer'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() => _busy = true);
    try {
      if (_blocked) {
        await _db
            .from('blocks')
            .delete()
            .eq('blocker_id', _me)
            .eq('blocked_id', widget.userId);
      } else {
        await _db.from('blocks').insert({
          'blocker_id': _me,
          'blocked_id': widget.userId,
        });
      }
      _changed = true;
      if (mounted) setState(() => _blocked = !_blocked);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Une erreur est survenue. Réessaie.')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Profil')),
        body: _buildBody(context),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    final p = _profile;
    if (p == null) {
      return const Center(child: Text('Ce profil n\'est pas disponible.'));
    }
    final text = Theme.of(context).textTheme;
    final name = (p['display_name'] as String).trim();
    final bio = (p['bio'] as String).trim();
    final interests = List<String>.from(p['interests'] as List);

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const Center(
          child: CircleAvatar(radius: 40, child: Icon(Icons.person, size: 40)),
        ),
        const SizedBox(height: 16),
        Text(
          name.isEmpty ? 'Membre' : name,
          textAlign: TextAlign.center,
          style: text.headlineSmall,
        ),
        if (bio.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(bio, textAlign: TextAlign.center),
        ],
        if (interests.isNotEmpty) ...[
          const SizedBox(height: 16),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [for (final i in interests) Chip(label: Text(i))],
          ),
        ],
        if (widget.userId != _me) ...[
          const SizedBox(height: 32),
          OutlinedButton.icon(
            onPressed: _busy ? null : _toggleBlock,
            icon: Icon(_blocked ? Icons.lock_open : Icons.block),
            label: Text(_blocked ? 'Débloquer' : 'Bloquer'),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () => showReportDialog(context, userId: widget.userId),
            icon: const Icon(Icons.flag_outlined),
            label: const Text('Signaler ce profil'),
          ),
        ],
      ],
    );
  }
}
