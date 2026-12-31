#!/usr/bin/env bash
# As root: publish the model server (vLLM on 127.0.0.1) as an OpenAI-compatible API at https://<domain>/llm/v1
#   sudo ./apache-setup.sh --domain dgxspark.example.com --key-file /home/USER/glimmer/api-key [--port 8006] [--email you@example.com]
#   sudo ./apache-setup.sh --domain dgxspark.example.com --remove      take the endpoint down again
#        ./apache-setup.sh --render KEY [--port 8006]                  print the Apache block only (no root)
# install.sh prints the first command with the right values filled in. Safe to run again, for example after
# replacing the key file.
#
# What it changes:
#   - installs apache2 if it is missing, and enables the modules proxy, proxy_http, headers, env and ssl
#   - if no HTTPS site for the domain exists yet: adds a plain site for it, installs certbot and gets a Let's
#     Encrypt certificate (the domain must point here, ports 80 and 443 must be reachable from the internet)
#   - writes /etc/apache2/llm-api.conf (root only: it holds the key) and adds one Include line to the HTTPS site
#     of the domain (backup beside it as *.bak-llm-api), then reloads Apache
# The model server is not touched and keeps listening on 127.0.0.1 only. Callers must send
# "Authorization: Bearer <key>"; anything else gets 403. Only /v1/ is mapped, so vLLM's /metrics, /tokenize and
# /health stay private. The key is never accepted over plain HTTP: the endpoint exists on the HTTPS site only.
# Optional: LLM_API_ALLOW="203.0.113.7 198.51.100.0/24" also restricts callers by address.
set -euo pipefail
CONF=/etc/apache2/llm-api.conf; PREFIX=/llm/v1/
DOMAIN=; KEYFILE=; PORT=8006; EMAIL=; MODE=install; RENDER_KEY=
while [ $# -gt 0 ]; do
  case $1 in
    --domain) DOMAIN=$2; shift 2 ;;   --key-file) KEYFILE=$2; shift 2 ;;
    --port) PORT=$2; shift 2 ;;       --email) EMAIL=$2; shift 2 ;;
    --remove) MODE=remove; shift ;;   --render) MODE=render; RENDER_KEY=$2; shift 2 ;;
    -h|--help) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
done
[[ $PORT =~ ^[0-9]+$ ]] || { echo "--port must be a number" >&2; exit 1; }

render() {  # $1 = key
  local allow=""
  [ -n "${LLM_API_ALLOW:-}" ] && allow="        Require ip $LLM_API_ALLOW"$'\n'
  cat <<CONF
# Model API (maluos-spark-glimmer-setup, apache-setup.sh). Contains the API key: keep this file root-only.
<Location "$PREFIX">
    <RequireAll>
        Require expr "%{HTTP:Authorization} == 'Bearer $1'"
$allow    </RequireAll>
    # Token streaming: flush every packet, never compress, allow long generations.
    ProxyPass "http://127.0.0.1:$PORT/v1/" flushpackets=on retry=0 timeout=1800 keepalive=On
    ProxyPassReverse "http://127.0.0.1:$PORT/v1/"
    SetEnv no-gzip 1
    SetEnv dont-vary 1
    RequestHeader unset Authorization
    RequestHeader unset Cookie
    Header set Cache-Control "no-store"
    Header set X-Accel-Buffering "no"
</Location>
CONF
}
if [ "$MODE" = render ]; then render "$RENDER_KEY"; exit 0; fi

[ "$(id -u)" = 0 ] || { echo "run with sudo" >&2; exit 1; }
[[ $DOMAIN =~ ^[A-Za-z0-9.-]+$ ]] && [[ $DOMAIN != *example.com ]] || { echo "give the Spark's own domain: --domain <domain>" >&2; exit 1; }

