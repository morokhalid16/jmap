import 'dart:convert';

import 'package:http/http.dart' as http;

/// Recherche de villes et de lieux avec Photon (https://photon.komoot.io),
/// basé sur OpenStreetMap : gratuit, sans clé, monde entier.
/// Usage équitable seulement : pour un trafic important, prévoir une instance
/// Photon hébergée par nos soins ou un service payant (Mapbox, Google Places).
class Place {
  const Place({
    required this.name,
    required this.city,
    required this.subtitle,
    required this.lat,
    required this.lng,
  });

  final String name;
  final String city;
  final String subtitle;
  final double lat;
  final double lng;
}

const _endpoint = 'https://photon.komoot.io/api/';

Future<List<Place>> _search(
  Map<String, String> params,
  List<String> layers,
) async {
  final query = [
    for (final e in params.entries)
      '${e.key}=${Uri.encodeQueryComponent(e.value)}',
    for (final l in layers) 'layer=$l',
  ].join('&');
  final res = await http
      .get(Uri.parse('$_endpoint?$query'))
      .timeout(const Duration(seconds: 8));
  if (res.statusCode != 200) return [];
  final features =
      (jsonDecode(utf8.decode(res.bodyBytes))['features'] as List?) ?? [];

  final seen = <String>{};
  final out = <Place>[];
  for (final f in features) {
    final p = f['properties'] as Map<String, dynamic>;
    final coords = f['geometry']['coordinates'] as List;
    final type = p['type'] as String?;
    final street = [
      p['housenumber'],
      p['street'],
    ].whereType<String>().join(' ');
    final name = (p['name'] as String?) ?? street;
    if (name.isEmpty) continue;
    final city =
        (p['city'] as String?) ??
        (type == 'city' ? name : (p['county'] as String?) ?? '');
    final subtitle = [
      if (street.isNotEmpty && street != name) street,
      if (city.isNotEmpty && city != name) city,
      p['state'],
      p['country'],
    ].whereType<String>().join(', ');
    // Photon renvoie parfois des doublons (même nom, même sous-titre).
    if (!seen.add('$name|$subtitle')) continue;
    out.add(
      Place(
        name: name,
        city: city,
        subtitle: subtitle,
        lat: (coords[1] as num).toDouble(),
        lng: (coords[0] as num).toDouble(),
      ),
    );
  }
  return out;
}

/// Villes, villages et quartiers correspondant à [q].
Future<List<Place>> searchCities(String q) => _search(
  {'q': q, 'lang': 'fr', 'limit': '6'},
  ['city', 'district', 'locality'],
);

/// Lieux (bar, parc, stade…) et adresses, privilégiant ceux proches de [near].
Future<List<Place>> searchPlaces(String q, {Place? near}) => _search(
  {
    'q': q,
    'lang': 'fr',
    'limit': '6',
    if (near != null) 'lat': '${near.lat}',
    if (near != null) 'lon': '${near.lng}',
  },
  ['house', 'street', 'other', 'locality', 'district', 'city'],
);
