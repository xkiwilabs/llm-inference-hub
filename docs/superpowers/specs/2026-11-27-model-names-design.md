# Real model names for clients (retire `small` / `large`)

Date: 2026-11-27 · Status: draft for approval · Piece 1 of 3 (2: hub fixes from the review, 3: model docs refresh)

## Why

Clients currently see two models called `small` and `large`. That made sense when people only chatted, but users now drive the hub from coding agents (Claude Code, Codex CLI and others). People and agents need to see *which* models are available, pick one per task, and know what each is good at (audio? vision? speed?). `small`/`large` hide all of that, and they lie when an admin swaps a model.

## Goals

1. Clients see the real models, by name, e.g. `gemma-4-26b-a4b` and `gemma-4-12b`, in `/v1/models` and every SDK format.
2. A stable `default` name always routes to the main (larger) model.
3. Each model carries a short description an agent can read to choose a model for a task.
4. `small` and `large` keep working for three months as hidden, deprecated aliases. Removal date **2027-02-27**.
5. Users of the old names get warned two ways: a deprecation header on every old-name response, and an admin report of who still uses them, so the admin can email them.
6. All three SDK formats work with every name: OpenAI (`/v1/chat/completions`, `/v1/models`), Anthropic (`/v1/messages`), Google Gemini (`/v1beta/models/<name>:generateContent`, streaming, and model listing if LiteLLM supports it).
7. New default pair on machines with ≥80 GB of VRAM: **Gemma 4 26B-A4B (main/default) + Gemma 4 12B** (text, image, audio, video; 256K context). Machines under 80 GB keep Gemma 4 E4B as the only model.

## Non-goals

- Renaming the admin side. `set-model small|large`, `SMALL_MODEL`/`LARGE_MODEL`, and the services `vllm-small`/`vllm-large` stay as they are. They are slots on GPUs, and only the admin sees them.
- More than two vLLM models, or any change to DecisiveLM. DecisiveLM stays on its E4B bundle; there is no 12B bundle. It is not a chat model and will not appear in `/v1/models`.
- The review fixes (vLLM tag in setup.sh, context length, `--clear`, metrics, keys pagination, unpinned images) are piece 2. The model alternatives and licences are piece 3. Do not fold them in here, except where this piece's own code path requires it.
- A catch-all that maps `claude-*` (or any unknown) model names to a local model. The docs tell Claude Code users to set the model env vars instead.

## Anti-goals (failure even if it "works")

- **Never alter model output.** The deprecation warning goes in headers and the admin report, never in response text. Injected text would confuse agents and corrupt users' results.
- **No downtime for current users** beyond one LiteLLM restart at switch-over. Every existing `small`/`large` client keeps working unchanged until 2027-02-27.
- No silent breakage on a small-only box. With `LARGE_MODEL` blank, nothing called `large` or the large model's name is listed. `default` and `large` route to the one model that exists.
- No Chinese-origin models in defaults, examples or recommendations.

## Constraints

- The hub is live: LiteLLM `1.82.6` (image `main-latest`), vLLM `cu130-nightly`, up for weeks with real users. Build and test the new config **beside** the running one, e.g. a second LiteLLM container on another port pointing at the same vLLM backends. Then switch over.
- `.env` drives everything. `litellm/config.yaml` is generated only by `render_litellm_config()` in `scripts/render-config.sh`. Keep it the single render path.
- Simplicity first (CLAUDE.md design principles). Bash plus `envsubst`, and one small Python plugin file for LiteLLM. No new services.
- Gemini puts the model name in the URL path, so client-facing names must be URL-safe slugs: lowercase, `[a-z0-9.-]`, no `/`.
- Don't read `.env` / `.env.example` through tools that trip the secrets hook. Ask the owner if something there needs checking.

## Approaches considered

- **A. Change only what clients see (chosen).** Admin slots and `.env` keys unchanged. The renderer derives client names from the model IDs, with an optional override. Aliases and the deprecation plugin sit in LiteLLM. Smallest change, and no migration for existing machines.
- B. Also rename the admin side (`main`/`second` slots, services, `.env` keys). More consistent, but every existing `.env` needs migrating, and "small/large" only bothers clients, not admins. Rejected.
- C. Admin types every client name by hand in `.env`. Full control, but the name goes stale when someone swaps a model and forgets. A's override already gives this when wanted. Rejected as the default.

Warning delivery, chosen: **both** a response header and an admin report. Rejected: injecting text into responses (see anti-goals).

