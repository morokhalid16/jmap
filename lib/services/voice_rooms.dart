import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Un salon vocal public.
class VoiceRoom {
  const VoiceRoom(this.id, this.name, this.emoji, this.description);
  final String id;
  final String name;
  final String emoji;
  final String description;
}

/// Un membre présent dans un salon.
class VoiceMember {
  const VoiceMember({
    required this.id,
    required this.room,
    required this.name,
    required this.avatarPath,
    required this.muted,
    required this.session,
  });

  final String id;
  final String room;
  final String name;
  final String? avatarPath;
  final bool muted;
  final String session;
}

/// Salons vocaux façon Discord.
///
/// - Qui est dans quel salon : « Presence » Supabase Realtime sur le canal
///   `vocal-salons` (rien n'est stocké en base).
/// - La voix passe directement entre les membres (WebRTC, chacun relié à
///   chacun). La mise en relation se fait par messages « broadcast » sur le
///   canal `vocal-<salon>`. D'où une limite de [maxMembers] par salon.
class VoiceRooms {
  VoiceRooms._();

  static const maxMembers = 8;

  static const rooms = [
    VoiceRoom('general', 'Général', '💬', 'Pour discuter de tout'),
    VoiceRoom(
      'sorties',
      'Sorties & plans',
      '🎉',
      'Organiser les prochaines sorties',
    ),
    VoiceRoom('sport', 'Sport', '⚽', 'Foot, running, salle…'),
    VoiceRoom('jeux', 'Jeux', '🎮', 'Jeux vidéo et jeux de société'),
    VoiceRoom('chill', 'Chill', '🎧', 'Musique et discussions tranquilles'),
  ];

  static VoiceRoom roomById(String id) =>
      rooms.firstWhere((r) => r.id == id, orElse: () => rooms.first);

  /// Membres de chaque salon (id du salon → membres).
  static final members = ValueNotifier<Map<String, List<VoiceMember>>>(
    const {},
  );

  /// Salon où je suis (null si aucun).
  static final current = ValueNotifier<String?>(null);

  /// Connexion en cours.
  static final joining = ValueNotifier<bool>(false);

  static final muted = ValueNotifier<bool>(false);

  /// Membres qui parlent en ce moment (moi compris).
  static final speaking = ValueNotifier<Set<String>>(const {});

  static SupabaseClient get _db => Supabase.instance.client;
  static String? get _me => _db.auth.currentUser?.id;

  static RealtimeChannel? _lobby;
  static RealtimeChannel? _signals;
  static MediaStream? _local;
  static final _peers = <String, RTCPeerConnection>{};
  static final _peerSessions = <String, String>{};
  static final _renderers = <String, RTCVideoRenderer>{};
  static final _pendingIce = <String, List<RTCIceCandidate>>{};
  static Set<String> _blocked = {};
  static Map<String, dynamic> _myInfo = {};
  static String _session = '';
  static Timer? _levels;

  static const _iceServers = {
    'iceServers': [
      {
        'urls': [
          'stun:stun.l.google.com:19302',
          'stun:stun1.l.google.com:19302',
          'stun:stun.cloudflare.com:3478',
        ],
      },
    ],
  };

  // ---------------------------------------------------------------------------
  // Liste des salons (ouverte au démarrage de l'app)

  static void startLobby() {
    final me = _me;
    if (me == null || _lobby != null) return;
    final lobby = _db.channel(
      'vocal-salons',
      opts: RealtimeChannelConfig(key: me),
    );
    _lobby = lobby;
    lobby.onPresenceSync((_) => _onLobbySync()).subscribe((status, error) {
      if (error != null) debugPrint('Salons vocaux : $error');
    });
  }

  static Future<void> stopLobby() async {
    await leave();
    final l = _lobby;
    _lobby = null;
    members.value = const {};
    if (l != null) await _db.removeChannel(l);
  }

  static void _onLobbySync() {
    final lobby = _lobby;
    if (lobby == null) return;
    final byRoom = <String, List<VoiceMember>>{};
    for (final s in lobby.presenceState()) {
      if (s.presences.isEmpty) continue;
      final p = s.presences.last.payload;
      final room = p['room'] as String?;
      if (room == null) continue;
      byRoom
          .putIfAbsent(room, () => [])
          .add(
            VoiceMember(
              id: s.key,
              room: room,
              name: (p['name'] as String?) ?? 'Membre',
              avatarPath: p['avatar'] as String?,
              muted: p['muted'] == true,
              session: (p['session'] as String?) ?? '',
            ),
          );
    }
    members.value = byRoom;
    _syncPeers();
  }

  // ---------------------------------------------------------------------------
  // Rejoindre / quitter

