import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/presence.dart';
import '../services/unread.dart';
import '../services/voice_rooms.dart';
import 'home_page.dart';
import 'messages_page.dart';
import 'notifications_page.dart';
import 'profile_page.dart';
import 'friends_page.dart';
import 'voice_page.dart';

/// Numéros des onglets ouvrables depuis une autre page.
abstract final class MainShellTab {
  static const voice = 4;
}

/// Demande d'ouverture d'un onglet (ex. invitation à un salon vocal).
final openShellTab = ValueNotifier<int?>(null);

/// Structure principale : 6 onglets et une barre de navigation flottante.
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 0;

  /// Onglets déjà ouverts (construits à la demande, puis gardés en mémoire).
  final _opened = <int>{0};

  /// Messages et notifications sont rechargés à chaque ouverture de l'onglet
  /// (pour marquer comme lu et afficher les nouveautés).
  int _inboxVersion = 0;
  int _notifVersion = 0;
  int _homeVersion = 0;
  int _friendsVersion = 0;

  RealtimeChannel? _dmAlerts;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _dmAlerts = listenForDirectMessages(context);
      OnlineUsers.start();
      Unread.start(onNewNotifications: _onNewNotifications);
      VoiceRooms.startLobby();
    });
    openShellTab.addListener(_onOpenTab);
  }

  void _onOpenTab() {
    final t = openShellTab.value;
    if (t == null || !mounted) return;
    openShellTab.value = null;
    select(t);
  }

  @override
  void dispose() {
    openShellTab.removeListener(_onOpenTab);
    if (_dmAlerts != null) Supabase.instance.client.removeChannel(_dmAlerts!);
    OnlineUsers.stop();
    Unread.stop();
    VoiceRooms.stopLobby();
    super.dispose();
  }

  /// Bandeau en haut de l'écran pour un nouvel avis anonyme.
  void _onNewNotifications(List<Map<String, dynamic>> fresh) {
    if (!mounted || !fresh.any((n) => n['type'] == 'profile_note')) return;
    showTopAlert(
      Navigator.of(context),
      name: 'Nouvel avis anonyme',
      avatarPath: null,
      text: 'Quelqu\'un a donné son avis sur ton profil 💭',
      onTap: () => select(5),
    );
  }

  void select(int i) {
    setState(() {
      if (i == 2 && _index != 2) _inboxVersion++;
      if (i == 3 && _index != 3) _notifVersion++;
      if (i == 0 && _index != 0) _homeVersion++;
      if (i == 1 && _index != 1) _friendsVersion++;
      _index = i;
      _opened.add(i);
    });
  }

  Widget _page(int i) => switch (i) {
    0 => HomePage(version: _homeVersion, onOpenTab: select),
    1 => FriendsPage(key: ValueKey('friends-$_friendsVersion')),
    2 => InboxPage(key: ValueKey('inbox-$_inboxVersion')),
    3 => NotificationsPage(key: ValueKey('notif-$_notifVersion')),
    4 => const VoicePage(),
    _ => const ProfilePage(),
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: [
          for (var i = 0; i < 6; i++)
            _opened.contains(i) ? _page(i) : const SizedBox.shrink(),
        ],
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_index != 4)
            ColoredBox(
              color: Theme.of(context).colorScheme.surface,
              child: VoiceMiniBar(onOpen: () => select(4)),
            ),
          _NavBar(index: _index, onSelect: select),
        ],
      ),
    );
  }
}

class _NavBar extends StatelessWidget {
  const _NavBar({required this.index, required this.onSelect});

  final int index;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ColoredBox(
      color: scheme.surface,
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 10),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(34),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
              child: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: dark
                      ? const Color(0xE61C1C1E)
                      : Colors.white.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(34),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Row(
                  children: [
                    _item(context, 0, Icons.grid_view_rounded, 'Activités'),
                    _item(context, 1, Icons.people_alt_outlined, 'Amis'),
                    _badged(
                      context,
                      2,
                      Icons.chat_bubble_outline_rounded,
                      'Messages',
                      Unread.messages,
                    ),
                    _badged(
                      context,
                      3,
                      Icons.notifications_none_rounded,
                      'Notifs',
                      Unread.notifications,
                    ),
                    _item(context, 4, Icons.headset_mic_outlined, 'Vocal'),
                    _item(context, 5, Icons.person_outline_rounded, 'Profil'),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _badged(
    BuildContext context,
    int i,
    IconData icon,
    String label,
    ValueNotifier<int> count,
  ) => ValueListenableBuilder<int>(
    valueListenable: count,
    builder: (context, n, _) => _item(context, i, icon, label, badge: n),
  );

  Widget _item(
    BuildContext context,
    int i,
    IconData icon,
    String label, {
    int badge = 0,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final selected = i == index;
    final color = selected ? scheme.onSurface : scheme.onSurfaceVariant;
    return Expanded(
      child: Semantics(
        selected: selected,
        button: true,
        label: badge > 0 ? '$label, $badge non lu(s)' : label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onSelect(i),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(
              color: selected ? scheme.surfaceContainer : Colors.transparent,
              borderRadius: BorderRadius.circular(28),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Icon(icon, color: color, size: 25),
                    if (badge > 0)
                      Positioned(
                        right: -9,
                        top: -5,
                        child: Container(
                          constraints: const BoxConstraints(minWidth: 18),
                          height: 18,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: const Color(0xFFFF3B30),
                            borderRadius: BorderRadius.circular(100),
                            border: Border.all(
                              color: scheme.surfaceContainerLow,
                              width: 2,
                            ),
                          ),
                          child: Text(
                            badge > 99 ? '99+' : '$badge',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              height: 1,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.fade,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
