# Piece 2: hub fixes. Working fresh installs, pinned versions, live upgrade to vLLM 0.34

Date: 2026-12-07. Owner: Mike. Follows piece 1 (real model names, merged as 3550ee1 and pushed).

## Why

The repo is free for other research groups to download. Right now a fresh install doesn't work.

- `./hub setup` writes `VLLM_IMAGE_TAG=v0.10.2` on any driver with CUDA 12.8 or newer. vLLM 0.10.2 can't load Gemma 4 at all, so every default model fails.
- Setup tells admins on driver 580 to downgrade to 570. That's now backwards: current vLLM (0.34) ships only for CUDA 13, which needs driver 580 or newer.
- On 160GB+ machines, setup makes the Gemma 4 12B the second model, but only vLLM 0.34 or newer can load it.
- Mike's own hub runs an unpinned April 2026 nightly (`cu130-nightly`, vLLM 0.19). Its behaviour changes whenever someone rebuilds, and it can't run the 12B.

On top of that, the piece-1 review and the hub review left a list of smaller defects. Some of them matter to agent users, such as reasoning text leaking into Claude Code answers.

Success means:
- A group with a supported machine clones the repo, runs `./hub setup` then `./hub start`, and gets the same tested versions and layout as Mike's hub.
- Mike's hub runs those same pinned versions.
- No other project on the shared GPUs is disturbed.

## Goals