  /// Rejoint un salon. Renvoie un message d'erreur en français, ou null.
  static Future<String?> join(String roomId) async {
    final me = _me;
    final lobby = _lobby;
    if (me == null || lobby == null) return 'Pas de connexion.';
    if (current.value == roomId) return null;
    final inRoom = members.value[roomId] ?? const [];
    if (inRoom.where((m) => m.id != me).length >= maxMembers) {
      return 'Ce salon est plein ($maxMembers personnes maximum).';
    }
    if (current.value != null) await leave();

    joining.value = true;
    try {
      _local = await navigator.mediaDevices.getUserMedia({
        'audio': {
          'echoCancellation': true,
          'noiseSuppression': true,
          'autoGainControl': true,
        },
        'video': false,
      });
    } catch (e) {
      joining.value = false;
      debugPrint('Micro (salon vocal) : $e');
      return 'Impossible d\'utiliser le micro. Autorise-le dans ton navigateur '
          '(icône à gauche de l\'adresse) puis réessaie.';
    }

    try {
      final profile = await _db
          .from('profiles')
          .select('display_name, username, avatar_path')
          .eq('id', me)
          .maybeSingle();
      final blocks = await _db
          .from('blocks')
          .select('blocked_id')
          .eq('blocker_id', me);
      _blocked = {for (final b in blocks) b['blocked_id'] as String};
      _session = _randomId();
      muted.value = false;
      _myInfo = {
        'room': roomId,
        'name': (profile?['display_name'] as String?)?.trim().isNotEmpty == true
            ? profile!['display_name']
            : (profile?['username'] ?? 'Membre'),
        'avatar': profile?['avatar_path'],
        'muted': false,
        'session': _session,
      };

      // 1) S'abonner aux messages de mise en relation du salon…
      final ready = Completer<void>();
      final signals = _db.channel(
        'vocal-$roomId',
        opts: const RealtimeChannelConfig(self: false),
      );
      _signals = signals;
      signals.onBroadcast(event: 'signal', callback: _onSignal).subscribe((
        status,
        error,
      ) {
        if (status == RealtimeSubscribeStatus.subscribed &&
            !ready.isCompleted) {
          ready.complete();
        } else if (error != null && !ready.isCompleted) {
          ready.completeError(error);
        }
      });
      await ready.future.timeout(const Duration(seconds: 10));

      // 2) …puis se signaler dans la liste des salons.
      current.value = roomId;
      await lobby.track(_myInfo);
      _levels = Timer.periodic(
        const Duration(milliseconds: 400),
        (_) => _updateLevels(),
      );
      return null;
    } catch (e) {
      debugPrint('Salon vocal : $e');
      await leave();
      return 'Impossible de rejoindre le salon. Vérifie ta connexion.';
    } finally {
      joining.value = false;
    }
  }

  static Future<void> leave() async {
    _levels?.cancel();
    _levels = null;
    final wasIn = current.value != null;
    current.value = null;
    speaking.value = const {};
    for (final id in _peers.keys.toList()) {
      await _closePeer(id);
    }
    final s = _signals;
    _signals = null;
    if (s != null) await _db.removeChannel(s);
    final local = _local;
    _local = null;
    if (local != null) {
      for (final t in local.getTracks()) {
        await t.stop();
      }
      await local.dispose();
    }
    if (wasIn) {
      try {
        await _lobby?.untrack();
      } catch (_) {}
    }
  }

  static Future<void> toggleMute() async {
    final m = !muted.value;
    muted.value = m;
    for (final t in _local?.getAudioTracks() ?? const <MediaStreamTrack>[]) {
      t.enabled = !m;
    }
    if (current.value != null) {
      _myInfo = {..._myInfo, 'muted': m};
      try {
        await _lobby?.track(_myInfo);
      } catch (_) {}
    }
  }

  // ---------------------------------------------------------------------------
  // Connexions entre membres

  /// Ouvre / ferme les connexions selon les membres présents dans mon salon.
  static void _syncPeers() {
    final me = _me;
    final room = current.value;
    if (me == null || room == null || _local == null) return;
    final others = {
      for (final m in members.value[room] ?? const <VoiceMember>[])
        if (m.id != me && !_blocked.contains(m.id)) m.id: m,
    };
    for (final id in _peers.keys.toList()) {
      final m = others[id];
      if (m == null ||
          (m.session != _peerSessions[id] && me.compareTo(id) < 0)) {
        _closePeer(id);
      }
    }
    // Pour éviter les doublons, c'est toujours le plus petit identifiant
    // qui appelle l'autre.
    for (final m in others.values) {
      if (!_peers.containsKey(m.id) && me.compareTo(m.id) < 0) {
        _call(m);
      }
    }
  }

