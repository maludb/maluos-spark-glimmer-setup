#!/usr/bin/env bash
# Scenario 2: everything is installed. Make sure the Spark is free, start Muse Glimmer 1.5, preload the
# tech-stack prompt, and check the API.
#   ./start.sh --stack php-htmx-postgresql      a name from stacks/ or stacks/local/, or a path to a prompt file
#   ./start.sh --stack NAME --stop-others       also stop the other GPU work it finds (see below)
#   ./start.sh --no-preload                     start and check only
#
# Order of work:
#   1. Other work on the Spark. Lists other containers, other GPU processes and models loaded in Ollama.
#      Anything using the GPU blocks the start (exit 3) unless --stop-others is given, which stops other GPU
#      containers and unloads Ollama models. Processes outside containers are never killed: they are listed and
#      the start stops. Containers that do not use the GPU are listed and left alone; --strict treats them as
#      blocking too (and --strict --stop-others stops them).
#   2. Starts the model server if it is not answering (about two minutes), restarting on boot until stopped.
#   3. Preloads the stack prompt (preload.sh) so the first request that starts with it is not read from cold.
#   4. Checks the public API through Apache, with the key.
#
# Exit codes: 0 serving, 1 error, 3 other work is using the Spark, 4 not installed (run install.sh),
#             5 the model server did not come up, 6 serving locally but the public API check failed.
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

STACK=$GLIMMER_STACK; STOP=0; STRICT=0; PRELOAD=1
while [ $# -gt 0 ]; do
  case $1 in
    --stack) STACK=${2:-}; shift 2 ;;   --stack=*) STACK=${1#*=}; shift ;;
    --stop-others) STOP=1; shift ;;     --strict) STRICT=1; shift ;;
    --no-preload) PRELOAD=0; shift ;;
    -h|--help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) fail "unknown option: $1" ;;
  esac
done
need_docker
if [ "$PRELOAD" = 1 ] && [ -n "$STACK" ]; then
  SF=$(stack_file "$STACK") || fail "no stack prompt \"$STACK\" (looked for a file, stacks/$STACK.md and stacks/local/$STACK.md)"
fi

