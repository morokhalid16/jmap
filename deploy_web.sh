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
npx --yes wrangler@4 deploy
echo "En ligne : https://jmap.pdfgratuit.com"
