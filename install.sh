#!/usr/bin/env bash
# Scenario 1: install everything Muse Glimmer 1.5 needs on a DGX Spark that has never served it.
#   ./install.sh --domain dgxspark.example.com [--email you@example.com]
# Run as the user who will own the model server, not with sudo. Safe to run again; finished parts are skipped
# and an interrupted download resumes.
#
# What it does:
#   1. checks the machine: Docker with the NVIDIA runtime, free disk space
#   2. pulls the pinned vLLM image (about 38 GB)
#   3. downloads the pinned weights and the draft model (about 19 GB) into $GLIMMER_HOME/models
#   4. creates the API key in $GLIMMER_HOME/api-key (mode 600)
#   5. saves the settings, and prints the one command that needs root: apache-setup.sh
# It does not start the model server; start.sh does that.
#
# Settings (environment): GLIMMER_HOME (default ~/glimmer), GLIMMER_MODELS (weights already on disk elsewhere),
# API_KEY_FILE (keep an existing key), HF_TOKEN (only if Hugging Face asks for one).
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

EMAIL=
while [ $# -gt 0 ]; do
  case $1 in
    --domain) SPARK_DOMAIN=${2:-}; shift 2 ;;   --domain=*) SPARK_DOMAIN=${1#*=}; shift ;;
    --email)  EMAIL=${2:-}; shift 2 ;;          --email=*)  EMAIL=${1#*=}; shift ;;
    -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) fail "unknown option: $1" ;;
  esac
done
case $SPARK_DOMAIN in
  ''|example.com|*.example.com) fail "give this Spark's public domain name: ./install.sh --domain <domain>   (dgxspark.example.com is a placeholder)" 5 ;;
esac
[[ $SPARK_DOMAIN =~ ^[A-Za-z0-9.-]+$ ]] || fail "\"$SPARK_DOMAIN\" does not look like a domain name"
[ "$(id -u)" != 0 ] || fail "run install.sh as the user who will own the model server, not as root"

say "Checking the machine"
[ "$(uname -m)" = aarch64 ] || echo "note: this is not an arm64 machine; the pinned image and settings are for a DGX Spark"
have nvidia-smi || fail "nvidia-smi not found: this does not look like a DGX Spark with DGX OS"
have curl || fail "curl is not installed (sudo apt-get install curl)"
have openssl || fail "openssl is not installed (sudo apt-get install openssl)"
need_docker
gpu_docker ||
  fail "Docker cannot see the GPU (no NVIDIA runtime or CDI device). DGX OS ships the NVIDIA Container Toolkit; reinstall it, then run again"
mkdir -p "$GLIMMER_MODELS" || fail "cannot create $GLIMMER_MODELS"
need=0; have_image || need=$((need + 45)); have_weights || need=$((need + 25))
free=$(df -BG --output=avail "$GLIMMER_MODELS" | tail -1 | tr -dc 0-9)
[ "$free" -ge "$need" ] || fail "about $need GB of free disk space is needed, $free GB is available"
echo "ok: Docker can use the GPU, $free GB free"

say "vLLM image"
if have_image; then echo "already present"
else dk pull "$IMAGE" || fail "could not pull the vLLM image"; fi

say "Model weights"
fetch() {  # $1 = repository, $2 = revision, $3 = directory
  # The image carries the Hugging Face download tool, so nothing is installed on the host for this.
  dk run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -e HF_HUB_DISABLE_TELEMETRY=1 ${HF_TOKEN:+-e HF_TOKEN="$HF_TOKEN"} \
     -v "$GLIMMER_MODELS":/models --entrypoint hf "$IMAGE" \
     download "$1" --revision "$2" --local-dir "/models/$(basename "$3")"
}
if have_weights; then echo "already present in $GLIMMER_MODELS"
else
  fetch "$MAIN_REPO" "$MAIN_REV" "$MAIN_DIR" && fetch "$DRAFT_REPO" "$DRAFT_REV" "$DRAFT_DIR" || fail "the download did not finish; run install.sh again to resume"
  have_weights || fail "the weights in $GLIMMER_MODELS are not complete; run install.sh again to resume"
  echo "downloaded to $GLIMMER_MODELS"
fi

say "API key"
if [ -s "$API_KEY_FILE" ]; then echo "keeping $API_KEY_FILE"
else
  mkdir -p "$(dirname "$API_KEY_FILE")"
  (umask 077; echo "sk-spark-$(openssl rand -hex 32)" > "$API_KEY_FILE") || fail "could not write $API_KEY_FILE"
  echo "created $API_KEY_FILE"
fi

save_conf
echo; echo "settings saved in $CONF_FILE"

say "Next"
if [ -e "$APACHE_CONF" ]; then echo "Apache is already set up ($APACHE_CONF). Start the model server:  ./start.sh --stack <name>"
else
  cat <<EOF
One step needs root. Before it, the name $SPARK_DOMAIN must point at this machine and ports 80 and 443 must
be reachable from the internet (Let's Encrypt checks both). Then run:

  sudo $REPO_DIR/apache-setup.sh --domain $SPARK_DOMAIN --key-file $API_KEY_FILE --port $MODEL_PORT${EMAIL:+ --email $EMAIL}

After that, start the model server:  ./start.sh --stack <name>
EOF
fi
