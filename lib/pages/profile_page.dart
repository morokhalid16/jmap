import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/photos.dart';
import '../services/geo.dart';
import '../widgets/place_field.dart';
import '../widgets/profile_notes.dart';
import '../widgets/avatar.dart';
import '../widgets/follow.dart';
import '../widgets/ui.dart';
import '../widgets/user_activities.dart';
import '../widgets/voice.dart';
import 'legal_page.dart';

/// Mon profil : prénom, bio, centres d'intérêt, membres bloqués,
/// déconnexion et suppression du compte.
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  static const _maxInterests = 10;

  final _db = Supabase.instance.client;
  final _name = TextEditingController();
  final _username = TextEditingController();
  final _city = TextEditingController();
  String _savedUsername = '';
  final _bio = TextEditingController();
  final _interest = TextEditingController();
  List<String> _interests = [];
  String? _avatar;
  ({int followers, int following, bool iFollow})? _follow;
  bool _uploading = false;
  List<Map<String, dynamic>> _blocked = [];
  bool _loading = true;
  bool _busy = false;

  String get _me => _db.auth.currentUser!.id;

  @override
  void initState() {
    super.initState();
    _load();
    loadFollowInfo(_me).then(
      (f) => mounted ? setState(() => _follow = f) : null,
      onError: (_) {},
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _username.dispose();
    _city.dispose();
    _bio.dispose();
    _interest.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait<dynamic>([
        _db
            .from('profiles')
            .select('display_name, username, city, bio, interests, avatar_path')
            .eq('id', _me)
            .single(),
        _db
            .from('blocks')
            .select('blocked_id, profiles!blocks_blocked_id_fkey(display_name)')
            .eq('blocker_id', _me),
      ]);
      if (!mounted) return;
      final p = results[0] as Map<String, dynamic>;
      setState(() {
        _name.text = p['display_name'] as String;
        _savedUsername = (p['username'] as String?) ?? '';
        _username.text = _savedUsername;
        _city.text = (p['city'] as String?) ?? '';
        _bio.text = p['bio'] as String;
        _interests = List<String>.from(p['interests'] as List);
        _avatar = p['avatar_path'] as String?;
        _blocked = List<Map<String, dynamic>>.from(results[1] as List);
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
      _toast('Impossible de charger ton profil.');
    }
  }

  /// Choisit une photo, l'envoie, l'enregistre dans le profil et supprime l'ancienne.
  Future<void> _changeAvatar() async {
    final f = await pickPhoto();
    if (f == null) return;
    setState(() => _uploading = true);
    String? path;
    try {
      path = await uploadPhoto(f, prefix: 'avatar');
      await _db.from('profiles').update({'avatar_path': path}).eq('id', _me);
      final old = _avatar;
      if (mounted) setState(() => _avatar = path);
      if (old != null) deletePhotos([old]);
    } on PhotoException catch (e) {
      _toast(e.message);
    } catch (_) {
      if (path != null) deletePhotos([path]);
      _toast('Impossible d\'enregistrer la photo. Réessaie.');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _removeAvatar() async {
    final old = _avatar;
    if (old == null) return;
    try {
      await _db.from('profiles').update({'avatar_path': null}).eq('id', _me);
      if (mounted) setState(() => _avatar = null);
      deletePhotos([old]);
    } catch (_) {
      _toast('Une erreur est survenue. Réessaie.');
    }
  }

  void _addInterest() {
    final v = _interest.text.trim();
    if (v.isEmpty) return;
    if (_interests.length >= _maxInterests) {
      _toast('$_maxInterests centres d\'intérêt maximum.');
      return;
    }
    if (!_interests.any((i) => i.toLowerCase() == v.toLowerCase())) {
      setState(() => _interests.add(v));
    }
    _interest.clear();
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      _toast('Indique ton prénom.');
      return;
    }
    final username = _username.text.trim().replaceFirst('@', '').toLowerCase();
    if (!RegExp(r'^[a-z0-9._]{3,20}$').hasMatch(username)) {
      _toast(
        'Identifiant : 3 à 20 caractères, lettres sans accents, chiffres, « . » ou « _ ».',
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await _db
          .from('profiles')
          .update({
            'display_name': _name.text.trim(),
            'username': username,
            'city': _city.text.trim(),
            'bio': _bio.text.trim(),
            'interests': _interests,
          })
          .eq('id', _me);
      setState(() {
        _savedUsername = username;
        _username.text = username;
      });
      _toast('Profil enregistré.');
    } on PostgrestException catch (e) {
      _toast(
        e.code == '23505'
            ? 'L\'identifiant @$username est déjà pris. Choisis-en un autre.'
            : 'Impossible d\'enregistrer. Réessaie.',
      );
    } catch (_) {
      _toast('Impossible d\'enregistrer. Réessaie.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unblock(String userId) async {
    try {
      await _db
          .from('blocks')
          .delete()
          .eq('blocker_id', _me)
          .eq('blocked_id', userId);
      if (mounted) {
        setState(() => _blocked.removeWhere((b) => b['blocked_id'] == userId));
      }
    } catch (_) {
      _toast('Une erreur est survenue. Réessaie.');
    }
  }

  Future<void> _signOut() async {
    await _db.auth.signOut();
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  Future<void> _deleteAccount() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer ton compte ?'),
        content: const Text(
          'Ton profil, tes activités, tes participations et tes messages seront définitivement supprimés. '
          'Cette action est irréversible.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: const Text('Supprimer définitivement'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      // Les photos sont dans le stockage, pas dans la base : on les efface d'abord.
      await deleteAllMyPhotos();
      await deleteAllMyNotePhotos();
      await deleteAllMyAudio();
      await _db.rpc('delete_my_account');
    } catch (_) {
      _toast('La suppression a échoué. Réessaie.');
      if (mounted) setState(() => _busy = false);
      return;
    }
    // Le compte n'existe plus côté serveur : on efface seulement la session locale.
    try {
      await _db.auth.signOut(scope: SignOutScope.local);
    } catch (_) {}
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Mon profil')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
              children: [
                ProfileHeader(
                  path: _avatar,
                  busy: _uploading,
                  onEdit: _changeAvatar,
                ),
                if (_avatar != null)
                  Center(
                    child: TextButton(
                      onPressed: _uploading ? null : _removeAvatar,
                      child: const Text('Retirer la photo'),
                    ),
                  ),
                if (_follow != null) ...[
                  const SizedBox(height: 8),
                  FollowStats(
                    followers: _follow!.followers,
                    following: _follow!.following,
                    userId: _me,
                    name: _name.text,
                  ),
                  const SizedBox(height: 12),
                ],
                if (_savedUsername.isNotEmpty)
                  Center(
                    child: TextButton.icon(
                      onPressed: () {
                        Clipboard.setData(
                          ClipboardData(text: '@$_savedUsername'),
                        );
                        _toast('Identifiant copié : envoie-le à tes amis !');
                      },
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: Text(
                        '@$_savedUsername',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                Text(
                  _db.auth.currentUser?.email ?? '',
                  textAlign: TextAlign.center,
                  style: text.bodySmall,
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _name,
                  maxLength: 50,
                  decoration: const InputDecoration(labelText: 'Prénom'),
                ),
                TextField(
                  controller: _username,
                  maxLength: 20,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'Identifiant',
                    prefixText: '@',
                    helperText: 'Tes amis te retrouvent avec cet identifiant.',
                  ),
                ),
                const SizedBox(height: 8),
                PlaceField(
                  controller: _city,
                  label: 'Ville',
                  hint: 'Où habites-tu ?',
                  icon: Icons.location_city_rounded,
                  search: searchCities,
                  onSelected: (_) {},
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _bio,
                  maxLength: 300,
                  maxLines: 4,
                  minLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Bio',
                    hintText: 'Quelques mots sur toi…',
                  ),
                ),
                const SizedBox(height: 8),
                Text('Centres d\'intérêt', style: text.titleSmall),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final i in _interests)
                      InputChip(
                        label: Text(i),
                        onDeleted: () => setState(() => _interests.remove(i)),
                      ),
                  ],
                ),
                TextField(
                  controller: _interest,
                  maxLength: 30,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    hintText: 'Foot, randonnée, jeux de société…',
                    counterText: '',
                    suffixIcon: IconButton(
                      tooltip: 'Ajouter',
                      icon: const Icon(Icons.add),
                      onPressed: _addInterest,
                    ),
                  ),
                  onSubmitted: (_) => _addInterest(),
                ),
                const SizedBox(height: 24),
                GradientButton(
                  label: 'Enregistrer',
                  icon: Icons.check_rounded,
                  loading: _busy,
                  onPressed: _save,
                ),
                const SizedBox(height: 32),
                ProfileNotesSection(profileId: _me, displayName: _name.text),
                const SizedBox(height: 32),
                UserActivities(userId: _me, includeJoined: true),
                const SizedBox(height: 32),
                Text('Membres bloqués', style: text.titleMedium),
                const SizedBox(height: 8),
                if (_blocked.isEmpty)
                  const Text('Aucun.')
                else
                  for (final b in _blocked)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(_blockedName(b)),
                      trailing: TextButton(
                        onPressed: () => _unblock(b['blocked_id'] as String),
                        child: const Text('Débloquer'),
                      ),
                    ),
                const SizedBox(height: 32),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Conditions d\'utilisation'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => openLegal(context, LegalDoc.terms),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Politique de confidentialité'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => openLegal(context, LegalDoc.privacy),
                ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _signOut,
                  icon: const Icon(Icons.logout),
                  label: const Text('Se déconnecter'),
                ),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _busy ? null : _deleteAccount,
                  style: TextButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.error,
                  ),
                  child: const Text('Supprimer mon compte'),
                ),
              ],
            ),
    );
  }

  String _blockedName(Map<String, dynamic> b) {
    final n = (b['profiles']?['display_name'] as String?)?.trim();
    return (n == null || n.isEmpty) ? 'Membre' : n;
  }
}
