import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/photos.dart';
import '../theme.dart';

// ---------- Dates ----------

final _day = DateFormat('EEE d MMM', 'fr_FR');
final _dayLong = DateFormat('EEEE d MMMM', 'fr_FR');
final _time = DateFormat('HH:mm', 'fr_FR');

String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// « Aujourd'hui · 18:30 », « Demain · 09:00 », « Sam. 20 déc. · 14:00 »
String formatWhen(DateTime d, {bool long = false}) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = day.difference(today).inDays;
  final label = switch (diff) {
    0 => 'Aujourd\'hui',
    1 => 'Demain',
    _ => _cap((long ? _dayLong : _day).format(d)),
  };
  return '$label · ${_time.format(d)}';
}

// ---------- Couverture d'une activité ----------

/// Icône devinée à partir du titre, pour les activités sans photo.
IconData activityIcon(String title) {
  final t = title.toLowerCase();
  bool has(List<String> words) => words.any(t.contains);
  if (has(['foot', 'soccer', 'five'])) return Icons.sports_soccer;
  if (has(['basket'])) return Icons.sports_basketball;
  if (has(['tennis', 'padel', 'badminton', 'ping'])) return Icons.sports_tennis;
  if (has(['course', 'running', 'jogging', 'run '])) {
    return Icons.directions_run;
  }
  if (has(['vélo', 'velo', 'bike', 'cyclisme'])) return Icons.directions_bike;
  if (has(['rando', 'balade', 'marche', 'trek'])) return Icons.hiking;
  if (has(['yoga', 'médit', 'medit'])) return Icons.self_improvement;
  if (has(['muscu', 'gym', 'sport', 'fitness'])) return Icons.fitness_center;
  if (has(['nage', 'piscine', 'natation', 'plage'])) return Icons.pool;
  if (has(['verre', 'bar', 'apéro', 'apero', 'bière', 'biere'])) {
    return Icons.local_bar;
  }
  if (has(['café', 'cafe', 'brunch', 'thé'])) return Icons.local_cafe;
  if (has(['resto', 'dîner', 'diner', 'déj', 'dej', 'manger', 'pique'])) {
    return Icons.restaurant;
  }
  if (has(['ciné', 'cine', 'film'])) return Icons.movie;
  if (has(['concert', 'musique', 'soirée', 'soiree', 'danse'])) {
    return Icons.music_note;
  }
  if (has(['jeu', 'jeux', 'board', 'cartes', 'échecs', 'echecs'])) {
    return Icons.casino;
  }
  if (has(['expo', 'musée', 'musee', 'visite'])) return Icons.museum;
  if (has(['lecture', 'livre', 'book'])) return Icons.menu_book;
  if (has(['code', 'tech', 'hack'])) return Icons.code;
  return Icons.auto_awesome;
}

/// Photo de l'activité, ou un dégradé coloré avec une icône.
class ActivityCover extends StatelessWidget {
  const ActivityCover({
    super.key,
    required this.id,
    required this.title,
    this.photoPath,
    this.iconSize = 48,
  });

  final String id;
  final String title;
  final String? photoPath;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final fallback = DecoratedBox(
      decoration: BoxDecoration(gradient: Brand.coverFor(id)),
      child: Center(
        child: Icon(
          activityIcon(title),
          size: iconSize,
          color: Colors.white.withValues(alpha: 0.9),
        ),
      ),
    );
    final p = photoPath;
    if (p == null) return fallback;
    return Image.network(
      photoUrl(p),
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) => fallback,
      frameBuilder: (_, child, frame, sync) => sync || frame != null
          ? child
          : Stack(fit: StackFit.expand, children: [fallback]),
    );
  }
}

// ---------- Petits éléments ----------

/// Petite pastille texte + icône (lieu, places…).
class InfoPill extends StatelessWidget {
  const InfoPill({
    super.key,
    required this.icon,
    required this.label,
    this.onDark = false,
  });

  final IconData icon;
  final String label;
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = onDark ? Colors.white : scheme.onSurfaceVariant;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: onDark
            ? Colors.black.withValues(alpha: 0.35)
            : scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(100),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: fg),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Ligne d'information avec icône dans une bulle colorée.