# ------------------------------------------------------------------------------------------ 1: other work
GPU_CT=(); PLAIN_CT=(); HOST_PROC=(); OLLAMA=()
survey() {
  GPU_CT=(); PLAIN_CT=(); HOST_PROC=(); OLLAMA=()
  local n pid cid owner
  # Which container, if any, each GPU process belongs to (from its cgroup).
  declare -A gpu_ids=()
  while read -r pid; do
    [[ $pid =~ ^[0-9]+$ ]] || continue
    cid=$(grep -oE '[0-9a-f]{64}' "/proc/$pid/cgroup" 2>/dev/null | head -1)
    if [ -n "$cid" ]; then gpu_ids[$cid]=1
    else HOST_PROC+=("pid $pid  $(ps -o user=,args= -p "$pid" 2>/dev/null | cut -c1-90)"); fi
  done < <(nvidia-smi --query-compute-apps=pid --format=csv,noheader 2>/dev/null)
  while read -r n cid; do
    [ -n "$n" ] && [ "$n" != "$CONTAINER" ] || continue
    owner=$(dk inspect -f '{{json .HostConfig.DeviceRequests}} {{.HostConfig.Runtime}}' "$n" 2>/dev/null)
    if [ -n "${gpu_ids[$cid]:-}" ] || [[ $owner == *gpu* ]] || [[ $owner == *nvidia* ]]; then GPU_CT+=("$n"); else PLAIN_CT+=("$n"); fi
  done < <(dk ps --no-trunc --format '{{.Names}} {{.ID}}')
  while read -r n; do [ -n "$n" ] && OLLAMA+=("$n"); done < <(
    curl -s -m 3 http://127.0.0.1:11434/api/ps 2>/dev/null | grep -oE '"name":"[^"]+"' | cut -d'"' -f4)
}
report() {
  local x
  for x in "${GPU_CT[@]}";    do echo "  GPU container:        $x"; done
  for x in "${OLLAMA[@]}";    do echo "  Ollama model loaded:  $x"; done
  for x in "${HOST_PROC[@]}"; do echo "  GPU process (host):   $x"; done
  for x in "${PLAIN_CT[@]}";  do echo "  container, no GPU:    $x"; done
  [ $(( ${#GPU_CT[@]} + ${#OLLAMA[@]} + ${#HOST_PROC[@]} + ${#PLAIN_CT[@]} )) -gt 0 ] || echo "  nothing else is running"
}
blockers() { echo $(( ${#GPU_CT[@]} + ${#OLLAMA[@]} + ${#HOST_PROC[@]} + (STRICT ? ${#PLAIN_CT[@]} : 0) )); }

say "Other work on this Spark"
survey; report
if [ "$(blockers)" -gt 0 ] && [ "$STOP" = 1 ]; then
  echo "stopping what --stop-others covers"
  STOPPABLE=("${GPU_CT[@]}"); [ "$STRICT" = 1 ] && STOPPABLE+=("${PLAIN_CT[@]}")
  for x in "${STOPPABLE[@]}"; do dk stop "$x" >/dev/null && echo "  stopped container $x"; done
  for x in "${OLLAMA[@]}"; do
    curl -s -m 30 -o /dev/null http://127.0.0.1:11434/api/generate -d "{\"model\":\"$x\",\"keep_alive\":0}" && echo "  unloaded Ollama model $x"
  done
  sleep 3; survey
fi
if [ "$(blockers)" -gt 0 ]; then
  echo
  echo "Other work is using the Spark, so the model server was not touched." >&2
  [ ${#HOST_PROC[@]} -gt 0 ] && echo "GPU processes outside containers are never stopped by this script; end them yourself if they should go." >&2
  [ "$STOP" = 0 ] && echo "To stop the blocking containers and unload the Ollama models listed above, run start.sh again with --stop-others added." >&2
  exit 3
fi
[ ${#PLAIN_CT[@]} -gt 0 ] && echo "left running: containers that do not use the GPU (use --strict to treat them as blocking)"

# ------------------------------------------------------------------------------------------ 2: model server
say "Model server"
if serving; then
  echo "already answering as $MODEL_ID on 127.0.0.1:$MODEL_PORT"
else
  have_image && have_weights || fail "not installed: the vLLM image or the weights are missing. Run ./status.sh, then ./install.sh" 4
  dk rm -f "$CONTAINER" >/dev/null 2>&1   # a stopped leftover of the same name
  # Settings as benchmarked: local only, read-only weights, 262,144-token context, two requests at a time,
  # the DFlash-2 draft model (without it generation drops from about 45 to 14 tokens a second), image input off
  # (the server does not start on a Spark with it on).
  dk run -d --restart unless-stopped --name "$CONTAINER" --gpus all --ipc host --network host \
    --ulimit memlock=-1 --ulimit stack=67108864 \
    -v "$MAIN_DIR":/model:ro -v "$DRAFT_DIR":/draft:ro -e HF_HUB_OFFLINE=1 \
    "$IMAGE" /model --served-model-name "$MODEL_ID" \
      --host 127.0.0.1 --port "$MODEL_PORT" \
      --generation-config auto --tensor-parallel-size 1 --enable-prefix-caching \
      --max-model-len 262144 --max-num-seqs 2 \
      --gpu-memory-utilization "$GLIMMER_MEM" \
      --limit-mm-per-prompt '{"image":0,"video":0}' \
      --enable-auto-tool-choice --tool-call-parser muse_glimmer --reasoning-parser muse_glimmer \
      --speculative-config '{"method":"dflash","model":"/draft","num_speculative_tokens":15}' >/dev/null ||
    fail "Docker could not start the container" 5
  printf 'loading (about two minutes) '
  for _ in $(seq 1 120); do
    serving && break
    [ "$(dk inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null)" = true ] || break
    printf '.'; sleep 5
  done
  echo
  if ! serving; then
    dk logs --tail 25 "$CONTAINER" 2>&1 | cut -c1-200 >&2
    fail "the model server did not come up; the last log lines are above (docker logs $CONTAINER)" 5
  fi
  echo "serving $MODEL_ID on 127.0.0.1:$MODEL_PORT"
fi

# ------------------------------------------------------------------------------------------ 3: preload
if [ "$PRELOAD" = 1 ]; then
  if [ -n "$STACK" ]; then "$REPO_DIR/preload.sh" "$SF" || echo "note: the preload did not complete; the server is still serving"
  else say "Preload"; echo "no stack given (--stack NAME), so nothing was preloaded. Available: $(cd "$REPO_DIR/stacks" && ls *.md local/*.md 2>/dev/null | sed 's/\.md$//' | tr '\n' ' ')"; fi
fi

# ------------------------------------------------------------------------------------------ 4: public API
say "Public API"
rc=0
if [ -z "$SPARK_DOMAIN" ] || [ ! -r "$API_KEY_FILE" ]; then
  echo "not checked: the domain or the key file is not set (install.sh --domain ...)"
else
  nokey=$(public_code nokey); withkey=$(public_code key)
  echo "https://$SPARK_DOMAIN$API_PREFIX   without key: $nokey (expect 403)   with key: $withkey (expect 200)"
  if [ "$nokey" != 403 ] || [ "$withkey" != 200 ]; then
    echo "The model answers on this machine, but not correctly through Apache. Run: sudo $REPO_DIR/apache-setup.sh --domain $SPARK_DOMAIN --key-file $API_KEY_FILE --port $MODEL_PORT" >&2
    rc=6
  fi
fi

say "Summary"
echo "Model:      $MODEL_ID (Muse Glimmer 1.5), two requests at a time, context 262,144 tokens"
[ -n "$SPARK_DOMAIN" ] && echo "API:        https://$SPARK_DOMAIN$API_PREFIX   (header: Authorization: Bearer <key>)"
echo "Key file:   $API_KEY_FILE"
echo "Memory:     $(awk '/MemAvailable/{printf "%.0f GiB available", $2/1048576}' /proc/meminfo)"
echo "Stop with:  ./stop.sh"
exit $rc
