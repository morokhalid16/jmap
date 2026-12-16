import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../pages/activity_page.dart';
import 'ui.dart';

/// Activités d'un membre sur son profil : celles qu'il organise (à venir puis passées)
/// et, sur mon propre profil, celles auxquelles je participe.
class UserActivities extends StatefulWidget {
  const UserActivities({
    super.key,
    required this.userId,
    this.includeJoined = false,
  });

  final String userId;

  /// Ajoute la section « Je participe » (uniquement sur mon profil).
  final bool includeJoined;

  @override
  State<UserActivities> createState() => _UserActivitiesState();
}

class _UserActivitiesState extends State<UserActivities> {
  static const _fields = 'id, title, city, place_name, starts_at, photo_path';

  final _db = Supabase.instance.client;
  late Future<List<List<Map<String, dynamic>>>> _future = _load();
  bool _showPast = false;

  Future<List<List<Map<String, dynamic>>>> _load() async {
    final results = await Future.wait<dynamic>([
      _db
          .from('activities')
          .select(_fields)
          .eq('host_id', widget.userId)
          .order('starts_at', ascending: false)
          .limit(50),
      if (widget.includeJoined)
        _db
            .from('participants')
            .select('activity:activities($_fields)')
            .eq('user_id', widget.userId)
            .limit(50),
    ]);
    final hosted = List<Map<String, dynamic>>.from(results[0] as List);
    final joined = widget.includeJoined
        ? [
            for (final p in results[1] as List)
              if (p['activity'] != null) p['activity'] as Map<String, dynamic>,
          ]
        : <Map<String, dynamic>>[];
    return [hosted, joined];
  }

  Future<void> _open(String id) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => ActivityPage(activityId: id)),
    );
    if (changed == true && mounted) setState(() => _future = _load());
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final mine = widget.includeJoined;

    return FutureBuilder<List<List<Map<String, dynamic>>>>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (snap.hasError) return const SizedBox.shrink();
        final now = DateTime.now();
        bool upcoming(Map<String, dynamic> a) =>
            DateTime.parse(a['starts_at'] as String).isAfter(now);
        final hosted = snap.data![0];
        final next = hosted.where(upcoming).toList().reversed.toList();
        final past = hosted.where((a) => !upcoming(a)).toList();
        final joined = snap.data![1].where(upcoming).toList()
          ..sort(
            (a, b) =>
                (a['starts_at'] as String).compareTo(b['starts_at'] as String),
          );

        Widget empty(String msg) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            msg,
            style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionTitle(
              mine ? 'Mes activités' : 'Ses activités',
              trailing: Text(
                '${hosted.length}',
                style: text.titleMedium?.copyWith(color: scheme.primary),
              ),
            ),
            if (next.isEmpty)
              empty(
                mine
                    ? 'Aucune activité à venir. Lance-toi !'
                    : 'Aucune activité à venir.',
              )
            else
              for (final a in next)
                ActivityTile(
                  activity: a,
                  onTap: () => _open(a['id'] as String),
                ),
            if (past.isNotEmpty) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => setState(() => _showPast = !_showPast),
                  icon: Icon(_showPast ? Icons.expand_less : Icons.expand_more),
                  label: Text(
                    _showPast
                        ? 'Masquer les activités passées'
                        : 'Voir les activités passées (${past.length})',
                  ),
                ),
              ),
              if (_showPast)
                for (final a in past)
                  Opacity(
                    opacity: 0.6,
                    child: ActivityTile(
                      activity: a,
                      onTap: () => _open(a['id'] as String),
                    ),
                  ),
            ],
            if (mine) ...[
              const SizedBox(height: 16),
              SectionTitle(
                'Je participe',
                trailing: Text(
                  '${joined.length}',
                  style: text.titleMedium?.copyWith(color: scheme.primary),
                ),
              ),
              if (joined.isEmpty)
                empty('Tu ne participes à aucune activité à venir.')
              else
                for (final a in joined)
                  ActivityTile(
                    activity: a,
                    onTap: () => _open(a['id'] as String),
                  ),
            ],
          ],
        );
      },
    );
  }
}

/// Activité en version compacte : vignette, titre, date et ville.
class ActivityTile extends StatelessWidget {
  const ActivityTile({super.key, required this.activity, required this.onTap});

  final Map<String, dynamic> activity;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final a = activity;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final when = DateTime.parse(a['starts_at'] as String).toLocal();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Row(
            children: [
              SizedBox(
                width: 84,
                height: 84,
                child: ActivityCover(
                  id: a['id'] as String,
                  title: a['title'] as String,
                  photoPath: a['photo_path'] as String?,
                  iconSize: 30,
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        a['title'] as String,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        formatWhen(when),
                        style: text.bodySmall?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${a['place_name']} · ${a['city']}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Icon(
                  Icons.chevron_right,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
