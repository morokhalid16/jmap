import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

/// Petit « ding » pour les nouvelles notifications et les nouveaux messages.
/// Sur le web, le navigateur n'autorise le son qu'après un premier clic dans la page.
class Sounds {
  static AudioPlayer? _player;
  static DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);

  static Future<void> notification() async {
    // Pas plus d'un son toutes les 1,5 s (plusieurs notifs d'un coup = un seul ding)
    final now = DateTime.now();
    if (now.difference(_last) < const Duration(milliseconds: 1500)) return;
    _last = now;
    try {
      final p = _player ??= AudioPlayer();
      if (p.audioSource == null) {
        await p.setAsset('assets/sounds/notification.wav');
      }
      await p.seek(Duration.zero);
      await p.setVolume(0.6);
      await p.play();
    } catch (e) {
      debugPrint('Son de notification : $e');
    }
  }
}
