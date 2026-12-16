import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Qui est connecté en ce moment (point vert sur les photos de profil).
/// Utilise la « Presence » de Supabase Realtime : rien n'est stocké en base,
/// un membre disparaît de la liste dès qu'il ferme l'app.
class OnlineUsers {
  OnlineUsers._();

  static final ValueNotifier<Set<String>> ids = ValueNotifier(const {});
  static RealtimeChannel? _channel;

  static void start() {
    final db = Supabase.instance.client;
    final me = db.auth.currentUser?.id;
    if (me == null || _channel != null) return;
    final channel = db.channel(
      'en-ligne',
      opts: RealtimeChannelConfig(key: me),
    );
    _channel = channel;
    channel
        .onPresenceSync((_) {
          ids.value = {for (final s in channel.presenceState()) s.key};
        })
        .subscribe((status, error) async {
          if (status == RealtimeSubscribeStatus.subscribed) {
            await channel.track({
              'online_at': DateTime.now().toIso8601String(),
            });
          } else if (error != null) {
            debugPrint('Présence : $error');
          }
        });
  }

  static Future<void> stop() async {
    final c = _channel;
    _channel = null;
    ids.value = const {};
    if (c == null) return;
    try {
      await c.untrack();
    } catch (_) {}
    await Supabase.instance.client.removeChannel(c);
  }
}
