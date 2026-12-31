# Shared settings and helpers for the scripts in this repository. Sourced, never run.
#
# A setting is taken from, in order: the environment, the settings file written by install.sh, the default below.
REPO_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
CONF_FILE=${GLIMMER_CONF:-${XDG_CONFIG_HOME:-$HOME/.config}/maluos-spark-glimmer/env}
SAVED_KEYS="SPARK_DOMAIN GLIMMER_HOME GLIMMER_MODELS API_KEY_FILE MODEL_PORT GLIMMER_MEM GLIMMER_STACK"

if [ -f "$CONF_FILE" ]; then   # plain KEY=value lines; read, not executed
  while IFS='=' read -r _k _v; do
    [[ $_k =~ ^[A-Z_]+$ ]] || continue
    [ -n "${!_k+x}" ] || printf -v "$_k" '%s' "$_v"
  done < "$CONF_FILE"
fi

SPARK_DOMAIN=${SPARK_DOMAIN:-}                       # public name of this Spark, e.g. dgxspark.example.com
GLIMMER_HOME=${GLIMMER_HOME:-$HOME/glimmer}          # weights and the API key live here
GLIMMER_MODELS=${GLIMMER_MODELS:-$GLIMMER_HOME/models}
API_KEY_FILE=${API_KEY_FILE:-$GLIMMER_HOME/api-key}
MODEL_PORT=${MODEL_PORT:-8006}                       # the model server listens on 127.0.0.1 only
GLIMMER_MEM=${GLIMMER_MEM:-0.40}                     # share of memory vLLM may take (about 54 GiB in use at 0.40)
GLIMMER_STACK=${GLIMMER_STACK:-}                     # default tech-stack prompt to preload
MODEL_ID=glimmer-nvfp4
CONTAINER=glimmer-nvfp4
API_PREFIX=/llm/v1
APACHE_CONF=/etc/apache2/llm-api.conf

# Pinned builds: the combination that was benchmarked on a DGX Spark (December 2026).
IMAGE=vllm/vllm-openai@sha256:fe4b7680937b391c393e30c72324cb7cf16e1c2e8955d1989d52c5aee1aaa92f
MAIN_REPO=meta-models/Muse-Glimmer-1.5-30B-NVFP4;            MAIN_REV=10be8b0abc62ea899ac715f7d9ad29517b203604
DRAFT_REPO=meta-models/Muse-Glimmer-1.5-30B-NVFP4-assistant; DRAFT_REV=29586efd3008f8df8f0c6fd573ec283e3cd85e43
MAIN_DIR=$GLIMMER_MODELS/${MAIN_REPO#*/}
DRAFT_DIR=$GLIMMER_MODELS/${DRAFT_REPO#*/}
LOCAL_URL=http://127.0.0.1:$MODEL_PORT/v1

say()  { printf '\n== %s\n' "$*"; }
fail() { printf 'ERROR: %s\n' "$1" >&2; exit "${2:-1}"; }
have() { command -v "$1" >/dev/null 2>&1; }

# Docker, also for a user who was added to the docker group but has not logged in again since.
DK=none
if have docker; then
  if docker info >/dev/null 2>&1; then DK=direct
  elif have sg && sg docker -c "docker info" >/dev/null 2>&1; then DK=sg; fi
fi
dk() { if [ "$DK" = sg ]; then sg docker -c "docker $(printf '%q ' "$@")"; else docker "$@"; fi; }
need_docker() {
  [ "$DK" != none ] || fail "Docker is not usable by $(id -un). DGX OS ships it; add the user with: sudo usermod -aG docker $(id -un)   (then log in again)"
}

gpu_docker()    { dk info 2>/dev/null | grep -qi nvidia; }   # as a runtime or as CDI devices (nvidia.com/gpu)
serving()       { curl -sf -m 5 "$LOCAL_URL/models" 2>/dev/null | grep -q "\"$MODEL_ID\""; }
have_image()    { dk image inspect "$IMAGE" >/dev/null 2>&1; }
weights_ok()    {  # $1 = directory, $2 = last weight file expected
  [ -f "$1/config.json" ] && [ -f "$1/$2" ] && ! find "$1/.cache" -name '*.incomplete' 2>/dev/null | grep -q .
}
have_weights()  { weights_ok "$MAIN_DIR" model-00005-of-00005.safetensors && weights_ok "$DRAFT_DIR" model.safetensors; }
public_code()   {  # HTTP status of the public endpoint, asked through this machine's own Apache; $1 = "key" or "nokey"
  local h=()
  [ "$1" = key ] && h=(-H "Authorization: Bearer $(cat "$API_KEY_FILE")")
  curl -s -o /dev/null -m 15 -w '%{http_code}' --resolve "$SPARK_DOMAIN:443:127.0.0.1" "${h[@]}" "https://$SPARK_DOMAIN$API_PREFIX/models"
}
save_conf() {
  mkdir -p "$(dirname "$CONF_FILE")"
  local k; for k in $SAVED_KEYS; do printf '%s=%s\n' "$k" "${!k}"; done > "$CONF_FILE"
}
stack_file() {  # name or path -> path of the prompt file
  if [ -f "$1" ]; then printf '%s' "$1"
  elif [ -f "$REPO_DIR/stacks/$1.md" ]; then printf '%s' "$REPO_DIR/stacks/$1.md"
  elif [ -f "$REPO_DIR/stacks/local/$1.md" ]; then printf '%s' "$REPO_DIR/stacks/local/$1.md"
  else return 1; fi
}
