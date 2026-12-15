import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/geo.dart';
import '../services/photos.dart';
import '../widgets/place_field.dart';
import '../widgets/ui.dart';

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
  Place? _cityPick; // ville choisie dans les suggestions
  Place? _placePick; // lieu choisi dans les suggestions (donne les coordonnées)
  XFile? _photo;
  Uint8List? _photoPreview;
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [_title, _description, _place, _city, _max]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final f = await pickPhoto();
    if (f == null) return;
    final bytes = await f.readAsBytes();
    if (!mounted) return;
    setState(() {
      _photo = f;
      _photoPreview = bytes;
    });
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
    String? photoPath;
    try {
      // La photo n'est envoyée qu'au moment de publier : pas de fichier orphelin
      // si l'utilisateur abandonne le formulaire.
      if (_photo != null) {
        photoPath = await uploadPhoto(_photo!, prefix: 'activity');
      }
      final coords = _placePick ?? _cityPick;
      await db.from('activities').insert({
        'host_id': db.auth.currentUser!.id,
        'title': _title.text.trim(),
        'description': _description.text.trim(),
        'place_name': _place.text.trim(),
        'city': _city.text.trim(),
        'lat': coords?.lat,
        'lng': coords?.lng,
        'photo_path': photoPath,
        'starts_at': _startsAt!.toUtc().toIso8601String(),
        'max_participants': _max.text.trim().isEmpty
            ? null
            : int.parse(_max.text.trim()),
      });
      if (mounted) Navigator.of(context).pop(true);
    } on PhotoException catch (e) {
      _toast(e.message);
    } catch (_) {
      if (photoPath != null) deletePhotos([photoPath]);
      _toast('Impossible de créer l\'activité. Réessaie.');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  String? _required(String? v) =>
      (v == null || v.trim().isEmpty) ? 'Champ obligatoire' : null;

  @override
  Widget build(BuildContext context) {
    final s = _startsAt;
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Nouvelle activité')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            // Photo (facultative)
            InkWell(
              onTap: _saving ? null : _pickPhoto,
              borderRadius: BorderRadius.circular(12),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: _photoPreview != null
                      ? Stack(
                          fit: StackFit.expand,
                          children: [
                            Image.memory(_photoPreview!, fit: BoxFit.cover),
                            Positioned(
                              right: 8,
                              top: 8,
                              child: IconButton.filledTonal(
                                tooltip: 'Retirer la photo',
                                icon: const Icon(Icons.close),
                                onPressed: () => setState(() {
                                  _photo = null;
                                  _photoPreview = null;
                                }),
                              ),
                            ),
                          ],
                        )
                      : Container(
                          color: colors.surfaceContainerHighest,
                          child: const Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.add_photo_alternate_outlined,
                                size: 40,
                              ),
                              SizedBox(height: 8),
                              Text('Ajouter une photo (facultatif)'),
                            ],
                          ),
                        ),
                ),
              ),
            ),
            const SizedBox(height: 16),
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
            PlaceField(
              controller: _city,
              label: 'Ville',
              icon: Icons.location_city,
              search: searchCities,
              validator: _required,
              onSelected: (p) => setState(() => _cityPick = p),
              onEdited: () => _cityPick = null,
            ),
            const SizedBox(height: 12),
            PlaceField(
              controller: _place,
              label: 'Lieu',
              hint: 'Parc, bar, stade, adresse…',
              search: (q) => searchPlaces(q, near: _cityPick),
              validator: _required,
              onEdited: () => _placePick = null,
              onSelected: (p) => setState(() {
                _placePick = p;
                // Complète la ville si elle est vide.
                if (_city.text.trim().isEmpty && p.city.isNotEmpty) {
                  _city.text = p.city;
                }
              }),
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
            Card(
              child: InfoRow(
                icon: Icons.event_rounded,
                title: s == null
                    ? 'Choisir la date et l\'heure'
                    : formatWhen(s, long: true),
                subtitle: s == null ? 'Obligatoire' : 'Touche pour modifier',
                onTap: _pickDateTime,
                padding: const EdgeInsets.all(12),
              ),
            ),
            const SizedBox(height: 24),
            GradientButton(
              label: 'Publier l\'activité',
              icon: Icons.rocket_launch_rounded,
              loading: _saving,
              onPressed: _save,
            ),
          ],
        ),
      ),
    );
  }
}
