import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../services/geo.dart';
import '../services/photos.dart';
import '../widgets/place_field.dart';
import '../widgets/ui.dart';
import '../widgets/mentions.dart';

/// Formulaire de création d'une activité, ou de modification si [activity] est donné.
/// Renvoie `true` si l'activité a été créée ou modifiée.
class CreateActivityPage extends StatefulWidget {
  const CreateActivityPage({super.key, this.activity, this.goingCount = 1});

  /// Activité à modifier (ligne de la table activities), ou null pour en créer une.
  final Map<String, dynamic>? activity;

  /// Nombre de personnes déjà inscrites, organisateur compris (modification).
  final int goingCount;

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
  XFile? _photo; // nouvelle photo choisie
  Uint8List? _photoPreview;
  String? _existingPhoto; // photo actuelle de l'activité (modification)
  bool _saving = false;

  bool get _editing => widget.activity != null;

  @override
  void initState() {
    super.initState();
    final a = widget.activity;
    if (a == null) return;
    _title.text = a['title'] as String;
    _description.text = a['description'] as String? ?? '';
    _place.text = a['place_name'] as String;
    _city.text = a['city'] as String;
    final max = a['max_participants'] as int?;
    if (max != null) _max.text = '$max';
    _startsAt = DateTime.parse(a['starts_at'] as String).toLocal();
    _existingPhoto = a['photo_path'] as String?;
  }

  /// Coordonnées à enregistrer : la suggestion choisie, sinon les anciennes
  /// si le lieu et la ville n'ont pas été modifiés à la main.
  ({double? lat, double? lng}) _coords() {
    final pick = _placePick ?? _cityPick;
    if (pick != null) return (lat: pick.lat, lng: pick.lng);
    final a = widget.activity;
    if (a != null &&
        _place.text.trim() == a['place_name'] &&
        _city.text.trim() == a['city']) {
      return (
        lat: (a['lat'] as num?)?.toDouble(),
        lng: (a['lng'] as num?)?.toDouble(),
      );
    }
    return (lat: null, lng: null);
  }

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
      initialDate: initial.isBefore(now) ? now : initial,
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
    final max = _max.text.trim().isEmpty ? null : int.parse(_max.text.trim());
    if (_editing && max != null && max < widget.goingCount) {
      _toast(
        '${widget.goingCount} personnes sont déjà inscrites : '
        'choisis au moins ${widget.goingCount} places.',
      );
      return;
    }
    setState(() => _saving = true);
    final db = Supabase.instance.client;
    String? newPhoto;
    try {
      // La photo n'est envoyée qu'au moment d'enregistrer : pas de fichier orphelin
      // si l'utilisateur abandonne le formulaire.
      if (_photo != null) {
        newPhoto = await uploadPhoto(_photo!, prefix: 'activity');
      }
      final coords = _coords();
      final values = {
        'title': _title.text.trim(),
        'description': _description.text.trim(),
        'place_name': _place.text.trim(),
        'city': _city.text.trim(),
        'lat': coords.lat,
        'lng': coords.lng,
        'photo_path': newPhoto ?? _existingPhoto,
        'starts_at': _startsAt!.toUtc().toIso8601String(),
        'max_participants': max,
      };
      if (_editing) {
        await db
            .from('activities')
            .update(values)
            .eq('id', widget.activity!['id']);
        // L'ancienne photo a été remplacée ou retirée : on la supprime.
        final old = widget.activity!['photo_path'] as String?;
        if (old != null && old != values['photo_path']) deletePhotos([old]);
      } else {
        await db.from('activities').insert({
          ...values,
          'host_id': db.auth.currentUser!.id,
        });
      }
      if (mounted) Navigator.of(context).pop(true);
    } on PhotoException catch (e) {
      _toast(e.message);
    } catch (e) {
      debugPrint('Enregistrement de l\'activité : $e');
      if (newPhoto != null) deletePhotos([newPhoto]);
      _toast(
        _editing
            ? 'Impossible d\'enregistrer les modifications. Réessaie.'
            : 'Impossible de créer l\'activité. Réessaie.',
      );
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
      appBar: AppBar(
        title: Text(_editing ? 'Modifier l\'activité' : 'Nouvelle activité'),
      ),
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
                  child: _photoPreview != null || _existingPhoto != null
                      ? Stack(
                          fit: StackFit.expand,
                          children: [
                            if (_photoPreview != null)
                              Image.memory(_photoPreview!, fit: BoxFit.cover)
                            else
                              Image.network(
                                photoUrl(_existingPhoto!),
                                fit: BoxFit.cover,
                              ),
                            Positioned(
                              left: 8,
                              bottom: 8,
                              child: InfoPill(
                                icon: Icons.photo_camera_rounded,
                                label: 'Changer la photo',
                                onDark: true,
                              ),
                            ),
                            Positioned(
                              right: 8,
                              top: 8,
                              child: IconButton.filledTonal(
                                tooltip: 'Retirer la photo',
                                icon: const Icon(Icons.close),
                                onPressed: () => setState(() {
                                  _photo = null;
                                  _photoPreview = null;
                                  _existingPhoto = null;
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
                helperText: 'Tape @ pour identifier un ami',
              ),
            ),
            MentionSuggestions(controller: _description),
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
              label: _editing ? 'Enregistrer' : 'Publier l\'activité',
              icon: _editing
                  ? Icons.check_rounded
                  : Icons.rocket_launch_rounded,
              loading: _saving,
              onPressed: _save,
            ),
          ],
        ),
      ),
    );
  }
}
