import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/voice_rooms.dart';
import '../widgets/avatar.dart';
import 'profile_page.dart';
import 'user_page.dart';
import '../widgets/send_to.dart';

/// Onglet « Vocal » : salons vocaux publics à rejoindre, façon Discord.
class VoicePage extends StatelessWidget {
  const VoicePage({super.key});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ValueListenableBuilder<Map<String, List<VoiceMember>>>(
          valueListenable: VoiceRooms.members,
          builder: (context, members, _) => ValueListenableBuilder<String?>(
            valueListenable: VoiceRooms.current,
            builder: (context, current, _) => ListView(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
              children: [
                Text(
                  'Salons vocaux',
                  textAlign: TextAlign.center,
                  style: text.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Rejoins un salon et discute en direct',
                  textAlign: TextAlign.center,
                  style: text.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 20),
                for (final room in VoiceRooms.rooms)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _RoomCard(
                      room: room,
                      members: members[room.id] ?? const [],
                      joined: current == room.id,
                    ),
                  ),
                const SizedBox(height: 8),
                Text(
                  'Ta voix est envoyée directement aux membres du salon, '
                  'rien n\'est enregistré. ${VoiceRooms.maxMembers} personnes '
                  'maximum par salon. Tu n\'entends pas les membres que tu as '
                  'bloqués, et ils ne t\'entendent pas.',
                  textAlign: TextAlign.center,
                  style: text.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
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

class _RoomCard extends StatelessWidget {
  const _RoomCard({
    required this.room,
    required this.members,
    required this.joined,
  });

  final VoiceRoom room;
  final List<VoiceMember> members;
  final bool joined;

  Future<void> _join(BuildContext context) async {
    final error = await VoiceRooms.join(room.id);
    if (error != null && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final full = members.length >= VoiceRooms.maxMembers && !joined;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: joined
            ? scheme.primary.withValues(alpha: dark ? 0.18 : 0.08)
            : (dark ? scheme.surfaceContainer : Colors.white),
        borderRadius: BorderRadius.circular(26),
        border: Border.all(
          color: joined ? scheme.primary : scheme.outlineVariant,
          width: joined ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh,
                  shape: BoxShape.circle,
                ),
                child: Text(room.emoji, style: const TextStyle(fontSize: 24)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.volume_up_rounded,
                          size: 17,
                          color: scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            room.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      members.isEmpty
                          ? room.description
                          : '${members.length} / ${VoiceRooms.maxMembers} en ligne',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(
                        color: members.isEmpty
                            ? scheme.onSurfaceVariant
                            : const Color(0xFF34C759),
                        fontWeight: members.isEmpty
                            ? FontWeight.w400
                            : FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (!joined)
                ValueListenableBuilder<bool>(
                  valueListenable: VoiceRooms.joining,
                  builder: (context, busy, _) => SizedBox(
                    height: 38,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 38),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                      ),
                      onPressed: busy || full ? null : () => _join(context),
                      child: Text(full ? 'Plein' : 'Rejoindre'),
                    ),
                  ),
                ),
            ],
          ),
          if (members.isNotEmpty) ...[
            const SizedBox(height: 14),
            ValueListenableBuilder<Set<String>>(
              valueListenable: VoiceRooms.speaking,
              builder: (context, speaking, _) => Wrap(
                spacing: 14,
                runSpacing: 12,
                children: [
                  for (final m in members)
                    _MemberBubble(
                      member: m,
                      speaking: joined && speaking.contains(m.id),
                    ),
                ],
              ),
            ),
          ],
          if (joined) ...[const SizedBox(height: 16), const VoiceControls()],
        ],
      ),
    );
  }
}

class _MemberBubble extends StatelessWidget {
  const _MemberBubble({required this.member, required this.speaking});

