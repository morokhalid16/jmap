import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Les documents légaux, stockés en Markdown simple dans assets/legal/
/// (les mêmes fichiers peuvent être publiés sur un site pour les boutiques d'applications).
enum LegalDoc {
  terms('Conditions d\'utilisation', 'assets/legal/cgu.md'),
  privacy('Politique de confidentialité', 'assets/legal/confidentialite.md');

  const LegalDoc(this.title, this.asset);
  final String title;
  final String asset;
}

/// Version des conditions enregistrée avec le compte au moment de l'inscription.
/// À changer quand les conditions sont modifiées de façon importante.
const termsVersion = '2026-12-15';

void openLegal(BuildContext context, LegalDoc doc) {
  Navigator.of(
    context,
  ).push(MaterialPageRoute(builder: (_) => LegalPage(doc: doc)));
}

class LegalPage extends StatelessWidget {
  const LegalPage({super.key, required this.doc});

  final LegalDoc doc;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(doc.title)),
      body: FutureBuilder<String>(
        future: rootBundle.loadString(doc.asset),
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          return ListView(
            padding: const EdgeInsets.all(24),
            children: _render(context, snap.data!),
          );
        },
      ),
    );
  }

  /// Rendu minimal : titres (#, ##), listes (- ) et paragraphes, gras **…**.
  List<Widget> _render(BuildContext context, String md) {
    final text = Theme.of(context).textTheme;
    final out = <Widget>[];
    for (final block in md.split(RegExp(r'\n\s*\n'))) {
      final b = block.trim();
      if (b.isEmpty) continue;
      if (b.startsWith('# ')) {
        out.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(b.substring(2), style: text.headlineSmall),
          ),
        );
      } else if (b.startsWith('## ')) {
        out.add(
          Padding(
            padding: const EdgeInsets.only(top: 16, bottom: 8),
            child: Text(b.substring(3), style: text.titleMedium),
          ),
        );
      } else if (b.startsWith('- ')) {
        for (final item in b.split('\n')) {
          out.add(
            Padding(
              padding: const EdgeInsets.only(left: 8, bottom: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('•  '),
                  Expanded(
                    child: _rich(item.replaceFirst(RegExp(r'^-\s*'), '')),
                  ),
                ],
              ),
            ),
          );
        }
        out.add(const SizedBox(height: 6));
      } else {
        out.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _rich(b.replaceAll('\n', ' ')),
          ),
        );
      }
    }
    return out;
  }

  Widget _rich(String s) {
    final parts = s.split('**');
    return Text.rich(
      TextSpan(
        children: [
          for (var i = 0; i < parts.length; i++)
            TextSpan(
              text: parts[i],
              style: i.isOdd
                  ? const TextStyle(fontWeight: FontWeight.bold)
                  : null,
            ),
        ],
      ),
    );
  }
}
