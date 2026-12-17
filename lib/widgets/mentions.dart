import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../pages/profile_page.dart';
import '../pages/user_page.dart';
import 'avatar.dart';

final _mention = RegExp(r'@([A-Za-z0-9._]{3,21})');

/// Ouvre le profil correspondant à un @identifiant.
Future<void> openUsername(BuildContext context, String username) async {
  final db = Supabase.instance.client;
  final name = username.toLowerCase().replaceAll(RegExp(r'\.+$'), '');
  try {
    final p = await db
        .from('profiles')
        .select('id')
        .eq('username', name)
        .maybeSingle();
    if (!context.mounted) return;
    if (p == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('@$name introuvable.')));
      return;
    }
    final id = p['id'] as String;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => id == db.auth.currentUser?.id
            ? const ProfilePage()
            : UserPage(userId: id),
      ),
    );
  } catch (_) {}
}

/// Texte où les @identifiants sont mis en valeur et ouvrent le profil.
class MentionText extends StatefulWidget {
  const MentionText(
    this.text, {
    super.key,
    this.style,
    this.linkColor,
    this.textAlign = TextAlign.start,
  });

  final String text;
  final TextStyle? style;
  final Color? linkColor;
  final TextAlign textAlign;

  @override
  State<MentionText> createState() => _MentionTextState();
}

class _MentionTextState extends State<MentionText> {
  final _recognizers = <TapGestureRecognizer>[];

  void _clear() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _clear();
    final t = widget.text;
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in _mention.allMatches(t)) {
      // « mail@exemple.fr » n'est pas un tag.
      if (m.start > 0 && RegExp(r'[A-Za-z0-9._]').hasMatch(t[m.start - 1])) {
        continue;
      }
      if (m.start > last) spans.add(TextSpan(text: t.substring(last, m.start)));
      final r = TapGestureRecognizer()
        ..onTap = () => openUsername(context, m.group(1)!);
      _recognizers.add(r);
      spans.add(
        TextSpan(
          text: m.group(0),
          recognizer: r,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: widget.linkColor ?? Theme.of(context).colorScheme.primary,
          ),
        ),
      );
      last = m.end;
    }
    if (last < t.length) spans.add(TextSpan(text: t.substring(last)));
    return Text.rich(
      TextSpan(style: widget.style, children: spans),
      textAlign: widget.textAlign,
    );
  }
}

/// Suggestions de membres quand on tape « @… » dans un champ.
/// À placer juste au-dessus (ou en dessous) du champ concerné.
class MentionSuggestions extends StatefulWidget {
  const MentionSuggestions({super.key, required this.controller});

  final TextEditingController controller;

  @override
  State<MentionSuggestions> createState() => _MentionSuggestionsState();
}

class _MentionSuggestionsState extends State<MentionSuggestions> {
  static final _token = RegExp(r'(^|\s)@([A-Za-z0-9._]{0,20})$');

  List<Map<String, dynamic>> _results = const [];
  String? _query;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    _debounce?.cancel();
    super.dispose();
  }

  /// Le « @mot » en cours de frappe, juste avant le curseur.
  RegExpMatch? _current() {
    final v = widget.controller.value;
    final end = v.selection.isValid ? v.selection.baseOffset : v.text.length;
    if (end < 0 || end > v.text.length) return null;
    return _token.firstMatch(v.text.substring(0, end));
  }

  void _onChanged() {
    final q = _current()?.group(2)?.toLowerCase();
    if (q == _query) return;
    _query = q;
    _debounce?.cancel();
    if (q == null) {
      if (_results.isNotEmpty) setState(() => _results = const []);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 200), () => _search(q));
  }

  Future<void> _search(String q) async {
    final db = Supabase.instance.client;
    final me = db.auth.currentUser?.id;
    try {
      var req = db
          .from('profiles')
          .select('id, username, display_name, avatar_path')
          .not('username', 'is', null);
      if (q.isNotEmpty) {
        final safe = q.replaceAll(RegExp(r'[^a-z0-9._]'), '');
        req = req.or('username.ilike.$safe*,display_name.ilike.*$safe*');
      } else if (me != null) {
        // Rien tapé après « @ » : les personnes que je suis.
        final follows = await db
            .from('follows')
            .select('followed_id')
            .eq('follower_id', me)
            .limit(30);
        final ids = [for (final f in follows) f['followed_id'] as String];
        if (ids.isEmpty) {
          if (mounted && _query == q) setState(() => _results = const []);
          return;
        }
        req = req.inFilter('id', ids);
      }
      final rows = await req.limit(8);
      if (!mounted || _query != q) return;
      setState(() {
        _results = [
          for (final r in rows)
            if (r['id'] != me) Map<String, dynamic>.from(r),
        ];
      });
    } catch (_) {}
  }

  void _pick(String username) {
    final m = _current();
    if (m == null) return;
    final v = widget.controller.value;
    final end = v.selection.isValid ? v.selection.baseOffset : v.text.length;
    final start = m.start + m.group(1)!.length;
    final insert = '@$username ';
    final text = v.text.replaceRange(start, end, insert);
    widget.controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: start + insert.length),
    );
    setState(() => _results = const []);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedSize(
      duration: const Duration(milliseconds: 150),
      child: _results.isEmpty
          ? const SizedBox(width: double.infinity)
          : Container(
              height: 52,
              margin: const EdgeInsets.only(bottom: 8),
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _results.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, i) {
                  final p = _results[i];
                  return ActionChip(
                    avatar: Avatar(
                      path: p['avatar_path'] as String?,
                      radius: 12,
                    ),
                    label: Text('@${p['username']}'),
                    backgroundColor: scheme.surfaceContainerLow,
                    side: BorderSide(color: scheme.outlineVariant),
                    shape: const StadiumBorder(),
                    onPressed: () => _pick(p['username'] as String),
                  );
                },
              ),
            ),
    );
  }
}
