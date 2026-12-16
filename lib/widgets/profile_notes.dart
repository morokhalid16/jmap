import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/photos.dart';
import 'report_dialog.dart';
import 'ui.dart';

/// Section « Tu penses quoi de … ? » : avis anonymes (texte et/ou photo).
/// Les membres ne voient jamais qui a écrit ; la modération, elle, peut le savoir.
class ProfileNotesSection extends StatefulWidget {
  const ProfileNotesSection({
    super.key,
    required this.profileId,
    required this.displayName,
    this.canWrite = true,
  });

  final String profileId;
  final String displayName;

  /// Faux si l'un des deux a bloqué l'autre.
  final bool canWrite;

  @override
  State<ProfileNotesSection> createState() => _ProfileNotesSectionState();
}

class _ProfileNotesSectionState extends State<ProfileNotesSection> {
  final _db = Supabase.instance.client;
  late final String _me = _db.auth.currentUser!.id;
  late bool _isMine = widget.profileId == _me;

  final _input = TextEditingController();
  XFile? _photo;
  Uint8List? _preview;
  bool _sending = false;

  List<Map<String, dynamic>>? _notes;
  bool _error = false;

  String get _firstName {
    final n = widget.displayName.trim();
    return n.isEmpty ? 'ce membre' : n.split(RegExp(r'\s+')).first;
  }

