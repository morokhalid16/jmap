import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Formulaire de création d'une activité. Renvoie `true` si une activité a été créée.
class CreateActivityPage extends StatefulWidget {
  const CreateActivityPage({super.key});

  @override
  State<CreateActivityPage> createState() => _CreateActivityPageState();
}

class _CreateActivityPageState extends State<CreateActivityPage> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _place = TextEditingController();
  final _city = TextEditingController();
  final _max = TextEditingController();
  DateTime? _startsAt;
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [_title, _description, _place, _city, _max]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickDateTime() async {
    final now = DateTime.now();
    final initial = _startsAt ?? now.add(const Duration(hours: 2));
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null) return;
    setState(() {
      _startsAt = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
    });
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (_startsAt == null || _startsAt!.isBefore(DateTime.now())) {
      _toast('Choisis une date et une heure à venir.');
      return;
    }
    setState(() => _saving = true);
    final db = Supabase.instance.client;
    try {
      await db.from('activities').insert({
        'host_id': db.auth.currentUser!.id,
        'title': _title.text.trim(),
        'description': _description.text.trim(),
        'place_name': _place.text.trim(),
        'city': _city.text.trim(),
        'starts_at': _startsAt!.toUtc().toIso8601String(),
        'max_participants': _max.text.trim().isEmpty
            ? null
            : int.parse(_max.text.trim()),
      });
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      _toast('Impossible de créer l\'activité. Réessaie.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  String? _required(String? v) =>
      (v == null || v.trim().isEmpty) ? 'Champ obligatoire' : null;

  @override
  Widget build(BuildContext context) {
    final s = _startsAt;
    return Scaffold(
      appBar: AppBar(title: const Text('Nouvelle activité')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            TextFormField(
              controller: _title,
              maxLength: 100,
              decoration: const InputDecoration(
                labelText: 'Titre',
                hintText: 'Foot à 5, verre en terrasse…',
              ),
              validator: (v) => (v == null || v.trim().length < 3)
                  ? 'Au moins 3 caractères'
                  : null,
            ),
            TextFormField(
              controller: _description,
              maxLength: 1000,
              maxLines: 4,
              minLines: 2,
              decoration: const InputDecoration(
                labelText: 'Description (facultatif)',
              ),
            ),
            TextFormField(
              controller: _place,
              decoration: const InputDecoration(
                labelText: 'Lieu',
                hintText: 'Parc, bar, adresse…',
              ),
              validator: _required,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _city,
              decoration: const InputDecoration(labelText: 'Ville'),
              validator: _required,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _max,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Nombre max de personnes, toi compris (facultatif)',
              ),
              validator: (v) {
                if (v == null || v.trim().isEmpty) return null;
                final n = int.tryParse(v.trim());
                return (n == null || n < 2) ? 'Au moins 2' : null;
              },
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: _pickDateTime,
              icon: const Icon(Icons.event),
              label: Text(
                s == null
                    ? 'Choisir la date et l\'heure'
                    : 'Le ${s.day}/${s.month} à ${s.hour}h${s.minute.toString().padLeft(2, '0')}',
              ),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: const Text('Publier'),
            ),
          ],
        ),
      ),
    );
  }
}
