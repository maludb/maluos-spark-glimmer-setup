# maluos-spark-glimmer-setup

Sets up an NVIDIA DGX Spark as the API server for coding with Muse Glimmer 1.5: the model on vLLM, bound to
`127.0.0.1`, published by Apache as an OpenAI-compatible API at `https://<your domain>/llm/v1` with an API key.

This is the Spark side. The machine you write code on is set up afterwards with
[maluos-spark-coding-setup](https://github.com/maludb/maluos-spark-coding-setup).

## With Claude Code

On the Spark, tell Claude:

> Please install the repository https://github.com/maludb/maluos-spark-glimmer-setup and set up this DGX Spark as the API server for coding with Muse Glimmer 1.5

Claude: follow [`SKILL.md`](SKILL.md). In short: clone to `~/.claude/skills/maluos-spark-glimmer-setup`, run
`./status.sh` to see which scenario applies, ask the user for the domain (first install) and the tech stack,
and never stop other work on the Spark without asking.

## The two scenarios

**1. The Spark has never served the model.**

```bash
./install.sh --domain dgxspark.example.com --email you@example.com   # your Spark's domain; image, weights, key
sudo ./apache-setup.sh ...        # the exact command is printed by install.sh; Apache, certificate, endpoint
./start.sh --stack php-htmx-postgresql
```

**2. Everything is installed; start it for a coding session.**

```bash
./start.sh --stack php-htmx-postgresql
```

`start.sh` first lists what else is running on the Spark. Anything using the GPU blocks the start until you
allow `--stop-others`; then it starts the model server, preloads the stack prompt and checks the public API.

| Script | What it does |
|---|---|
| `status.sh` | Reports what is in place and which scenario applies. Changes nothing. |
| `install.sh` | Pulls the pinned vLLM image, downloads the pinned weights, creates the API key. No root. |
| `apache-setup.sh` | As root: Apache, Let's Encrypt certificate, and the `/llm/v1` endpoint that requires the key. |
| `start.sh` | Checks for other work, starts the model server, preloads the stack prompt, checks the API. |
| `preload.sh` | Preloads one stack prompt into the running server's cache and prints the timings. |
| `stop.sh` | Stops the model server. |

## Tech-stack prompts

`stacks/*.md` are system prompts for a tech stack. The two here are short starting points; write your own.
Put private ones in `stacks/local/`, which git ignores.

Preloading sends the prompt to the server once, so its text is in the server's cache. A request that begins
with exactly that text then skips reading it: on a DGX Spark a 39,000-token prompt took 15 seconds to read
the first time and half a second after. Two limits to know:

- The server does not remember instructions. The client still sends the stack prompt as its system message on
  every request; preloading only makes that fast.
- The cache matches from the first character. A coding agent that puts its own text first (OpenCode starts
  with about 8,000 tokens of its own prompt, the working directory and the date) will not match a prompt
  preloaded here. For such an agent, give it the stack rules in the project (`AGENTS.md`) instead.

## What is installed, and where

| What | Where |
|---|---|
| vLLM image, pinned by digest | Docker |
| Muse Glimmer 1.5 NVFP4 weights and its draft model, pinned by revision (about 19 GB) | `~/glimmer/models` |
| API key (mode 600) | `~/glimmer/api-key` |
| Settings | `~/.config/maluos-spark-glimmer/env` |
| Model server container `glimmer-nvfp4`, restarted on boot until stopped | Docker, `127.0.0.1:8006` |
| Endpoint config holding the key (root only), one `Include` line in the HTTPS site | `/etc/apache2/llm-api.conf` |

## Using the API

```bash
curl https://dgxspark.example.com/llm/v1/models -H "Authorization: Bearer $(cat ~/glimmer/api-key)"
```

Model id `glimmer-nvfp4`, context 262,144 tokens, tool calling on, two requests at a time (more wait in line).
Without the key the answer is 403; 503 means Apache is up and the model server is not.

maluos-spark-coding-setup currently reaches the model through an SSH tunnel to `127.0.0.1:8006` instead of
this HTTPS endpoint, so for it only the model server has to be running.

## Requirements

A DGX Spark with DGX OS (Docker and the NVIDIA Container Toolkit are part of it), about 70 GB of free disk, a
domain name that points at the Spark, ports 80 and 443 reachable from the internet, and root for the Apache step.

Muse Glimmer 1.5 is released by Meta under Apache 2.0 with a usage policy; read it in the model repository
before using the model for a client.
