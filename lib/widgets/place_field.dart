import 'dart:async';

import 'package:flutter/material.dart';

import '../services/geo.dart';

/// Champ texte qui propose des suggestions (villes ou lieux) pendant la saisie.
/// Taper librement reste possible ; choisir une suggestion appelle [onSelected].
class PlaceField extends StatefulWidget {
  const PlaceField({
    super.key,
    required this.controller,
    required this.label,
    required this.search,
    required this.onSelected,
    this.hint,
    this.icon = Icons.place_outlined,
    this.validator,
    this.onEdited,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final IconData icon;
  final Future<List<Place>> Function(String query) search;
  final ValueChanged<Place> onSelected;

  /// Appelé quand le texte est modifié à la main (la suggestion choisie ne vaut plus).
  final VoidCallback? onEdited;
  final FormFieldValidator<String>? validator;

  @override
  State<PlaceField> createState() => _PlaceFieldState();
}

class _PlaceFieldState extends State<PlaceField> {
  final _focus = FocusNode();
  Timer? _debounce;
  List<Place> _results = [];
  bool _searching = false;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) {
        // Laisse le temps au toucher sur une suggestion d'être pris en compte.
        Future.delayed(const Duration(milliseconds: 200), () {
          if (mounted && !_focus.hasFocus) setState(() => _results = []);
        });
      }
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _focus.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    widget.onEdited?.call();
    _debounce?.cancel();
    final q = value.trim();
    if (q.length < 2) {
      setState(() {
        _results = [];
        _searching = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 350), () => _run(q));
  }

  Future<void> _run(String q) async {
    final id = ++_requestId;
    setState(() => _searching = true);
    List<Place> results;
    try {
      results = await widget.search(q);
    } catch (_) {
      results = []; // Pas de réseau : on laisse simplement taper à la main.
    }
    // Une recherche plus récente a pris le relais : on ignore ce résultat.
    if (!mounted || id != _requestId) return;
    setState(() {
      _results = _focus.hasFocus ? results : [];
      _searching = false;
    });
  }

  void _select(Place p) {
    _debounce?.cancel();
    _requestId++;
    widget.controller.text = p.name;
    widget.onSelected(p);
    setState(() {
      _results = [];
      _searching = false;
    });
    _focus.unfocus();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          controller: widget.controller,
          focusNode: _focus,
          validator: widget.validator,
          onChanged: _onChanged,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: widget.hint,
            prefixIcon: Icon(widget.icon),
            suffixIcon: _searching
                ? const Padding(
                    padding: EdgeInsets.all(14),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : null,
          ),
        ),
        if (_results.isNotEmpty)
          Card(
            margin: const EdgeInsets.only(top: 4),
            child: Column(
              children: [
                for (final p in _results)
                  ListTile(
                    dense: true,
                    leading: Icon(widget.icon, size: 20),
                    title: Text(p.name),
                    subtitle: p.subtitle.isEmpty ? null : Text(p.subtitle),
                    onTap: () => _select(p),
                  ),
                Padding(
                  padding: const EdgeInsets.only(right: 12, bottom: 6),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      '© OpenStreetMap',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