tls_site() {  # the enabled HTTPS site file that names the domain
  local f
  for f in /etc/apache2/sites-enabled/*.conf; do
    [ -f "$f" ] || continue
    if grep -Eq "^\s*ServerName\s+$DOMAIN\s*$" "$f" && grep -Eq '<VirtualHost[^>]*:443>' "$f"; then readlink -f "$f"; return 0; fi
  done
  return 1
}

if [ "$MODE" = remove ]; then
  if SITE=$(tls_site); then sed -i "\|Include $CONF|d" "$SITE"; fi
  rm -f "$CONF"
  apache2ctl configtest && systemctl reload apache2
  echo "endpoint removed"; exit 0
fi

[ -s "$KEYFILE" ] || { echo "give the key file install.sh created: --key-file <path>" >&2; exit 1; }
KEY=$(cat "$KEYFILE")
[[ $KEY =~ ^[A-Za-z0-9_-]{32,}$ ]] || { echo "$KEYFILE: the key must be 32 or more characters of A-Z a-z 0-9 _ -" >&2; exit 1; }

export DEBIAN_FRONTEND=noninteractive
if ! command -v apache2ctl >/dev/null; then
  echo "installing apache2"; apt-get update -qq; apt-get install -y -qq apache2
fi
command -v curl >/dev/null || apt-get install -y -qq curl
a2enmod -q proxy proxy_http headers env ssl
systemctl enable --now apache2 >/dev/null 2>&1 || true

if ! SITE=$(tls_site); then
  echo "no HTTPS site for $DOMAIN yet: getting a Let's Encrypt certificate"
  if ! grep -Eqs "^\s*ServerName\s+$DOMAIN\s*$" /etc/apache2/sites-enabled/*.conf; then
    cat > /etc/apache2/sites-available/glimmer-api.conf <<EOF
# Site for the model API host (maluos-spark-glimmer-setup). certbot adds the HTTPS twin of this file.
<VirtualHost *:80>
    ServerName $DOMAIN
    DocumentRoot /var/www/html
</VirtualHost>
EOF
    a2ensite -q glimmer-api
    apache2ctl configtest && systemctl reload apache2
  fi
  command -v certbot >/dev/null || { apt-get update -qq; apt-get install -y -qq certbot python3-certbot-apache; }
  if [ -n "$EMAIL" ]; then WHO=(-m "$EMAIL"); else WHO=(--register-unsafely-without-email); fi
  certbot --apache -d "$DOMAIN" --non-interactive --agree-tos "${WHO[@]}" ||
    { echo "certbot could not get a certificate: check that $DOMAIN points at this machine and ports 80 and 443 are open" >&2; exit 1; }
  SITE=$(tls_site) || { echo "certbot finished, but no enabled HTTPS site names $DOMAIN" >&2; exit 1; }
fi
echo "HTTPS site: $SITE"

(umask 027; render "$KEY" > "$CONF"); chown root:root "$CONF"; chmod 640 "$CONF"
[ -f "$SITE.bak-llm-api" ] || cp -p "$SITE" "$SITE.bak-llm-api"
grep -q "Include $CONF" "$SITE" || sed -i "0,\\|</VirtualHost>|s||    Include $CONF\\n&|" "$SITE"

if ! apache2ctl configtest; then
  echo "Apache rejected the configuration; restoring the previous site file" >&2
  cp -p "$SITE.bak-llm-api" "$SITE"; rm -f "$CONF"; exit 1
fi
systemctl reload apache2
sleep 1
U=https://$DOMAIN${PREFIX}models; R=(--resolve "$DOMAIN:443:127.0.0.1")
NOKEY=$(curl -s -o /dev/null -m 10 -w '%{http_code}' "${R[@]}" "$U" || true)
WITH=$(curl -s -o /dev/null -m 10 -w '%{http_code}' "${R[@]}" -H "Authorization: Bearer $KEY" "$U" || true)
echo "without key: $NOKEY   (expect 403)"
echo "with key:    $WITH   (expect 200; 503 means Apache is right and the model server is not running yet)"
echo "base URL: https://$DOMAIN/llm/v1    key: $KEYFILE"
[ "$NOKEY" = 403 ] || { echo "the endpoint is not refusing requests without the key" >&2; exit 1; }