class InfoRow extends StatelessWidget {
  const InfoRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.leading,
    this.onTap,
    this.padding = const EdgeInsets.symmetric(vertical: 8),
  });

  final EdgeInsets padding;
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? leading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: padding,
        child: Row(
          children: [
            leading ??
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, color: scheme.primary, size: 22),
                ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: text.titleMedium),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: text.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            if (onTap != null)
              Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

/// Bouton principal avec dégradé de la marque.
class GradientButton extends StatelessWidget {
  const GradientButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !loading;
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 200),
      opacity: enabled ? 1 : 0.55,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: Brand.gradient,
          borderRadius: BorderRadius.circular(16),
          boxShadow: enabled
              ? [
                  BoxShadow(
                    color: Brand.violet.withValues(alpha: 0.35),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ]
              : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: enabled ? onPressed : null,
            borderRadius: BorderRadius.circular(16),
            child: SizedBox(
              height: 56,
              child: Center(
                child: loading
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: Colors.white,
                        ),
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (icon != null) ...[
                            Icon(icon, color: Colors.white, size: 20),
                            const SizedBox(width: 8),
                          ],
                          Text(
                            label,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Logo JMAP : pastille en dégradé avec un repère.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 72});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: Brand.gradient,
        borderRadius: BorderRadius.circular(size * 0.3),
        boxShadow: [
          BoxShadow(
            color: Brand.pink.withValues(alpha: 0.35),
            blurRadius: 30,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Icon(Icons.place_rounded, color: Colors.white, size: size * 0.5),
    );
  }
}

/// État vide ou erreur, centré, avec illustration.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.action,
  });

  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 96,
            height: 96,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.10),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 44, color: scheme.primary),
          ),
          const SizedBox(height: 20),
          Text(title, style: text.titleLarge, textAlign: TextAlign.center),
          if (message != null) ...[
            const SizedBox(height: 8),
            Text(
              message!,
              textAlign: TextAlign.center,
              style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
          if (action != null) ...[const SizedBox(height: 24), action!],
        ],
      ),
    );
  }
}

/// Titre de section.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.label, {super.key, this.trailing});

  final String label;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: Theme.of(context).textTheme.titleLarge),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// « à l'instant », « il y a 5 min », « il y a 3 h », « il y a 2 j », puis la date.
String timeAgo(DateTime d) {
  final diff = DateTime.now().difference(d);
  if (diff.inMinutes < 1) return 'à l\'instant';
  if (diff.inMinutes < 60) return 'il y a ${diff.inMinutes} min';
  if (diff.inHours < 24) return 'il y a ${diff.inHours} h';
  if (diff.inDays < 7) return 'il y a ${diff.inDays} j';
  return '${d.day}/${d.month}/${d.year}';
}

/// Icône d'en-tête (notifications, messages) toujours visible, sans fond,
/// avec une pastille rouge et le nombre de non-lus par-dessus.
class HeaderIconButton extends StatelessWidget {
  const HeaderIconButton({
    super.key,
    required this.icon,
    required this.count,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final int count;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Padding(
          padding: const EdgeInsets.all(4),
          child: RoundGradientButton(
            icon: icon,
            tooltip: tooltip,
            onPressed: onPressed,
          ),
        ),
        if (count > 0)
          Positioned(
            right: -2,
            top: -2,
            child: IgnorePointer(
              child: Container(
                constraints: const BoxConstraints(minWidth: 20),
                height: 20,
                padding: const EdgeInsets.symmetric(horizontal: 5),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFFFF3B30),
                  borderRadius: BorderRadius.circular(100),
                  border: Border.all(color: scheme.surface, width: 2),
                ),
                child: Text(
                  count > 99 ? '99+' : '$count',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    height: 1,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Bouton rond en dégradé violet → rose, icône blanche : bien visible
/// en mode clair comme en mode sombre.
class RoundGradientButton extends StatelessWidget {
  const RoundGradientButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 44,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: Brand.gradient,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: Brand.violet.withValues(alpha: 0.35),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onPressed,
            child: Icon(icon, color: Colors.white, size: size * 0.52),
          ),
        ),
      ),
    );
  }
}
