#!/usr/bin/env bash
# Compile l'app web avec les clés de env.json et la publie sur Cloudflare.
# Première fois : npx wrangler login (ouvre le navigateur pour te connecter à Cloudflare).
set -euo pipefail
cd "$(dirname "$0")"

if grep -q REMPLACE_MOI env.json; then
  echo "Remplis d'abord env.json avec tes clés Supabase." >&2
  exit 1
fi

rm -rf .dart_tool/flutter_build  # évite un cache périmé (plugins web manquants)
flutter build web --release --dart-define-from-file=env.json

# Les polices d'icônes sont réduites aux icônes utilisées et changent à chaque
# version sans changer de nom : on ajoute une empreinte au nom du fichier pour
# qu'aucun navigateur ne garde une ancienne version (icônes invisibles).
python3 - <<'PY'
import hashlib, json, os
root = 'build/web/assets'
manifest_path = os.path.join(root, 'FontManifest.json')
manifest = json.load(open(manifest_path))
for family in manifest:
    for font in family['fonts']:
        old = font['asset']
        path = os.path.join(root, old)
        digest = hashlib.sha256(open(path, 'rb').read()).hexdigest()[:10]
        base, ext = os.path.splitext(old)
        new = f'{base}.{digest}{ext}'
        os.rename(path, os.path.join(root, new))
        font['asset'] = new
json.dump(manifest, open(manifest_path, 'w'))
print('Polices renommées :', [f['asset'] for fam in manifest for f in fam['fonts']])
PY
npx --yes wrangler@4 deploy
echo "En ligne : https://jmap.pdfgratuit.com"