  static Future<RTCPeerConnection> _newPeer(String id, String session) async {
    final pc = await createPeerConnection(_iceServers);
    _peers[id] = pc;
    _peerSessions[id] = session;
    for (final t in _local?.getAudioTracks() ?? const <MediaStreamTrack>[]) {
      await pc.addTrack(t, _local!);
    }
    pc.onIceCandidate = (c) {
      if (c.candidate == null) return;
      _send(id, 'ice', c.toMap());
    };
    pc.onTrack = (event) async {
      if (event.streams.isEmpty || !kIsWeb) return;
      // Sur le web, le son distant est joué par un lecteur audio caché.
      final r = _renderers[id] ?? RTCVideoRenderer();
      if (!_renderers.containsKey(id)) {
        await r.initialize();
        _renderers[id] = r;
      }
      r.srcObject = event.streams.first;
    };
    pc.onConnectionState = (state) {
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        debugPrint('Salon vocal : connexion perdue avec $id');
        _closePeer(id).then((_) => _syncPeers());
      }
    };
    return pc;
  }

  static Future<void> _call(VoiceMember m) async {
    try {
      final pc = await _newPeer(m.id, m.session);
      final offer = await pc.createOffer({'offerToReceiveAudio': true});
      await pc.setLocalDescription(offer);
      _send(m.id, 'offer', {'sdp': offer.sdp, 'type': offer.type});
    } catch (e) {
      debugPrint('Salon vocal (appel) : $e');
      await _closePeer(m.id);
    }
  }

  static Future<void> _onSignal(Map<String, dynamic> message) async {
    final raw = message['payload'];
    final msg = raw is Map ? Map<String, dynamic>.from(raw) : message;
    final me = _me;
    final from = msg['from'] as String?;
    if (me == null || from == null || msg['to'] != me) return;
    if (current.value == null || _blocked.contains(from)) return;
    final data = Map<String, dynamic>.from(msg['data'] as Map);
    try {
      switch (msg['type']) {
        case 'offer':
          // Une nouvelle offre remplace toujours l'ancienne connexion.
          await _closePeer(from);
          final pc = await _newPeer(from, (msg['session'] as String?) ?? '');
          await pc.setRemoteDescription(
            RTCSessionDescription(
              data['sdp'] as String?,
              data['type'] as String?,
            ),
          );
          await _flushIce(from);
          final answer = await pc.createAnswer();
          await pc.setLocalDescription(answer);
          _send(from, 'answer', {'sdp': answer.sdp, 'type': answer.type});
        case 'answer':
          final pc = _peers[from];
          if (pc == null) return;
          await pc.setRemoteDescription(
            RTCSessionDescription(
              data['sdp'] as String?,
              data['type'] as String?,
            ),
          );
          await _flushIce(from);
        case 'ice':
          final c = RTCIceCandidate(
            data['candidate'] as String?,
            data['sdpMid'] as String?,
            (data['sdpMLineIndex'] as num?)?.toInt(),
          );
          final pc = _peers[from];
          if (pc != null && await pc.getRemoteDescription() != null) {
            await pc.addCandidate(c);
          } else {
            _pendingIce.putIfAbsent(from, () => []).add(c);
          }
      }
    } catch (e) {
      debugPrint('Salon vocal (signal ${msg['type']}) : $e');
    }
  }

  static Future<void> _flushIce(String id) async {
    final pc = _peers[id];
    final list = _pendingIce.remove(id);
    if (pc == null || list == null) return;
    for (final c in list) {
      await pc.addCandidate(c);
    }
  }

  static void _send(String to, String type, Map<String, dynamic> data) {
    _signals?.sendBroadcastMessage(
      event: 'signal',
      payload: {
        'from': _me,
        'to': to,
        'type': type,
        'session': _session,
        'data': data,
      },
    );
  }

  static Future<void> _closePeer(String id) async {
    final pc = _peers.remove(id);
    _peerSessions.remove(id);
    _pendingIce.remove(id);
    final r = _renderers.remove(id);
    if (r != null) {
      r.srcObject = null;
      await r.dispose();
    }
    if (pc != null) {
      try {
        await pc.close();
      } catch (_) {}
    }
  }

  // ---------------------------------------------------------------------------
  // Qui parle ?

  static Future<void> _updateLevels() async {
    final me = _me;
    if (me == null || current.value == null) return;
    final now = <String>{};
    var localDone = false;
    for (final entry in _peers.entries.toList()) {
      try {
        final stats = await entry.value.getStats();
        for (final s in stats) {
          final level = (s.values['audioLevel'] as num?)?.toDouble() ?? 0;
          if (s.type == 'inbound-rtp' && level > 0.04) now.add(entry.key);
          if (!localDone && s.type == 'media-source' && level > 0.04) {
            now.add(me);
          }
        }
        localDone = true;
      } catch (_) {}
    }
    if (muted.value) now.remove(me);
    if (!setEquals(now, speaking.value)) speaking.value = now;
  }

  static String _randomId() {
    final r = Random.secure();
    return List.generate(12, (_) => r.nextInt(36).toRadixString(36)).join();
  }
}
