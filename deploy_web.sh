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
import hashlib, json, os, shutil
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
        # Copie (pas de renommage) : un navigateur qui a gardé l'ancienne liste
        # des polices trouve encore le fichier sous son nom d'origine.
        shutil.copyfile(path, os.path.join(root, new))
        font['asset'] = new
json.dump(manifest, open(manifest_path, 'w'))
print('Polices avec empreinte :', [f['asset'] for fam in manifest for f in fam['fonts']])
PY

# Même principe pour le code de l'app : les iPhone (surtout l'app ajoutée à
# l'écran d'accueil) gardent longtemps main.dart.js en mémoire.
python3 - <<'PY'
import hashlib, os, re
root = 'build/web'
main = os.path.join(root, 'main.dart.js')
h = hashlib.sha256(open(main, 'rb').read()).hexdigest()[:10]
os.rename(main, os.path.join(root, f'main.dart.{h}.js'))
boot = os.path.join(root, 'flutter_bootstrap.js')
code = open(boot).read()
assert '"main.dart.js"' in code, 'flutter_bootstrap.js a changé de format'
code = code.replace('"main.dart.js"', f'"main.dart.{h}.js"')
open(boot, 'w').write(code)
bh = hashlib.sha256(code.encode()).hexdigest()[:10]
index = os.path.join(root, 'index.html')
html = open(index).read()
html, n = re.subn(r'src="flutter_bootstrap\.js[^"]*"', f'src="flutter_bootstrap.js?v={bh}"', html)
assert n == 1, 'balise flutter_bootstrap.js introuvable'
open(index, 'w').write(html)
print(f'Code de l\'app : main.dart.{h}.js')
PY
npx --yes wrangler@4 deploy
echo "En ligne : https://jmap.pdfgratuit.com"
