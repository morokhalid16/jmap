import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'ui.dart';

SupabaseClient get _db => Supabase.instance.client;

/// Nombre d'abonnés et d'abonnements d'un membre.
class FollowStats extends StatelessWidget {
  const FollowStats({
    super.key,
    required this.followers,
    required this.following,
  });

  final int followers;
  final int following;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    Widget stat(int n, String label) => Column(
      children: [
        Text('$n', style: text.titleLarge),
        Text(
          label,
          style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ],
    );
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        stat(followers, followers > 1 ? 'abonnés' : 'abonné'),
        Container(
          width: 1,
          height: 28,
          margin: const EdgeInsets.symmetric(horizontal: 28),
          color: scheme.outlineVariant,
        ),
        stat(following, following > 1 ? 'abonnements' : 'abonnement'),
      ],
    );
  }
}

/// Charge les compteurs d'un membre et si je le suis.
Future<({int followers, int following, bool iFollow})> loadFollowInfo(
  String userId,
) async {
  final me = _db.auth.currentUser!.id;
  final results = await Future.wait([
    _db
        .from('follows')
        .select('follower_id')
        .eq('followed_id', userId)
        .count(CountOption.exact),
    _db
        .from('follows')
        .select('followed_id')
        .eq('follower_id', userId)
        .count(CountOption.exact),
  ]);
  final followers = results[0];
  return (
    followers: followers.count,
    following: results[1].count,
    iFollow: followers.data.any((f) => f['follower_id'] == me),
  );
}

/// Bouton « Suivre » / « Abonné ». Mise à jour immédiate, annulée si le serveur refuse.
class FollowButton extends StatefulWidget {
  const FollowButton({
    super.key,
    required this.userId,
    required this.following,
    this.onChanged,
  });

  final String userId;
  final bool following;
  final ValueChanged<bool>? onChanged;

  @override
  State<FollowButton> createState() => _FollowButtonState();
}

class _FollowButtonState extends State<FollowButton> {
  late bool _following = widget.following;
  bool _busy = false;

  @override
  void didUpdateWidget(FollowButton old) {
    super.didUpdateWidget(old);
    if (!_busy && old.following != widget.following) {
      _following = widget.following;
    }
  }

  Future<void> _toggle() async {
    final me = _db.auth.currentUser!.id;
    final was = _following;
    setState(() {
      _busy = true;
      _following = !was;
    });
    widget.onChanged?.call(!was);
    try {
      if (was) {
        await _db
            .from('follows')
            .delete()
            .eq('follower_id', me)
            .eq('followed_id', widget.userId);
      } else {
        await _db.from('follows').insert({
          'follower_id': me,
          'followed_id': widget.userId,
        });
      }
    } catch (_) {
      if (mounted) setState(() => _following = was);
      widget.onChanged?.call(was);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_following) {
      return OutlinedButton.icon(
        onPressed: _busy ? null : _toggle,
        icon: const Icon(Icons.check_rounded, size: 18),
        label: const Text('Abonné'),
      );
    }
    return GradientButton(
      label: 'Suivre',
      icon: Icons.person_add_alt_1_rounded,
      onPressed: _busy ? null : _toggle,
    );
  }
}
