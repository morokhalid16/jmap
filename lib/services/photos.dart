import 'dart:math';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Photos stockées dans le bucket Supabase « photos », chacune dans le dossier
/// de son auteur : `<user_id>/<prefixe>-<horodatage>.<ext>`.
/// En base, on enregistre seulement ce chemin (jamais une URL libre).
const _bucket = 'photos';

const _types = {
  'jpg': 'image/jpeg',
  'jpeg': 'image/jpeg',
  'png': 'image/png',
  'webp': 'image/webp',
};

class PhotoException implements Exception {
  PhotoException(this.message);
  final String message;
}

SupabaseClient get _db => Supabase.instance.client;

/// Ouvre la galerie. Renvoie null si l'utilisateur annule.
/// L'image est réduite et compressée sur le téléphone avant l'envoi.
Future<XFile?> pickPhoto() => ImagePicker().pickImage(
  source: ImageSource.gallery,
  maxWidth: 1600,
  maxHeight: 1600,
  imageQuality: 80,
);

/// Envoie la photo et renvoie son chemin dans le bucket.
Future<String> uploadPhoto(XFile file, {required String prefix}) async {
  final (bytes, ext, type) = await _checked(file);
  final path =
      '${_db.auth.currentUser!.id}/$prefix-${DateTime.now().millisecondsSinceEpoch}.$ext';
  await _db.storage
      .from(_bucket)
      .uploadBinary(path, bytes, fileOptions: FileOptions(contentType: type));
  return path;
}

/// Vérifie le format et le poids, renvoie (octets, extension, type MIME).
Future<(Uint8List, String, String)> _checked(XFile file) async {
  var ext = file.name.split('.').last.toLowerCase();
  var type = _types[ext];
  // Sur le web, le nom peut ne pas avoir d'extension : on se fie au type MIME.
  if (type == null && file.mimeType != null) {
    final entry = _types.entries.where((e) => e.value == file.mimeType);
    if (entry.isNotEmpty) {
      ext = entry.first.key;
      type = entry.first.value;
    }
  }
  if (type == null) {
    throw PhotoException('Format non pris en charge (JPEG, PNG ou WebP).');
  }
  final bytes = await file.readAsBytes();
  if (bytes.length > 5 * 1024 * 1024) {
    throw PhotoException('Photo trop lourde (5 Mo maximum).');
  }
  return (bytes, ext, type);
}

// ---------------------------------------------------------------------------
// Photos des avis anonymes : bucket « notes », chemin `anon/<aléatoire>.<ext>`
// (le chemin ne doit pas révéler l'auteur, contrairement au bucket « photos »).

const _notesBucket = 'notes';

String _randomName() {
  final r = Random.secure();
  return List.generate(24, (_) => r.nextInt(36).toRadixString(36)).join();
}

Future<String> uploadNotePhoto(XFile file) async {
  final (bytes, ext, type) = await _checked(file);
  final path = 'anon/${_randomName()}.$ext';
  await _db.storage
      .from(_notesBucket)
      .uploadBinary(path, bytes, fileOptions: FileOptions(contentType: type));
  return path;
}

String notePhotoUrl(String path) =>
    _db.storage.from(_notesBucket).getPublicUrl(path);

Future<void> deleteNotePhotos(List<String> paths) async {
  if (paths.isEmpty) return;
  try {
    await _db.storage.from(_notesBucket).remove(paths);
  } catch (_) {}
}

/// Supprime les photos d'avis envoyées par l'utilisateur (suppression de compte).
/// Le stockage ne liste que ses propres fichiers.
Future<void> deleteAllMyNotePhotos() async {
  try {
    final files = await _db.storage.from(_notesBucket).list(path: 'anon');
    await deleteNotePhotos([for (final f in files) 'anon/${f.name}']);
  } catch (_) {}
}

/// URL publique d'une photo à partir de son chemin.
String photoUrl(String path) => _db.storage.from(_bucket).getPublicUrl(path);

/// Supprime des photos (sans échouer si elles n'existent plus).
Future<void> deletePhotos(List<String> paths) async {
  if (paths.isEmpty) return;
  try {
    await _db.storage.from(_bucket).remove(paths);
  } catch (_) {}
}

/// Supprime toutes les photos de l'utilisateur connecté (suppression de compte).
Future<void> deleteAllMyPhotos() async {
  final me = _db.auth.currentUser!.id;
  try {
    final files = await _db.storage.from(_bucket).list(path: me);
    await deletePhotos([for (final f in files) '$me/${f.name}']);
  } catch (_) {}
}
