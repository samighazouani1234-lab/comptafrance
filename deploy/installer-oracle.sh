#!/usr/bin/env bash
# Installe (ou met à jour) ComptaFrance sur le serveur Oracle, à côté d'Élite, AXIOM et Sup.
# Adresse finale : https://compta.144-24-196-233.sslip.io
#
# Usage, sur le serveur (connecté en SSH) :
#   curl -fsSL https://raw.githubusercontent.com/samighazouani1234-lab/comptafrance/main/deploy/installer-oracle.sh | bash -s -- "CLE_ANON_SUPABASE"
# Relancer la même commande plus tard = mise à jour depuis GitHub (la clé est gardée).
set -euo pipefail

DOMAINE="${DOMAINE:-compta.144-24-196-233.sslip.io}"
SRC=/opt/comptafrance-src
WEB=/var/www/comptafrance
ENVF=/opt/comptafrance.env
SUPA_URL="https://flvmpyfbghowaqygzdza.supabase.co"

echo "== 1. Clé Supabase"
if [ -n "${1:-}" ]; then
  printf 'VITE_SUPABASE_URL=%s\nVITE_SUPABASE_ANON_KEY=%s\n' "$SUPA_URL" "$1" | sudo tee "$ENVF" >/dev/null
  sudo chmod 644 "$ENVF"
fi
[ -f "$ENVF" ] || { echo "ERREUR : donnez la clé anon Supabase en argument (première installation)."; exit 1; }

echo "== 2. Node.js"
if ! command -v node >/dev/null || [ "$(node -p 'process.versions.node.split(".")[0]')" -lt 18 ]; then
  curl -fsSL https://deb.nodesource.com/setup_22.x | sudo -E bash -
  sudo apt-get install -y nodejs
fi
command -v git >/dev/null || sudo apt-get install -y git

echo "== 3. Code depuis GitHub"
if [ -d "$SRC/.git" ]; then
  sudo git -C "$SRC" fetch -q --depth 1 origin main && sudo git -C "$SRC" reset -q --hard origin/main
else
  sudo git clone -q --depth 1 https://github.com/samighazouani1234-lab/comptafrance "$SRC"
fi
sudo chown -R "$USER" "$SRC"

echo "== 4. Construction"
cd "$SRC"
cp "$ENVF" .env.production
npm install --no-audit --no-fund
npm run build
[ -f dist/index.html ] || { echo "ERREUR : construction ratée (dist/index.html absent)."; exit 1; }

echo "== 5. Mise en ligne des fichiers"
sudo mkdir -p "$WEB"
sudo rsync -a --delete dist/ "$WEB/" 2>/dev/null || { sudo rm -rf "$WEB"/*; sudo cp -r dist/. "$WEB/"; }
sudo chmod -R a+rX "$WEB"

echo "== 6. Serveur web"
if command -v caddy >/dev/null && [ -f /etc/caddy/Caddyfile ]; then
  if ! grep -q "$DOMAINE" /etc/caddy/Caddyfile; then
    sudo cp /etc/caddy/Caddyfile "/etc/caddy/Caddyfile.avant-compta.$(date +%s)"
    sudo tee -a /etc/caddy/Caddyfile >/dev/null <<EOF

$DOMAINE {
	root * $WEB
	encode gzip
	try_files {path} /index.html
	file_server
}
EOF
  fi
  sudo caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
  sudo systemctl reload caddy
elif command -v nginx >/dev/null; then
  CONF=/etc/nginx/sites-available/comptafrance
  if [ ! -f "$CONF" ]; then
    sudo tee "$CONF" >/dev/null <<EOF
server {
  listen 80;
  server_name $DOMAINE;
  root $WEB;
  index index.html;
  location / { try_files \$uri /index.html; }
}
EOF
    sudo ln -sf "$CONF" /etc/nginx/sites-enabled/comptafrance
  fi
  sudo nginx -t && sudo systemctl reload nginx
  if command -v certbot >/dev/null; then
    sudo certbot --nginx -n --agree-tos --register-unsafely-without-email -d "$DOMAINE" --redirect || echo "ATTENTION : cadenas HTTPS non obtenu, site en http pour l'instant."
  fi
else
  echo "ERREUR : ni Caddy ni Nginx trouvé sur le serveur."; exit 1
fi

echo
echo "OK : ComptaFrance est en ligne sur https://$DOMAINE"
