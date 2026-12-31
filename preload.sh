#!/usr/bin/env bash
# Preload a tech-stack prompt into the running model server's prompt cache.
#   ./preload.sh php-htmx-postgresql        a name from stacks/ or stacks/local/, or a path to a prompt file
#
# What this does and does not do. The server keeps no instructions between requests: a client still has to send
# the stack prompt itself, as its system message, on every request. What the server does keep is a cache of text
# it has already read. This script sends the prompt once as a system message so that text is in the cache, then
# sends it again and prints both times. A later request is faster only if it STARTS with exactly the same text.
# The cache lives in memory: it is empty after a restart and old entries are dropped when it fills.
set -u
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

[ $# -eq 1 ] || fail "usage: ./preload.sh <stack name or prompt file>"
SF=$(stack_file "$1") || fail "no stack prompt \"$1\" (looked for a file, stacks/$1.md and stacks/local/$1.md)"
have python3 || fail "python3 is not installed"
serving || fail "the model server is not answering on 127.0.0.1:$MODEL_PORT (run ./start.sh)"

say "Preload: $(basename "$SF")"
python3 - "$SF" "$LOCAL_URL" "$MODEL_ID" <<'PY'
import json, sys, time, urllib.request
path, url, model = sys.argv[1:4]
text = open(path, encoding="utf-8").read().strip()
if not text:
    sys.exit("the prompt file is empty")
body = json.dumps({"model": model, "max_tokens": 8, "stream": False,
                   "messages": [{"role": "system", "content": text},
                                {"role": "user", "content": "Reply with the single word: ready"}]}).encode()
def ask():
    t = time.time()
    req = urllib.request.Request(url + "/chat/completions", data=body, headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=900) as r:
        usage = json.load(r).get("usage", {})
    return time.time() - t, usage.get("prompt_tokens")
try:
    first, tokens = ask()
    again, _ = ask()
except Exception as e:
    sys.exit("the model server refused the preload request: %s" % e)
print("prompt: %s tokens   first read: %.1f s   read again: %.1f s" % (tokens, first, again))
print("Requests that start with exactly this text now skip reading it.")
PY