## Design (decided)

### Client-facing names
- Derived in `render-config.sh` from `SMALL_MODEL` / `LARGE_MODEL`: drop the org prefix, lowercase, and drop a trailing `-it`. So `google/gemma-4-26B-A4B-it` → `gemma-4-26b-a4b`, `google/gemma-4-12B-it` → `gemma-4-12b`, `google/gemma-4-E4B-it` → `gemma-4-e4b`.
- Optional `.env` overrides: `SMALL_MODEL_NAME`, `LARGE_MODEL_NAME`.
- If both slots would get the same name, the renderer stops with a clear error.
- The `model_list` entries use these names. The large entry is only rendered when `LARGE_MODEL` is set.

### Aliases (hidden from listings)
- Use LiteLLM `router_settings.model_group_alias` with `hidden: true`. Documented: hidden aliases are omitted from `/v1/models`, `/v1/model/info`, `/v1/model_group/info`.
- `default` → large name if set, else small name.
- `large` → large name if set, else small name (today's behaviour on a small-only box, made explicit).
- `small` → small name.
- `default` is documented as permanent. `small`/`large` are documented as deprecated, removed 2027-02-27.

### Fallback
- `fallbacks: [{"<large-name>": ["<small-name>"]}]`, rendered only when large exists. Must still apply when the request came in as `default` or `large`. Verify.

### Descriptions
- Each `model_list` entry gets `model_info` with a one-line description: modalities, context, what it's for, and "(default)" on the main model.
- Built-in descriptions for the known Gemma 4 IDs (E2B, E4B, 12B, 26B-A4B, 31B). Optional `.env` overrides `SMALL_MODEL_DESCRIPTION` / `LARGE_MODEL_DESCRIPTION`. Unknown models get a generic line naming the HF ID.
- Docs tell agents and users how to read them: `/v1/model/info` with a user key. Verify that a non-admin key can call it.

### Deprecation header
- A LiteLLM custom-callback plugin, `litellm/hub_hooks.py`, mounted into the container and registered under `litellm_settings.callbacks`. It uses `async_post_call_response_headers_hook`, or an equivalent that works in 1.82.6.
- When the *requested* model is `small` or `large`, it adds:
  - `Deprecation` (RFC 9745 form)
  - `Sunset: Sat, 27 Feb 2027 00:00:00 GMT` (RFC 8594)
  - a human-readable header, e.g. `X-Hub-Deprecation: model "small" is retired on 2027-02-27; use "gemma-4-12b"`
- Must cover OpenAI, Anthropic and Gemini routes, streaming and non-streaming.
- **Risk to verify first:** whether the hook sees the alias as the client sent it, or the already-resolved name. If it only sees the resolved name, capture the original in a pre-call hook (e.g. into request metadata) and read it back here.
- The sunset date lives in one place: a default in `render-config.sh`, overridable with `LEGACY_ALIAS_SUNSET` in `.env`.

### Admin report
- New `./hub legacy-users` command. Per API key (alias): number of requests that used `small`/`large` and the last-used time, over the retention LiteLLM keeps.
- It must survive LiteLLM restarts, so build it from data in Postgres: LiteLLM spend logs, or metadata the plugin tags onto the request so it lands in the spend log.
- Fits the existing `scripts/keys.sh` style. Sorted by last use. Listed in `./hub help`, README and CLAUDE.md.

### SDK coverage
- OpenAI, Anthropic and Gemini each get a working example and a docs section.
- Gemini via the Google GenAI SDK: `base_url` = hub root (not `/gemini`, which passes through to Google's real API, like `/anthropic/*`), with the user's hub key. Confirm which auth header the SDK sends (`x-goog-api-key` vs bearer) and that LiteLLM accepts it.

### New default small model (12B)
- `setup.sh`: on ≥80 GB tiers, `SMALL_MODEL=google/gemma-4-12B-it`, with a memory share large enough for 12B weights (~24 GB) plus KV. It must still leave GPU 0 room for DecisiveLM (`DECISIVELM_MEMORY_GB=20`). Measure and pick; ~0.45 on a 96 GB card is the starting guess.
- Under 80 GB, stay on E4B.
- **Before switching any default or the live hub, send a real audio file and an image through the 12B on our `vllm-small` image** (`examples/audio.py`, `examples/multimodal.py`). Its audio path is new (encoder-free) and the image's audio extras were set up for E4B. If audio fails, stop and report; don't ship 12B as default.
- The live machine moves with `./hub set-model small google/gemma-4-12B-it` at switch-over, after that check.

### Docs, examples, CLAUDE.md
- Replace every `small`/`large` client reference with real names or `default`: README, docs/01–05, docs/03 snippets, examples (default `INFERENCE_HUB_MODEL` → `default`), and the audio example's hint (12B or E4B for audio). The review's full touchpoint list: config template, hub usage text, start.sh, status.sh, metrics.sh, setup.sh, pull-models.sh, examples/*, README, docs/01–05, CLAUDE.md.
- Claude Code section: `ANTHROPIC_DEFAULT_OPUS_MODEL` / `ANTHROPIC_DEFAULT_SONNET_MODEL` → the main model name; `ANTHROPIC_DEFAULT_HAIKU_MODEL` → the second model's name.
- docs/02: a "which model for what" table, how to list models and descriptions in each SDK format, the deprecation timeline, the headers, and how fallback now shows up.
- Remove the Qwen rows in docs/04 and docs/01 only where this piece touches those lines. The full refresh is piece 3.
- A short announcement text the admin can send users: new names, `default`, old names stop on 2027-02-27.

## Done means

- Against a side-by-side test gateway, then the live hub after switch-over:
  - `/v1/models` lists exactly the real names (no `small`, `large`, `default`).
  - `default`, `small`, `large` and both real names each answer via the OpenAI, Anthropic and Gemini SDKs, streaming and not.
  - Old-name responses carry the three headers; real-name responses carry none.
  - Fallback works when the large backend is stopped (test gateway only).
  - `./hub legacy-users` shows the test key's old-name calls.
  - A small-only render (blank `LARGE_MODEL`) lists one model, and all aliases route to it.
  - 12B audio and image requests succeed.
- Existing users' `small`/`large` scripts keep working unchanged after switch-over.

## Facts checked (2026-11-27)

- **Live hub:** vllm-small runs `google/gemma-4-E4B-it` at 0.25 memory, `--max-model-len 131072`. vllm-large runs `google/gemma-4-26B-A4B-it`, TP 1, 0.65, `--max-model-len 131072`. Read from the containers' arguments. The live `.env` already matches the documented Gemma IDs, so derived names need no new `.env` keys.
- **GPU use:** GPU 0 uses ~48 GB of 96 (vllm-small + DecisiveLM + other). GPU 1 uses ~65 GB of 96.
- **Gemma 4 12B** (`google/gemma-4-12B-it`) is real, released May 2026:
  - Architecture `Gemma4UnifiedForConditionalGeneration`, 11.95B dense.
  - Inputs: text, image, audio, video. 256K context.
  - Encoder-free: no vision tower or audio encoder.
  - vLLM documents `gemma4_unified`. vLLM's Gemma 4 recipe lists 12B on "1× 40 GB+".
  - Sources: HF model card and `config.json`, docs.vllm.ai.
  - The repo's "only E2B/E4B take audio" lines predate this and must be updated.

## Settled after the builder check (author's calls; owner can override)

1. **The rename and the 12B switch are separate steps.** The rename ships first and on its own. If the 12B audio/image check fails, the rename still ships with E4B as the second model.
   - The 12B switch on the live hub is in scope, as the last step, only after the check passes.
   - Rollback: keep the E4B weights cached, and `./hub set-model small google/gemma-4-E4B-it` restores it.
   - The `small` alias follows the slot, so it moves to 12B.
   - **Both live steps (gateway switch-over, then the 12B swap) get a go-ahead from the owner at the time.**
2. **No new `.env` keys are needed on the live machine.** Optional overrides are documented, not required.
3. **If a route or streaming mode can't carry the headers in 1.82.6,** ship with that gap documented in docs/02. The admin report is the backstop. Not a blocker.
4. **The report must not need prompt or response storage turned on** (`store_prompts` etc.). Tagging request metadata that lands in spend logs is fine.
5. **Old-name headers apply wherever `small`/`large` resolve,** including `large` on a small-only box.
6. **Aliases are removed by hand** after 2027-02-27 (a follow-up change). `LEGACY_ALIAS_SUNSET` only feeds the headers and docs; nothing auto-disables.

## Left to the builder

- Exact plugin mechanics and LiteLLM hook choice, provided they're verified on 1.82.6.
- How the report reads the data (spend logs vs plugin-tagged metadata).
- Description wording.
- The 12B memory share, measured.
- How the side-by-side test gateway is wired.
- Example file layout, e.g. a new `examples/gemini_sdk.py`.
