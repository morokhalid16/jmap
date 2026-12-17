import 'package:flutter/material.dart';

import '../services/photos.dart';
import '../services/presence.dart';
import '../theme.dart';

/// Photo de profil ronde, ou une icône si le membre n'en a pas.
/// Avec [userId], un point vert s'affiche quand ce membre est connecté.
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.path, this.radius = 20, this.userId});

  final String? path;
  final double radius;
  final String? userId;

  @override
  Widget build(BuildContext context) {
    final p = path;
    final avatar = CircleAvatar(
      radius: radius,
      foregroundImage: p == null ? null : NetworkImage(photoUrl(p)),
      onForegroundImageError: p == null ? null : (_, _) {},
      child: Icon(Icons.person, size: radius),
    );
    final id = userId;
    if (id == null) return avatar;
    final dot = (radius * 0.55).clamp(10.0, 22.0);
    return ValueListenableBuilder<Set<String>>(
      valueListenable: OnlineUsers.ids,
      builder: (context, online, child) => Stack(
        clipBehavior: Clip.none,
        children: [
          child!,
          if (online.contains(id))
            Positioned(
              right: radius * 0.02,
              bottom: radius * 0.02,
              child: Tooltip(
                message: 'En ligne',
                child: Container(
                  width: dot,
                  height: dot,
                  decoration: BoxDecoration(
                    color: const Color(0xFF22C55E),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Theme.of(context).colorScheme.surface,
                      width: dot > 14 ? 3 : 2,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      child: avatar,
    );
  }
}

/// En-tête de profil : bandeau en dégradé et grande photo qui le chevauche.
/// [onEdit] affiche un bouton appareil photo sur la photo.
class ProfileHeader extends StatelessWidget {
  const ProfileHeader({
    super.key,
    required this.path,
    this.onEdit,
    this.busy = false,
    this.userId,
  });

  final String? path;
  final String? userId;
  final VoidCallback? onEdit;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 190,
      child: Stack(
        alignment: Alignment.topCenter,
        children: [
          Container(
            height: 120,
            decoration: BoxDecoration(
              color: scheme.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(28),
            ),
          ),
          Positioned(
            top: 60,
            child: Stack(
              children: [
                Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    shape: BoxShape.circle,
                  ),
                  child: Avatar(path: path, radius: 58, userId: userId),
                ),
                if (busy)
                  const Positioned.fill(
                    child: Padding(
                      padding: EdgeInsets.all(5),
                      child: CircularProgressIndicator(strokeWidth: 3),
                    ),
                  ),
                if (onEdit != null)
                  Positioned(
                    right: 4,
                    bottom: 4,
                    child: Material(
                      shape: const CircleBorder(),
                      color: Brand.violet,
                      elevation: 3,
                      child: IconButton(
                        tooltip: 'Changer la photo',
                        onPressed: busy ? null : onEdit,
                        icon: const Icon(
                          Icons.photo_camera_rounded,
                          color: Colors.white,
                          size: 20,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
