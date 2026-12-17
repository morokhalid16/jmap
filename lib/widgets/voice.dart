import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../theme.dart';
import 'ui.dart';
import 'mentions.dart';

/// Messages vocaux : enregistrement, envoi dans le bucket privé « audio », lecture.
const _bucket = 'audio';
const maxVoiceSeconds = 120;

SupabaseClient get _db => Supabase.instance.client;

/// Supprime des fichiers audio (sans échouer).
Future<void> deleteAudio(List<String> paths) async {
  if (paths.isEmpty) return;
  try {
    await _db.storage.from(_bucket).remove(paths);
  } catch (_) {}
}

/// Supprime tous mes fichiers audio (suppression de compte).
Future<void> deleteAllMyAudio() async {
  final me = _db.auth.currentUser!.id;
  try {
    final files = await _db.storage.from(_bucket).list(path: me);
    await deleteAudio([for (final f in files) '$me/${f.name}']);
  } catch (_) {}
}

/// Champ de saisie avec micro, façon WhatsApp :
/// texte → bouton Envoyer ; champ vide → bouton micro pour enregistrer un vocal.
class MessageComposer extends StatefulWidget {
  const MessageComposer({
    super.key,
    required this.hint,
    required this.maxLength,
    required this.onSendText,
    required this.onSendVoice,
    this.focusNode,
    this.margin = EdgeInsets.zero,
  });

  final String hint;
  final int maxLength;
  final FocusNode? focusNode;
  final EdgeInsets margin;

  /// Renvoie true si l'envoi a réussi (le champ est alors vidé).
  final Future<bool> Function(String text) onSendText;

  /// Reçoit le chemin du fichier déjà envoyé et la durée ; renvoie true si réussi.
  final Future<bool> Function(String audioPath, int seconds) onSendVoice;

  @override
  State<MessageComposer> createState() => _MessageComposerState();
}

class _MessageComposerState extends State<MessageComposer> {
  final _input = TextEditingController();
  final _recorder = AudioRecorder();
  Timer? _ticker;
  DateTime? _startedAt;
  int _elapsed = 0;
  bool _recording = false;
  bool _sending = false;
  bool _showEmojis = false;

  @override
  void initState() {
    super.initState();
    _input.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _recorder.dispose();
    _input.dispose();
    super.dispose();
  }

  Future<void> _sendText() async {
    final text = _input.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    final ok = await widget.onSendText(text);
    if (ok) _input.clear();
    if (mounted) setState(() => _sending = false);
  }

  Future<void> _startRecording() async {
    // Certains navigateurs ne savent pas « demander » l'état du micro :
    // dans ce cas on tente quand même, le navigateur affichera sa demande.
    var allowed = true;
    try {
      allowed = await _recorder.hasPermission();
    } catch (e) {
      debugPrint('Permission micro : $e');
    }
    if (!allowed) {
      _toast(
        'Micro refusé. Autorise-le dans le navigateur (icône 🔒 à gauche de '
        'l\'adresse) et, sur Mac, dans Réglages Système > Confidentialité > Micro.',
      );
      return;
    }
    // AAC (lisible partout) si possible, sinon Opus, sinon WAV.
    Object? lastError;
    for (final encoder in [
      AudioEncoder.aacLc,
      AudioEncoder.opus,
      AudioEncoder.wav,
    ]) {
      try {
        if (!await _recorder.isEncoderSupported(encoder)) continue;
        final ext = switch (encoder) {
          AudioEncoder.aacLc => 'm4a',
          AudioEncoder.opus => 'webm',
          _ => 'wav',
        };
        var path = '';
        if (!kIsWeb) {
          final dir = await getTemporaryDirectory();
          path =
              '${dir.path}/vocal-${DateTime.now().millisecondsSinceEpoch}.$ext';
        }
        await _recorder.start(
          RecordConfig(encoder: encoder, bitRate: 64000, numChannels: 1),
          path: path,
        );
        _encoder = encoder;
        if (!mounted) return;
        setState(() {
          _recording = true;
          _startedAt = DateTime.now();
          _elapsed = 0;
        });
        _ticker = Timer.periodic(const Duration(milliseconds: 250), (_) {
          final s = DateTime.now().difference(_startedAt!).inSeconds;
          if (s != _elapsed && mounted) setState(() => _elapsed = s);
          if (s >= maxVoiceSeconds) _stopAndSend();
        });
        return;
      } catch (e) {
        debugPrint('Micro ($encoder) : $e');
        lastError = e;
      }
    }
    _toast(
      'Impossible d\'utiliser le micro : ${lastError ?? 'format non pris en charge'}',
    );
  }

