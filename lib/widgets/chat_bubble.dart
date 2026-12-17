import 'package:flutter/material.dart';

import '../theme.dart';
import 'voice.dart';
import 'mentions.dart';

/// Bulle de message (discussion d'activité et messages privés).
class ChatBubble extends StatelessWidget {
  const ChatBubble({
    super.key,
    required this.body,
    required this.at,
    required this.mine,
    this.name,
    this.onLongPress,
    this.audioPath,
    this.audioSeconds,
  });

  /// Message vocal (à la place ou en plus du texte).
  final String? audioPath;
  final int? audioSeconds;

  final String body;
  final DateTime at;
  final bool mine;
  final String? name;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Column(
        crossAxisAlignment: mine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          if (name != null)
            Padding(
              padding: const EdgeInsets.only(left: 8, top: 8, bottom: 2),
              child: Text(name!, style: text.labelSmall),
            ),
          GestureDetector(
            onLongPress: onLongPress,
            child: Container(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.of(context).size.width * 0.75,
              ),
              margin: const EdgeInsets.symmetric(vertical: 2),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                gradient: mine ? Brand.gradient : null,
                color: mine ? null : colors.surfaceContainerLow,
                border: mine ? null : Border.all(color: colors.outlineVariant),
                // Coin « pointe » du côté de l'auteur
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(20),
                  topRight: const Radius.circular(20),
                  bottomLeft: Radius.circular(mine ? 20 : 6),
                  bottomRight: Radius.circular(mine ? 6 : 20),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (audioPath != null)
                    VoicePlayer(
                      path: audioPath!,
                      seconds: audioSeconds ?? 0,
                      onDark: mine,
                    ),
                  if (body.isNotEmpty)
                    MentionText(
                      body,
                      linkColor: mine ? colors.onPrimary : null,
                      style: TextStyle(
                        color: mine ? colors.onPrimary : colors.onSurface,
                      ),
                    ),
                  const SizedBox(height: 2),
                  Text(
                    '${at.hour}h${at.minute.toString().padLeft(2, '0')}',
                    style: text.labelSmall?.copyWith(
                      color: (mine ? colors.onPrimary : colors.onSurface)
                          .withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