1. **One tested version set, pinned everywhere.** vLLM `v0.34.0` for both model services, including the audio image built from it. LiteLLM pinned to the exact build running now (1.82.6, image id `7c311546c25e`): by release tag if one matches that build, otherwise by digest. Postgres stays on `16-alpine`. No `latest` or `nightly` tags left in compose, the Dockerfile or setup.
2. **Driver 580 or newer is required (option A, Mike's decision).**
   - Setup checks the driver.
   - On 580 or newer it carries on.
   - Below 580 it stops, before writing any settings, and prints the exact upgrade command for Ubuntu (`sudo apt-get install nvidia-driver-580-open`, then reboot).
   - With no driver at all, it installs `nvidia-driver-580-open`. Today it installs 570.
   - The driver-570 advice is removed everywhere.
3. **Setup produces Mike's layout wherever the hardware allows it.**
   - Two or more GPUs where the main model fits on one card (per-GPU memory of at least 80GB): main model on GPU 1 with TP1, second model on GPU 0. This is how the live hub runs.
   - Main model doesn't fit on one card (for example 2×48GB): split it across the GPUs with TP.
   - `MAX_MODEL_LEN` is 131072 on the 80GB+ tiers and stays 32768 below that.
   - The compose default for `MAX_MODEL_LEN` matches what setup writes for the default case, so docs, descriptions and reality agree.
4. **Setup is safe to re-run.**
   - On a re-run, hardware detection only fills in settings that are missing.
   - A setting the admin has changed is never overwritten. Setup prints what it would have set, so the admin can compare.
   - Setup no longer prints the master key in full: only the first 12 characters, plus where to find the whole key.
5. **Fresh installs are tested without touching the live hub.**
   - Hardware detection becomes testable on its own, against a fake `nvidia-smi`.
   - Tests cover: 2×96GB on driver 580; 1×96GB; 2×48GB; 1×32GB; 1×24GB; and a 570 driver, which must stop with the upgrade message and write nothing.
   - Then a real end-to-end check on this machine: a fresh clone in a temp directory with a separate compose project and ports, run against the pinned images. It must not use the live ports, the live database or more GPU memory than is free.
6. **Mike's live hub moves to vLLM 0.34, one model at a time, at a time Mike picks.** See "Live upgrade".
7. **Fix the defects found in review:**
   - **`./hub metrics` quits partway through** under `set -euo pipefail`. A `grep` that matches nothing inside `$(...)` kills the script. vLLM 0.34 has also renamed some metrics (for example the KV-cache gauge). Fix both, and make a missing metric show as "n/a".
   - **`keys.sh` puts user-supplied text into code.** The key name `$NAME` is pasted into Python source (`name = '$NAME'`) and JSON (`{"key_alias": "$NAME"}`), so a name containing a quote breaks the command or injects. Pass names as arguments or through `jq --arg`. Key names are also validated (`^[A-Za-z0-9][A-Za-z0-9._@-]*$`).
   - **`keys.sh` puts the master key in `curl` argv**, where `ps` shows it. Send it the same way `tests/gateway.sh` does (header on stdin).
   - **`list-keys` and `usage` read only the first page** of `/key/list`. Page through all of it.
   - **`./hub status` health-checks LiteLLM with `/health`.** With the master key, that call makes a request to every model. Use `/health/liveliness` (no key needed) or `/health/readiness`.
   - **`TOOL_CALL_PARSER` also sets `--reasoning-parser`.** Add `REASONING_PARSER`, defaulting to `TOOL_CALL_PARSER` so existing settings keep working.
   - **Reasoning text leaks into answers.** Seen on the Anthropic and Gemini routes, and on the E4B. Re-test on vLLM 0.34 with normal `max_tokens`. If it still leaks, find where (vLLM parser, chat template, or LiteLLM translation) and fix it on our side, or document the setting that avoids it. Claude Code users are the ones who'd notice.
   - **Codex CLI has no setup guide.** Write one, tested against the hub. Codex uses the OpenAI Responses API (`/v1/responses`), so check that LiteLLM serves it for our models first. If it doesn't, document Codex's chat-completions mode instead.
   - **Docs say the wrong things in places.**
     - Check every model-size claim (bf16 and 4-bit weights) against the real files.
     - Fix places that assume a particular folder name for the cloned repo.
     - Update docs/01 for driver 580 and the pinned versions.
   - **The six minors deferred from piece 1:**
     1. An impossible sunset date like 2027-02-30 passes the format check. Parse it in the render.
     2. The client names `default`, `small` and `large` aren't reserved. Reject them.
     3. The render's exit status only comes from its last `printf`. Check every write.
     4. Compose warnings on stderr get mixed into the `legacy-users` rows. Capture stderr separately.
     5. `hub-smoke-test` rows show up in `legacy-users`. Filter that key alias out.
     6. `metrics.sh` prints `-> ""` when a name can't be derived. Match status.sh's `<invalid name>`.

## Non-goals

- Swapping the second model to the 12B. Mike chose to keep the E4B. After this piece the 12B is just `./hub set-model small google/gemma-4-12B-it` away.
- Supporting drivers older than 580, or a second vLLM version (option B, declined).
- Upgrading the host driver on Mike's machine. It's on 580.178.04. A newer 580 (580.196) is in apt but isn't needed, and installing it would mean a reboot that stops every project.
- Upgrading LiteLLM. The Gemini-route logging error ("httpx_response is None") is a non-blocking LiteLLM bug, so note it in the docs.
- Model docs and alternatives. That's piece 3.

## Anti-goals (failure even if it "works")

- Anything that stops, restarts or shrinks the memory of another project on the GPUs: DecisiveLM, auris, xProcess.
- Both hub models down at once.
- A fresh install that quietly gets different versions or a different layout from Mike's hub.
- Setup overwriting an admin's hand-tuned settings.

## Approaches considered

- **Which versions to support.**
  - (A) **Chosen by Mike.** One pinned vLLM (0.34.0), driver 580 or newer required.
  - (B) Declined. Also offer vLLM 0.32.0-cu129 for drivers 575 to 579. That's two versions to test, and 0.32 may not run the 12B.
- **How to upgrade the live hub.**
  - **Chosen.** Side test, then one model at a time, as described in the next section.
  - Rejected. Both models at once is faster, but it leaves no working model if something fails.
- **How to keep setup re-runnable.**
  - **Chosen.** Fill only missing keys and print differences.
  - Rejected. A `--reset` flag that rewrites everything adds a mode nobody asked for.

## Live upgrade (each step needs Mike's go-ahead at the time)

1. **Side test, no live changes.** Run the E4B on the pinned image on port 8021, GPU 0, with today's flags and share (0.25, 131072).
   - Confirm it holds no more GPU memory than the live E4B (26.3 GB).
   - Confirm KV capacity is at least one 131072-token request.
   - Confirm audio, image and tool calls work.
   - Remove it.
2. **Small slot.** Point `vllm-small` at the pinned image and recreate only that service.
   - While it reloads (~2 min), `gemma-4-e4b` and `small` fail. `default` is unaffected.
   - Smoke-test it.
3. **Large slot.** Recreate `vllm-large` on the pinned image.
   - While it reloads, `default` falls back to the E4B (piece-1 fallback), so clients still get answers.
   - Smoke-test it.
4. **Pin LiteLLM.** Repoint it to the pinned reference. Recreate it only if the reference changes the image id; if it resolves to the same image, nothing restarts.
5. **Afterwards:** the full piece-1 smoke test (62 checks), `./hub metrics`, `./hub status`, and a check that other projects' GPU memory is unchanged.

**Rollback:** the old images (`cu130-nightly` for both, and the local audio build) stay on disk until Mike says remove them. Rolling back means setting the tag back and recreating the one service.

**How `.env` changes:** if the live `.env` sets `VLLM_IMAGE_TAG`, that line has to change. The builder can't read or edit `.env` (secrets hook). Use a `hub` command that changes it (see below), or hand Mike the exact one-line edit.

## Settled after the builder check

Facts I checked, and calls marked *(my call)* for Mike to look over.

1. **LiteLLM pin is by digest.** No release tag (`v1.82.6`, `v1.82.6-stable`, `main-v1.82.6`) exists on ghcr for this build. The pin is `ghcr.io/berriai/litellm@sha256:7c311546c25e7bb6e8cafede9fcd3d0d622ac636b5c9418befaa32e85dfb0186`. That is the running container's RepoDigest, and LiteLLM 1.82.6 is confirmed inside it. It's the same image, so the live step 4 recreate changes nothing that runs.
2. **vLLM pin.** The upstream tag is `v0.34.0` (checked on Docker Hub; it's the CUDA 13.0 build, which matches the driver-580 requirement).
   - The pin lives in the compose default and the Dockerfile `ARG`.
   - Setup stops writing `VLLM_IMAGE_TAG`, so installs follow the repo's pin.
   - `.env` can still override it, for an admin who wants that.
   - The local audio image is tagged `llm-inference-hub/vllm-audio:v0.34.0`.
3. **Old setup values on a re-run.** *(my call)*
   - Image tags that earlier setups wrote and that can't run Gemma 4 (`v0.10.2`, `v0.8.4`, `v0.6.6`) are treated as broken. Setup removes them so the pin applies, and prints that it did.
   - `cu130-nightly` is treated the same way, because the pin replaces it.
   - Every other existing value is left alone, including 32768 context and TP2 on two cards. Those work, they're just not Mike's layout. Setup prints the recommended value beside the current one.
4. **Tiers and memory shares.** *(my call)*
   - The tiers stay as they are, and only GPU placement, TP and context change.
   - 131072 context is only set for the measured layout: two cards of 80GB+, main model alone on GPU 1 at 0.65, second model on GPU 0.
   - Unmeasured layouts (1×96GB with both models on one card, 2×48GB with TP) keep 32768. Their shares are rechecked against weight sizes so vLLM can start: the 26B is ~52GB of bf16 weights, so 0.55 of a 96GB card leaves no room for cache. Their docs say the values are unmeasured.
5. **End-to-end fresh-install test.** *(my call)*
   - Second model only, on GPU 0, which has ~48GB free.
   - E4B at share 0.25 (≈24GB, as in the side tests), 32768 context.
   - Separate compose project and its own database, on ports nothing else uses (4200, 8001, 8002 are the live hub and 8011 is auris).
   - It runs only with Mike's go-ahead at the time, like every step that uses GPU memory.
6. **Codex.** *(my call)* First test `/v1/responses` through the pinned LiteLLM against our models. If it works, write the guide. If it doesn't, document plainly that Codex isn't supported yet, with the reason. No proxy or extra service in this piece.
7. **Reasoning leak.** *(my call)* Fix it with vLLM settings: reasoning parser, chat template, or default chat-template options. Keep piece 1's rule that the hook never changes response bodies. If only a body rewrite would fix it, stop and ask Mike.
8. **`./hub set-image <tag> [small|large]` gets built.** It mirrors `set-model`.
   - It sets the shared `VLLM_IMAGE_TAG` in `.env`, or removes the line when the tag equals the repo's pin.
   - It builds or pulls the image first, before touching `.env`.
   - It recreates only the named service, or both if none is named. The other service keeps running its current image until it's recreated.
   - The builder never edits `.env` by hand. Mike's live upgrade runs `./hub set-image v0.34.0 small`, then later `./hub set-image v0.34.0 large`.

9. **Second model on 160GB+ machines: E4B (Mike's decision, 2026-12-07).**
   - Setup's 160GB+ tier writes `google/gemma-4-E4B-it` at `SMALL_GPU_MEM_UTIL=0.25`, the live hub's measured value with 131072 context, instead of the 12B at 0.46.
   - The 12B moves to the documented options in docs/04 (measured: 0.46, needs vLLM ≥ 0.34), with `./hub set-model small google/gemma-4-12B-it` as the command.
   - Docs, CLAUDE.md and the test matrix change to match: the 2×96GB case expects the E4B.

## Left to the builder

- How detection is made testable: for example a `detect_hardware` function with a "print settings only" mode.
- Exact layout thresholds, within goal 3.
- Whether `hub` gets a small command for changing the image tag, such as `./hub set-image <tag>`, mirroring `set-model`. Builder's call; useful for the live step and for admins.
- How the fresh-install end-to-end test keeps clear of the live hub: project name, ports, temp model cache via a symlink to the shared cache.
- Order of work. Suggested: pins and setup (with tests), the end-to-end fresh install, the defect fixes, docs, then the live upgrade last.
