import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Demande un motif puis enregistre un signalement (utilisateur, activité ou message).
/// [quote] : texte du message signalé, ajouté au motif pour la modération.
Future<void> showReportDialog(
  BuildContext context, {
  String? userId,
  String? activityId,
  String? quote,
  int? profileNoteId,
}) async {
  final reason = await showDialog<String>(
    context: context,
    builder: (_) => const _ReportDialog(),
  );
  if (reason == null || !context.mounted) return;

  var full = reason;
  if (quote != null) full = '$reason\n\nMessage : « $quote »';
  if (full.length > 500) full = '${full.substring(0, 499)}…';

  final db = Supabase.instance.client;
  final messenger = ScaffoldMessenger.of(context);
  try {
    await db.from('reports').insert({
      'reporter_id': db.auth.currentUser!.id,
      'reported_user_id': userId,
      'activity_id': activityId,
      'profile_note_id': ?profileNoteId,
      'reason': full,
    });
    messenger.showSnackBar(
      const SnackBar(content: Text('Merci, ton signalement a été envoyé.')),
    );
  } catch (_) {
    messenger.showSnackBar(
      const SnackBar(
        content: Text('Le signalement n\'a pas pu être envoyé. Réessaie.'),
      ),
    );
  }
}

class _ReportDialog extends StatefulWidget {
  const _ReportDialog();

  @override
  State<_ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<_ReportDialog> {
  static const _reasons = [
    'Comportement inapproprié ou harcèlement',
    'Contenu choquant ou haineux',
    'Arnaque ou spam',
    'Faux profil',
    'Autre',
  ];
  String? _choice;
  final _details = TextEditingController();

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Signaler'),
      content: SingleChildScrollView(
        child: RadioGroup<String>(
          groupValue: _choice,
          onChanged: (v) => setState(() => _choice = v),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final r in _reasons)
                RadioListTile<String>(
                  contentPadding: EdgeInsets.zero,
                  value: r,
                  title: Text(r),
                ),
              TextField(
                controller: _details,
                maxLength: 300,
                maxLines: 3,
                minLines: 1,
                decoration: const InputDecoration(
                  labelText: 'Détails (facultatif)',
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        TextButton(
          onPressed: _choice == null
              ? null
              : () {
                  final d = _details.text.trim();
                  Navigator.pop(context, d.isEmpty ? _choice : '$_choice : $d');
                },
          child: const Text('Envoyer'),
        ),
      ],
    );
  }
}
