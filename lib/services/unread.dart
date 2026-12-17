import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'sounds.dart';

/// Compteurs de messages privés et de notifications non lus (temps réel),
/// pour les pastilles de la barre de navigation.
class Unread {
  Unread._();

  static final messages = ValueNotifier<int>(0);
  static final notifications = ValueNotifier<int>(0);

  static StreamSubscription<List<Map<String, dynamic>>>? _dm;
  static StreamSubscription<List<Map<String, dynamic>>>? _notif;
  static Set<Object>? _seenNotifs;

  /// [onNewNotifications] reçoit les nouvelles notifications arrivées
  /// pendant que l'app est ouverte (après le premier chargement).
  static void start({
    void Function(List<Map<String, dynamic>> fresh)? onNewNotifications,
  }) {
    final db = Supabase.instance.client;
    final me = db.auth.currentUser?.id;
    if (me == null) return;
    stop();
    _dm = db
        .from('direct_messages')
        .stream(primaryKey: ['id'])
        .eq('recipient_id', me)
        .order('created_at')
        .limit(200)
        .listen((rows) {
          messages.value = rows.where((m) => m['read_at'] == null).length;
        }, onError: (e) => debugPrint('Messages non lus : $e'));
    _notif = db
        .from('notifications')
        .stream(primaryKey: ['id'])
        .eq('user_id', me)
        .order('created_at')
        .limit(100)
        .listen((rows) {
          final unread = {
            for (final n in rows)
              if (n['read_at'] == null) n['id'] as Object,
          };
          final seen = _seenNotifs;
          if (seen != null && unread.difference(seen).isNotEmpty) {
            Sounds.notification();
            onNewNotifications?.call([
              for (final n in rows)
                if (n['read_at'] == null && !seen.contains(n['id'])) n,
            ]);
          }
          _seenNotifs = unread;
          notifications.value = unread.length;
        }, onError: (e) => debugPrint('Notifications non lues : $e'));
  }

  static void stop() {
    _dm?.cancel();
    _notif?.cancel();
    _dm = null;
    _notif = null;
    _seenNotifs = null;
    messages.value = 0;
    notifications.value = 0;
  }
}
