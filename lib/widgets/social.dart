import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme.dart';
import 'ui.dart';

/// Partage une activité via la feuille de partage du téléphone
/// (WhatsApp, SMS, Instagram…). Sur le web : partage du navigateur ou copie.
Future<void> shareActivity(BuildContext context, Map<String, dynamic> a) async {
  final when = DateTime.parse(a['starts_at'] as String).toLocal();
  final text =
      '${a['title']}\n'
      '📅 ${formatWhen(when, long: true)}\n'
      '📍 ${a['place_name']}, ${a['city']}\n\n'
      'Rejoins-moi sur JMAP pour y participer !';
  final box = context.findRenderObject() as RenderBox?;
  await SharePlus.instance.share(
    ShareParams(
      text: text,
      subject: a['title'] as String,
      // Requis sur iPad pour positionner la fenêtre de partage
      sharePositionOrigin: box == null
          ? null
          : box.localToGlobal(Offset.zero) & box.size,
    ),
  );
}

/// Bouton « J'aime » avec compteur. Mise à jour immédiate à l'écran,
/// annulée si le serveur refuse.
class LikeButton extends StatefulWidget {
  const LikeButton({
    super.key,
    required this.activityId,
    required this.liked,
    required this.count,
    this.onChanged,
    this.compact = false,
  });

  final String activityId;
  final bool liked;
  final int count;
  final void Function(bool liked, int count)? onChanged;
  final bool compact;

  @override
  State<LikeButton> createState() => _LikeButtonState();
}

class _LikeButtonState extends State<LikeButton> {
  late bool _liked = widget.liked;
  late int _count = widget.count;
  bool _busy = false;

  @override
  void didUpdateWidget(LikeButton old) {
    super.didUpdateWidget(old);
    if (!_busy && (old.liked != widget.liked || old.count != widget.count)) {
      _liked = widget.liked;
      _count = widget.count;
    }
  }

  Future<void> _toggle() async {
    if (_busy) return;
    final db = Supabase.instance.client;
    final me = db.auth.currentUser!.id;
    final was = _liked;
    setState(() {
      _busy = true;
      _liked = !was;
      _count += was ? -1 : 1;
    });
    try {
      if (was) {
        await db
            .from('activity_likes')
            .delete()
            .eq('activity_id', widget.activityId)
            .eq('user_id', me);
      } else {
        await db.from('activity_likes').insert({
          'activity_id': widget.activityId,
          'user_id': me,
        });
      }
      widget.onChanged?.call(_liked, _count);
    } catch (_) {
      if (mounted) {
        setState(() {
          _liked = was;
          _count += was ? 1 : -1;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SocialAction(
      tooltip: _liked ? 'Je n\'aime plus' : 'J\'aime',
      onTap: _toggle,
      icon: AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        transitionBuilder: (child, anim) => ScaleTransition(
          scale: Tween(
            begin: 0.4,
            end: 1.0,
          ).animate(CurvedAnimation(parent: anim, curve: Curves.elasticOut)),
          child: child,
        ),
        child: Icon(
          _liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
          key: ValueKey(_liked),
          color: _liked ? Brand.pink : null,
          size: widget.compact ? 20 : 24,
        ),
      ),
      label: _count > 0 ? '$_count' : (widget.compact ? null : 'J\'aime'),
      compact: widget.compact,
    );
  }
}

/// Bouton d'action discret (icône + texte), utilisé pour j'aime / commenter / partager.
class SocialAction extends StatelessWidget {
  const SocialAction({
    super.key,
    required this.icon,
    required this.onTap,
    required this.tooltip,
    this.label,
    this.compact = false,
  });

  final Widget icon;
  final String? label;
  final String tooltip;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(100),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 8 : 12,
            vertical: compact ? 6 : 8,
          ),
          child: IconTheme.merge(
            data: IconThemeData(
              color: scheme.onSurfaceVariant,
              size: compact ? 20 : 24,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                icon,
                if (label != null) ...[
                  const SizedBox(width: 6),
                  Text(
                    label!,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: compact ? 13 : 14,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
