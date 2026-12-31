---
name: maluos-spark-glimmer-setup
description: Set up a DGX Spark as the API server for coding with Muse Glimmer 1.5 - either a full first install (vLLM image, weights, Apache HTTPS endpoint with an API key) or, when it is already installed, check that nothing else is using the Spark, start the model server and preload the tech-stack prompt. Use when asked to install maluos-spark-glimmer-setup, or to set up, start or prepare the DGX Spark as the model or API server for coding.
---

# MaluOS Spark Glimmer setup

Run this **on the DGX Spark itself**. It makes the Spark serve Muse Glimmer 1.5 (vLLM, served as
`glimmer-nvfp4`) on `127.0.0.1:8006`, published by Apache as an OpenAI-compatible API at
`https://<domain>/llm/v1` with an API key. It is the prerequisite for
[maluos-spark-coding-setup](https://github.com/maludb/maluos-spark-coding-setup), which sets up the machine
the code is written on.

The scripts do the work. Your job is to find out which scenario applies, ask the user the few things only they
know, run the scripts, and report.

## Steps

1. **Get the repository** if it is not already here, and read the scripts before running them:

   ```bash
   git clone https://github.com/maludb/maluos-spark-glimmer-setup ~/.claude/skills/maluos-spark-glimmer-setup
   cd ~/.claude/skills/maluos-spark-glimmer-setup
   ```

2. **Find the scenario.** `./status.sh` changes nothing and ends with one of:

   | Last line | Meaning | Go to |
   |---|---|---|
   | `SCENARIO=fresh` | Something is not installed (the rows marked `MISSING`) | Scenario 1, then Scenario 2 |
   | `SCENARIO=installed` | All installed, model server stopped | Scenario 2 |
   | `SCENARIO=running` | The model server is answering | Scenario 2 (it still checks for other work and preloads) |

## Scenario 1: the Spark has never served the model

1. **Ask the user** for the Spark's public domain name. `dgxspark.example.com` in this repository is a
   placeholder: never use it and do not guess. Ask too for an email address for the Let's Encrypt certificate
   (optional). Confirm with them that the domain already points at this machine and that ports 80 and 443 are
   reachable from the internet; the certificate cannot be issued otherwise.
2. **Run the install** as the user who will own the model server, not with `sudo`:

   ```bash
   ./install.sh --domain dgxspark.example.com --email you@example.com
   ```

   It pulls the pinned vLLM image (about 38 GB), downloads the pinned weights (about 19 GB), creates the API
   key and saves the settings. This takes a while; run it in the background and wait for it. It is safe to run
   again and resumes an interrupted download.
3. **The Apache step needs root, which you do not have.** `install.sh` ends by printing one
   `sudo .../apache-setup.sh ...` command. Show it to the user exactly and ask them to run it (in Claude Code
   they can type `! ` in front of it). It installs Apache if missing, gets the certificate, and publishes
   `/llm/v1` on the HTTPS site with the key. Wait for them, then run `./status.sh` again: nothing should be
   `MISSING`.
4. Continue with Scenario 2.

## Scenario 2: installed; start it for a coding session

1. **Ask the user which tech stack** they are coding with. The prompts are the files in `stacks/` (list them).
   If theirs is not there, ask for the text and save it as `stacks/local/<name>.md`; that folder is ignored by
   git, so private house rules are not published.
2. **Start:**

   ```bash
   ./start.sh --stack <name>
   ```

3. **Act on the exit code:**

   | Exit | Meaning | What to do |
   |---|---|---|
   | 0 | Serving, preloaded, public API answers | Report (below). |
   | 3 | Other work is using the Spark; nothing was started or stopped | Show the user the list the script printed and **ask before stopping anything**. With their yes, run again with `--stop-others` (stops other GPU containers, unloads Ollama models). A GPU process outside a container is never stopped by the script: tell the user its PID and let them decide. Containers that do not use the GPU are listed and left alone; if the user wants the Spark to run nothing else at all, add `--strict`. |
   | 4 | Not installed | Scenario 1. |
   | 5 | The model server did not come up | Show the log lines it printed. The usual causes are another process holding the memory, or weights that are not complete (`./install.sh` again). |
   | 6 | Serving on the Spark, but the public API check failed | Ask the user to run the `sudo .../apache-setup.sh ...` command the script printed. |
   | 1 | Anything else | Report the error message. |

4. **Report:** the API address, the path of the key file (not the key), which stack prompt was preloaded with
   the two times `preload.sh` printed, what else is running on the Spark, and the next step: on the coding
   machine, run maluos-spark-coding-setup.

## Rules

- **Never stop, kill or unload anything without the user's yes** for that list. Someone else may be using it.
  `./stop.sh` stops the model server itself; ask first for that too.
- **Do not print the API key** in the conversation or put it in a file, commit or log. Say where the key file
  is. Show the key only if the user asks for it.
- **Do not make the model server listen on the network.** It stays on `127.0.0.1`; Apache is the only way in.
- **Do not change the pinned image, weights or server settings** in `lib.sh` and `start.sh` unless the user
  asks: they are the combination that was benchmarked.
- **Be accurate about the preload.** It puts the stack prompt's text into the server's cache, so a request
  that begins with exactly that text is not read from cold. It does not make the server remember instructions:
  the client still sends its own system prompt on every request.

## Settings

Saved by `install.sh` in `~/.config/maluos-spark-glimmer/env`; an environment variable of the same name wins.

| Setting | Default | Use |
|---|---|---|
| `SPARK_DOMAIN` | none: ask the user | The Spark's public domain name |
| `GLIMMER_HOME` | `~/glimmer` | Where the weights and the key go |
| `GLIMMER_MODELS` | `$GLIMMER_HOME/models` | Weights already on disk somewhere else |
| `API_KEY_FILE` | `$GLIMMER_HOME/api-key` | Keep using an existing key |
| `MODEL_PORT` | `8006` | The model server's port on `127.0.0.1` |
| `GLIMMER_MEM` | `0.40` | Share of memory for the model server (about 54 GiB in use at 0.40) |
| `GLIMMER_STACK` | none | Stack prompt to preload when `--stack` is not given |
