#!/usr/bin/env bash
# Report what is already in place on this DGX Spark, and which of the two scenarios applies. Changes nothing.
#   ./status.sh
# Last line: SCENARIO=fresh      something is not installed yet: run install.sh (and apache-setup.sh)
#            SCENARIO=installed  everything is installed, the model server is not running: run start.sh
#            SCENARIO=running    the model server is answering: start.sh still checks for other work and preloads
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

missing=0
row() { printf '%-22s %-8s %s\n' "$1" "$2" "${3:-}"; [ "$2" = MISSING ] && missing=1; return 0; }

if [ "$DK" = none ]; then row "Docker" MISSING "not installed, or not usable by $(id -un)"
else
  row "Docker" ok "$(dk version --format '{{.Server.Version}}' 2>/dev/null)"
  if gpu_docker; then row "GPU in Docker" ok; else row "GPU in Docker" MISSING "NVIDIA Container Toolkit"; fi
  if have_image; then row "vLLM image" ok "pinned build"; else row "vLLM image" MISSING "not pulled"; fi
fi
if have_weights; then row "Model weights" ok "$GLIMMER_MODELS"; else row "Model weights" MISSING "not complete in $GLIMMER_MODELS"; fi
if [ -s "$API_KEY_FILE" ]; then row "API key" ok "$API_KEY_FILE"; else row "API key" MISSING "$API_KEY_FILE"; fi
if [ -e "$APACHE_CONF" ]; then row "Apache API config" ok "$APACHE_CONF"; else row "Apache API config" MISSING "run apache-setup.sh"; fi
if [ -n "$SPARK_DOMAIN" ]; then row "Domain" ok "$SPARK_DOMAIN"; else row "Domain" MISSING "not set yet (install.sh --domain ...)"; fi

if serving; then
  row "Model server" running "$MODEL_ID on 127.0.0.1:$MODEL_PORT"
  if [ -n "$SPARK_DOMAIN" ] && [ -r "$API_KEY_FILE" ]; then
    c=$(public_code key)
    [ "$c" = 200 ] && row "Public API" ok "https://$SPARK_DOMAIN$API_PREFIX" || row "Public API" "HTTP $c" "expected 200 with the key"
  fi
else
  row "Model server" stopped
fi

if [ "$missing" = 1 ]; then echo "SCENARIO=fresh"; elif serving; then echo "SCENARIO=running"; else echo "SCENARIO=installed"; fi