  AudioEncoder _encoder = AudioEncoder.aacLc;

  Future<void> _cancelRecording() async {
    _ticker?.cancel();
    try {
      await _recorder.cancel();
    } catch (_) {}
    if (mounted) setState(() => _recording = false);
  }

  Future<void> _stopAndSend() async {
    if (!_recording) return;
    _ticker?.cancel();
    final seconds = DateTime.now()
        .difference(_startedAt!)
        .inSeconds
        .clamp(1, maxVoiceSeconds);
    setState(() {
      _recording = false;
      _sending = true;
    });
    String? uploaded;
    try {
      final out = await _recorder.stop();
      if (out == null) throw Exception('aucun enregistrement');
      final bytes = await XFile(out).readAsBytes();
      final (ext, type) = switch (_encoder) {
        AudioEncoder.aacLc => ('m4a', 'audio/mp4'),
        AudioEncoder.opus => ('webm', 'audio/webm'),
        _ => ('wav', 'audio/wav'),
      };
      uploaded =
          '${_db.auth.currentUser!.id}/vocal-${DateTime.now().millisecondsSinceEpoch}.$ext';
      await _db.storage
          .from(_bucket)
          .uploadBinary(
            uploaded,
            bytes,
            fileOptions: FileOptions(contentType: type),
          );
      final ok = await widget.onSendVoice(uploaded, seconds);
      if (!ok) await deleteAudio([uploaded]);
    } catch (e) {
      debugPrint('Envoi du vocal : $e');
      if (uploaded != null) await deleteAudio([uploaded]);
      _toast('Message vocal non envoyé : $e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// Insère un emoji à l'endroit du curseur.
  void _insertEmoji(String e) {
    final v = _input.value;
    final start = v.selection.isValid ? v.selection.start : v.text.length;
    final end = v.selection.isValid ? v.selection.end : v.text.length;
    final text = v.text.replaceRange(start, end, e);
    if (text.length > widget.maxLength) return;
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: start + e.length),
    );
  }

  String _fmt(int s) => '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasText = _input.text.trim().isNotEmpty;

    final bar = Container(
      padding: EdgeInsets.only(left: _recording ? 16 : 4, right: 6),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(100),
        border: Border.all(
          color: _recording ? const Color(0xFFFF3B30) : scheme.outlineVariant,
        ),
      ),
      child: _recording
          ? Row(
              children: [
                const _BlinkingDot(),
                const SizedBox(width: 10),
                Text(
                  _fmt(_elapsed),
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Enregistrement… (${_fmt(maxVoiceSeconds)} max)',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ),
                IconButton(
                  tooltip: 'Annuler',
                  onPressed: _cancelRecording,
                  icon: Icon(Icons.delete_outline, color: scheme.error),
                ),
                IconButton.filled(
                  tooltip: 'Envoyer le vocal',
                  onPressed: _stopAndSend,
                  style: IconButton.styleFrom(backgroundColor: Brand.violet),
                  icon: const Icon(Icons.send_rounded, color: Colors.white),
                ),
              ],
            )
          : Row(
              children: [
                IconButton(
                  tooltip: _showEmojis ? 'Clavier' : 'Emojis',
                  onPressed: () => setState(() => _showEmojis = !_showEmojis),
                  icon: Icon(
                    _showEmojis
                        ? Icons.keyboard_rounded
                        : Icons.emoji_emotions_outlined,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                Expanded(
                  child: TextField(
                    controller: _input,
                    focusNode: widget.focusNode,
                    maxLength: widget.maxLength,
                    minLines: 1,
                    maxLines: 5,
                    textCapitalization: TextCapitalization.sentences,
                    // Entrée envoie le message (au lieu d'aller à la ligne)
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _sendText(),
                    onEditingComplete: () {}, // garde le champ actif
                    decoration: InputDecoration(
                      hintText: widget.hint,
                      counterText: '',
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                ),
                if (_sending)
                  const Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else if (hasText)
                  Padding(
                    padding: const EdgeInsets.all(4),
                    child: RoundGradientButton(
                      tooltip: 'Envoyer',
                      onPressed: _sendText,
                      icon: Icons.send_rounded,
                      size: 40,
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.all(4),
                    child: RoundGradientButton(
                      tooltip: 'Message vocal',
                      onPressed: _startRecording,
                      icon: Icons.mic_rounded,
                      size: 40,
                    ),
                  ),
              ],
            ),
    );

    return Padding(
      padding: widget.margin,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            child: _showEmojis && !_recording
                ? EmojiPanel(onPick: _insertEmoji)
                : const SizedBox(width: double.infinity),
          ),
          if (!_recording) MentionSuggestions(controller: _input),
          bar,
        ],
      ),
    );
  }
}

/// Grille d'emojis courants, par catégories.
class EmojiPanel extends StatefulWidget {
  const EmojiPanel({super.key, required this.onPick});

  final ValueChanged<String> onPick;

  @override
  State<EmojiPanel> createState() => _EmojiPanelState();
}

class _EmojiPanelState extends State<EmojiPanel> {
  static const _categories = <(String, String)>[
    (
      '😀',
      '😀 😃 😄 😁 😆 😅 😂 🤣 😊 😇 🙂 🙃 😉 😌 😍 🥰 😘 😗 😙 😚 😋 😛 😝 😜 🤪 🤨 🧐 🤓 😎 🥸 🤩 🥳 😏 😒 😞 😔 😟 😕 🙁 😣 😖 😫 😩 🥺 😢 😭 😤 😠 😡 🤬 🤯 😳 🥵 🥶 😱 😨 😰 😥 😓 🤗 🤔 🤭 🤫 🤥 😶 😐 😑 😬 🙄 😯 😦 😧 😮 😲 🥱 😴 🤤 😪 😵 🤐 🥴 🤢 🤮 🤧 😷 🤒 🤕',
    ),
    (
      '👍',
      '👍 👎 👌 🤌 🤏 ✌️ 🤞 🤟 🤘 🤙 👈 👉 👆 👇 ☝️ ✋ 🤚 🖐️ 🖖 👋 👏 🙌 👐 🤲 🤝 🙏 💪 🦾 ✍️ 💅 🤳 👀 🫶 🫡 🫠',
    ),
    (
      '❤️',
      '❤️ 🧡 💛 💚 💙 💜 🖤 🤍 🤎 💔 ❣️ 💕 💞 💓 💗 💖 💘 💝 💯 🔥 ✨ 🌟 ⭐ 💥 🎉 🎊 🎈 🎁 🏆 🥇 ✅ ❌ ⚡ 💤 💬 👑',
    ),
    (
      '⚽',
      '⚽ 🏀 🏈 ⚾ 🎾 🏐 🏉 🎱 🏓 🏸 🥊 🥋 ⛳ 🏹 🎣 🤿 🎿 🛹 🚴 🏃 🧗 🏊 🏄 🧘 🏋️ 🤸 🎮 🎲 🧩 🎯 🎳 🎤 🎧 🎸 🎹 🥁 🎬 🎨 📚',
    ),
    (
      '🍕',
      '🍕 🍔 🍟 🌭 🥪 🌮 🌯 🥗 🍝 🍜 🍣 🍱 🥘 🍲 🍛 🍗 🥩 🍳 🥐 🥖 🧀 🍰 🎂 🍩 🍪 🍫 🍦 🍉 🍓 🍌 🍎 ☕ 🍵 🧃 🥤 🍺 🍻 🥂 🍷 🍹',
    ),
    (
      '🌍',
      '🌍 🏖️ 🏕️ 🏔️ 🌋 🏝️ 🏙️ 🌆 🌃 🌅 🌄 ☀️ 🌤️ ⛅ 🌧️ ⛈️ ❄️ 🌈 🌊 🌳 🌴 🌵 🌸 🌻 🐶 🐱 🐻 🐼 🦁 🐵 🚗 🚕 🚌 🚲 🛴 ✈️ 🚀 ⛵ 🏠 📍',
    ),
  ];

  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final emojis = _categories[_tab].$2.split(' ');
    return Container(
      height: 230,
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        children: [
          // Onglets de catégories
          SizedBox(
            height: 44,
            child: Row(
              children: [
                for (var i = 0; i < _categories.length; i++)
                  Expanded(
                    child: InkWell(
                      onTap: () => setState(() => _tab = i),
                      child: Container(
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(
                              width: 2,
                              color: i == _tab
                                  ? scheme.primary
                                  : Colors.transparent,
                            ),
                          ),
                        ),
                        child: Text(
                          _categories[i].$1,
                          style: const TextStyle(fontSize: 20),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: GridView.extent(
              maxCrossAxisExtent: 44,
              padding: const EdgeInsets.all(6),
              children: [
                for (final e in emojis)
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => widget.onPick(e),
                    child: Center(
                      child: Text(e, style: const TextStyle(fontSize: 24)),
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

class _BlinkingDot extends StatefulWidget {
  const _BlinkingDot();

  @override
  State<_BlinkingDot> createState() => _BlinkingDotState();
}

class _BlinkingDotState extends State<_BlinkingDot>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _c,
      child: Container(
        width: 10,
        height: 10,
        decoration: const BoxDecoration(
          color: Color(0xFFFF3B30),
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

/// Lecteur d'un message vocal : bouton lecture, barre de progression, durée.
/// Un seul vocal joue à la fois dans toute l'app.
class VoicePlayer extends StatefulWidget {
  const VoicePlayer({
    super.key,
    required this.path,
    required this.seconds,
    this.onDark = false,
  });

  final String path;
  final int seconds;

  /// Couleurs claires (sur une bulle en dégradé).
  final bool onDark;

  @override
  State<VoicePlayer> createState() => _VoicePlayerState();
}

class _VoicePlayerState extends State<VoicePlayer> {
  static AudioPlayer? _current;

  AudioPlayer? _player;
  bool _loading = false;
  bool _playing = false;
  Duration _position = Duration.zero;
  final List<StreamSubscription> _subs = [];

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    if (_current == _player) _current = null;
    _player?.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    if (_playing) {
      await _player?.pause();
      return;
    }
    if (_player == null) {
      setState(() => _loading = true);
      try {
        // Lien temporaire (1 h) : Supabase vérifie que j'ai le droit d'écouter.
        final url = await _db.storage
            .from(_bucket)
            .createSignedUrl(widget.path, 3600);
        final p = AudioPlayer();
        await p.setUrl(url);
        _player = p;
        _subs
          ..add(
            p.playerStateStream.listen((s) {
              if (!mounted) return;
              if (s.processingState == ProcessingState.completed) {
                p.pause();
                p.seek(Duration.zero);
              }
              setState(
                () => _playing =
                    s.playing && s.processingState != ProcessingState.completed,
              );
            }),
          )
          ..add(
            p.positionStream.listen((d) {
              if (mounted) setState(() => _position = d);
            }),
          );
      } catch (e) {
        debugPrint('Lecture du vocal : $e');
        if (mounted) {
          setState(() => _loading = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Impossible de lire ce vocal.')),
          );
        }
        return;
      }
      if (mounted) setState(() => _loading = false);
    }
    if (_current != null && _current != _player) await _current!.pause();
    _current = _player;
    await _player!.play();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = widget.onDark ? Colors.white : scheme.primary;
    final track = widget.onDark
        ? Colors.white.withValues(alpha: 0.3)
        : scheme.primary.withValues(alpha: 0.18);
    final total = widget.seconds;
    final pos = _position.inMilliseconds / 1000;
    final progress = total == 0 ? 0.0 : (pos / total).clamp(0.0, 1.0);
    final shown = _playing || pos > 0 ? pos.floor() : total;

    return SizedBox(
      width: 220,
      child: Row(
        children: [
          SizedBox(
            width: 36,
            height: 36,
            child: _loading
                ? Padding(
                    padding: const EdgeInsets.all(9),
                    child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                  )
                : Tooltip(
                    message: _playing ? 'Pause' : 'Écouter',
                    child: Material(
                      shape: const CircleBorder(),
                      clipBehavior: Clip.antiAlias,
                      color: widget.onDark ? Colors.white : Colors.transparent,
                      child: Ink(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: widget.onDark ? null : Brand.gradient,
                        ),
                        child: InkWell(
                          onTap: _toggle,
                          child: Center(
                            child: Icon(
                              _playing
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              color: widget.onDark
                                  ? Brand.violet
                                  : Colors.white,
                              size: 24,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(100),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 4,
                color: fg,
                backgroundColor: track,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${shown ~/ 60}:${(shown % 60).toString().padLeft(2, '0')}',
            style: TextStyle(
              color: fg,
              fontSize: 12,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
