import 'package:flutter/material.dart';

import '../services/photos.dart';
import '../theme.dart';

/// Photo de profil ronde, ou une icône si le membre n'en a pas.
class Avatar extends StatelessWidget {
  const Avatar({super.key, required this.path, this.radius = 20});

  final String? path;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final p = path;
    return CircleAvatar(
      radius: radius,
      foregroundImage: p == null ? null : NetworkImage(photoUrl(p)),
      onForegroundImageError: p == null ? null : (_, _) {},
      child: Icon(Icons.person, size: radius),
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
  });

  final String? path;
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
              gradient: Brand.gradient,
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
                  child: Avatar(path: path, radius: 58),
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