  final VoiceMember member;
  final bool speaking;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final me = Supabase.instance.client.auth.currentUser?.id;
    return GestureDetector(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => member.id == me
              ? const ProfilePage()
              : UserPage(userId: member.id),
        ),
      ),
      child: SizedBox(
        width: 62,
        child: Column(
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding: const EdgeInsets.all(2.5),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: speaking
                          ? const Color(0xFF34C759)
                          : Colors.transparent,
                      width: 2.5,
                    ),
                  ),
                  child: Avatar(path: member.avatarPath, radius: 24),
                ),
                if (member.muted)
                  Positioned(
                    right: -2,
                    bottom: -2,
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFF3B30),
                        shape: BoxShape.circle,
                        border: Border.all(color: scheme.surface, width: 2),
                      ),
                      child: const Icon(
                        Icons.mic_off_rounded,
                        size: 12,
                        color: Colors.white,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              member.id == me ? 'Toi' : member.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}

/// Boutons « Micro » et « Quitter » du salon où je suis.
class VoiceControls extends StatelessWidget {
  const VoiceControls({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: VoiceRooms.muted,
      builder: (context, muted, _) => Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 46)),
              onPressed: VoiceRooms.toggleMute,
              icon: Icon(muted ? Icons.mic_off_rounded : Icons.mic_rounded),
              label: Text(muted ? 'Réactiver' : 'Micro'),
            ),
          ),
          const SizedBox(width: 10),
          ValueListenableBuilder<String?>(
            valueListenable: VoiceRooms.current,
            builder: (context, room, _) => IconButton.filledTonal(
              tooltip: 'Inviter un ami',
              style: IconButton.styleFrom(minimumSize: const Size(46, 46)),
              onPressed: room == null
                  ? null
                  : () => showSendSheet(
                      context,
                      SharedItem.voice(
                        room,
                        'Invitation au salon « ${VoiceRooms.roomById(room).name} »',
                      ),
                    ),
              icon: const Icon(Icons.person_add_alt_1_rounded),
            ),
          ),
          const SizedBox(width: 10),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 46),
              backgroundColor: const Color(0xFFFF3B30),
              foregroundColor: Colors.white,
            ),
            onPressed: VoiceRooms.leave,
            icon: const Icon(Icons.call_end_rounded),
            label: const Text('Quitter'),
          ),
        ],
      ),
    );
  }
}

/// Petite barre affichée au-dessus de la navigation quand je suis dans un
/// salon mais sur un autre onglet.
class VoiceMiniBar extends StatelessWidget {
  const VoiceMiniBar({super.key, required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String?>(
      valueListenable: VoiceRooms.current,
      builder: (context, roomId, _) {
        if (roomId == null) return const SizedBox.shrink();
        final room = VoiceRooms.roomById(roomId);
        return Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
          child: Material(
            color: const Color(0xFF34C759),
            borderRadius: BorderRadius.circular(22),
            child: InkWell(
              borderRadius: BorderRadius.circular(22),
              onTap: onOpen,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                child: Row(
                  children: [
                    const Icon(
                      Icons.graphic_eq_rounded,
                      color: Colors.white,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ValueListenableBuilder(
                        valueListenable: VoiceRooms.members,
                        builder: (context, members, _) => Text(
                          '${room.emoji} ${room.name} · '
                          '${(members[roomId] ?? const []).length} en ligne',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    ValueListenableBuilder<bool>(
                      valueListenable: VoiceRooms.muted,
                      builder: (context, muted, _) => IconButton(
                        tooltip: muted
                            ? 'Réactiver le micro'
                            : 'Couper le micro',
                        visualDensity: VisualDensity.compact,
                        color: Colors.white,
                        onPressed: VoiceRooms.toggleMute,
                        icon: Icon(
                          muted ? Icons.mic_off_rounded : Icons.mic_rounded,
                        ),
                      ),
                    ),
                    IconButton.filled(
                      tooltip: 'Quitter le salon',
                      visualDensity: VisualDensity.compact,
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: const Color(0xFFFF3B30),
                      ),
                      onPressed: VoiceRooms.leave,
                      icon: const Icon(Icons.call_end_rounded, size: 20),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