  @override
  void initState() {
    super.initState();
    _isMine = widget.profileId == _me;
    _load();
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final rows = await _db.rpc(
        'profile_notes_for',
        params: {'p_profile': widget.profileId},
      );
      if (!mounted) return;
      setState(() {
        _notes = List<Map<String, dynamic>>.from(rows as List);
        _error = false;
      });
    } catch (e) {
      debugPrint('Avis anonymes : $e');
      if (mounted) setState(() => _error = true);
    }
  }

  Future<void> _pick() async {
    final f = await pickPhoto();
    if (f == null) return;
    final bytes = await f.readAsBytes();
    if (!mounted) return;
    setState(() {
      _photo = f;
      _preview = bytes;
    });
  }

  Future<void> _publish() async {
    final body = _input.text.trim();
    if (_sending) return;
    if (body.isEmpty && _photo == null) {
      _toast('Écris un avis ou ajoute une photo.');
      return;
    }
    setState(() => _sending = true);
    String? path;
    try {
      if (_photo != null) path = await uploadNotePhoto(_photo!);
      await _db.from('profile_notes').insert({
        'profile_id': widget.profileId,
        'author_id': _me,
        'body': body,
        'photo_path': path,
      });
      if (!mounted) return;
      _input.clear();
      setState(() {
        _photo = null;
        _preview = null;
      });
      FocusScope.of(context).unfocus();
      _toast('Ton avis anonyme est publié.');
      await _load();
    } on PhotoException catch (e) {
      _toast(e.message);
    } catch (e) {
      debugPrint('Publication de l\'avis : $e');
      if (path != null) deleteNotePhotos([path]);
      _toast(
        '$e'.contains('row-level security')
            ? 'Impossible de publier (trop d\'avis en peu de temps, ou membre bloqué).'
            : 'Avis non publié. Réessaie.',
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _delete(Map<String, dynamic> n) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Supprimer cet avis ?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Supprimer'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final photo = await _db.rpc(
        'delete_profile_note',
        params: {'p_id': n['id']},
      );
      if (photo is String) await deleteNotePhotos([photo]);
      setState(() => _notes?.removeWhere((x) => x['id'] == n['id']));
    } catch (e) {
      debugPrint('Suppression de l\'avis : $e');
      _toast('Suppression impossible. Réessaie.');
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final notes = _notes;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _isMine
              ? 'Ce qu\'on pense de toi'
              : 'Tu penses quoi de $_firstName ?',
          style: text.titleLarge?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            Icon(
              Icons.visibility_off_rounded,
              size: 16,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                _isMine
                    ? 'Les avis sont anonymes. Tu peux supprimer ou signaler ceux qui ne te plaisent pas.'
                    : 'Ton nom ne sera pas affiché.',
                style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (!_isMine && widget.canWrite) _composer(scheme, text),
        if (_error)
          TextButton.icon(
            onPressed: _load,
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('Impossible de charger les avis. Réessayer'),
          )
        else if (notes == null)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (notes.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              _isMine
                  ? 'Personne n\'a encore laissé d\'avis.'
                  : 'Aucun avis pour l\'instant. Sois le premier !',
              textAlign: TextAlign.center,
              style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
          )
        else
          for (final n in notes)
            _NoteCard(
              note: n,
              onDelete: n['can_delete'] == true ? () => _delete(n) : null,
              onReport: n['mine'] == true
                  ? null
                  : () => showReportDialog(
                      context,
                      quote: (n['body'] as String).isEmpty
                          ? '(photo)'
                          : n['body'] as String,
                      profileNoteId: (n['id'] as num).toInt(),
                    ),
            ),
      ],
    );
  }

  Widget _composer(ColorScheme scheme, TextTheme text) {
    final preview = _preview;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  minLines: 2,
                  maxLines: 6,
                  maxLength: 1000,
                  textCapitalization: TextCapitalization.sentences,
                  // Entrée publie l'avis (au lieu d'aller à la ligne)
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _publish(),
                  onEditingComplete: () {}, // garde le champ actif
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Écris ce que tu penses de $_firstName…',
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    counterText: '',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: _sending
                    ? const SizedBox(
                        width: 40,
                        height: 40,
                        child: Padding(
                          padding: EdgeInsets.all(10),
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : RoundGradientButton(
                        icon: Icons.send_rounded,
                        tooltip: 'Publier',
                        onPressed: _publish,
                        size: 40,
                      ),
              ),
            ],
          ),
          if (preview != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Image.memory(
                      preview,
                      height: 160,
                      width: double.infinity,
                      fit: BoxFit.cover,
                    ),
                  ),
                  Positioned(
                    top: 6,
                    right: 6,
                    child: IconButton.filled(
                      tooltip: 'Retirer la photo',
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.black54,
                      ),
                      onPressed: () => setState(() {
                        _photo = null;
                        _preview = null;
                      }),
                      icon: const Icon(Icons.close, color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
          Row(
            children: [
              TextButton.icon(
                onPressed: _sending ? null : _pick,
                icon: const Icon(Icons.add_photo_alternate_rounded),
                label: Text(preview == null ? 'Photo' : 'Changer'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _NoteCard extends StatelessWidget {
  const _NoteCard({required this.note, this.onDelete, this.onReport});

  final Map<String, dynamic> note;
  final VoidCallback? onDelete;
  final VoidCallback? onReport;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final body = (note['body'] as String).trim();
    final photo = note['photo_path'] as String?;
    final at = DateTime.parse(note['created_at'] as String).toLocal();
    final mine = note['mine'] == true;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 4, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: scheme.surfaceContainerHighest,
                  child: Icon(
                    Icons.visibility_off_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        mine ? 'Anonyme (toi)' : 'Anonyme',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      Text(
                        timeAgo(at),
                        style: text.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onDelete != null || onReport != null)
                  PopupMenuButton<String>(
                    tooltip: 'Options',
                    onSelected: (v) =>
                        v == 'delete' ? onDelete?.call() : onReport?.call(),
                    itemBuilder: (_) => [
                      if (onDelete != null)
                        const PopupMenuItem(
                          value: 'delete',
                          child: Text('Supprimer'),
                        ),
                      if (onReport != null)
                        const PopupMenuItem(
                          value: 'report',
                          child: Text('Signaler'),
                        ),
                    ],
                  ),
              ],
            ),
            if (body.isNotEmpty) ...[
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Text(body, style: text.bodyLarge),
              ),
            ],
            if (photo != null) ...[
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: GestureDetector(
                  onTap: () => _showFull(context, notePhotoUrl(photo)),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 320),
                      child: Image.network(
                        notePhotoUrl(photo),
                        width: double.infinity,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const SizedBox(
                          height: 80,
                          child: Center(child: Icon(Icons.broken_image)),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _showFull(BuildContext context, String url) {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(12),
        child: GestureDetector(
          onTap: () => Navigator.pop(ctx),
          child: InteractiveViewer(child: Image.network(url)),
        ),
      ),
    );
  }
}
