# Real Model Names Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Clients see and call the hub's real models by name (`gemma-4-26b-a4b`, `gemma-4-12b`). `default` always reaches the main model. `small`/`large` keep working as hidden, deprecated aliases until 2027-02-27, with warning headers and an admin report. All of this works through the OpenAI, Anthropic and Gemini SDK formats.

**Architecture:**
- `scripts/render-config.sh` derives client names and descriptions from `SMALL_MODEL`/`LARGE_MODEL` and builds the `model_list`, hidden `model_group_alias` entries and fallback.
- It also writes `litellm/legacy-aliases.json`.
- A small LiteLLM callback plugin (`litellm/hub_hooks.py`, pure logic in `litellm/hub_deprecation.py`) tags old-name requests and adds deprecation headers.
- `./hub legacy-users` reads those tags from the spend logs in Postgres.
- Everything is tested on a throwaway second LiteLLM container (port 4201) beside the live one before switch-over.

**Tech Stack:** bash + envsubst, Docker Compose, LiteLLM 1.82.6 (`ghcr.io/berriai/litellm:main-latest`), vLLM `cu130-nightly`, Python 3 stdlib (`unittest`, `json`), PyYAML on the host for tests only, curl/jq.

**Spec:** `docs/superpowers/specs/2026-11-27-model-names-design.md` (read it first; its "Settled after the builder check" section is binding).

## Global Constraints

- Removal date **2027-02-27**. Headers on every old-name response:
  - `Deprecation: @1795737600` (RFC 9745; deprecated as of 2026-11-27)
  - `Sunset: Sat, 27 Feb 2027 00:00:00 GMT` (RFC 8594)
  - `X-Hub-Deprecation: model "<alias>" is retired on 2027-02-27; use "<real-name>"`
- Sunset date default lives once, in `render-config.sh`, and can be overridden by `LEGACY_ALIAS_SUNSET` (YYYY-MM-DD) in `.env`. Nothing auto-disables on that date.
- Client names: org prefix dropped, lowercased, trailing `-it` dropped. They must match `^[a-z0-9.-]+$`. Overrides: `SMALL_MODEL_NAME`, `LARGE_MODEL_NAME`. Description overrides: `SMALL_MODEL_DESCRIPTION`, `LARGE_MODEL_DESCRIPTION`.
- Aliases:
  - `default` and `large` → large name if `LARGE_MODEL` set, else small name.
  - `small` → small name.
  - All three are `hidden: true`.
- `/v1/models` lists only real names.
- Never modify model output text. No LiteLLM setting that stores prompts/responses (`store_prompts` etc.).
- Admin side unchanged: `set-model small|large`, `SMALL_MODEL`/`LARGE_MODEL`, services `vllm-small`/`vllm-large`.
- `render_litellm_config` stays the only writer of `litellm/config.yaml`.
- Never read `.env` / `.env.example` with a tool. Scripts that `source` it (as `hub` does) are fine.
- No Chinese-origin models anywhere in defaults, examples or docs this plan touches.
- Commits: plain messages, no AI attribution or trailers. Work on branch `model-names`.
- **Live hub:** do not restart, recreate or reconfigure the live `litellm`, `vllm-small` or `vllm-large` containers in any task except Task 8 and Task 9. Each of those needs the owner's explicit go-ahead at the time.

## Review Focus

1. **A model ID with odd characters** (`nvidia/Gemma-4-31B-IT-NVFP4`, `org/Model_v2`). The derived name must still be a valid slug (underscores → `-`) or the render fails with a message naming the override variable. Test in Task 2.
2. **Both slots set to the same model.** The render stops with an error, not a config with duplicate names. Test in Task 2.
3. **Gemini-format requests with old names** still get the headers, or the gap is written into docs/02. Test in Task 4 smoke.
4. **A streaming request on an old name** (OpenAI SSE and Anthropic SSE): headers are present on the initial response, and the stream content is byte-for-byte normal (no injected text). Test in Task 4 smoke.
5. **Small-only box** (`LARGE_MODEL` blank): `/v1/models` lists one model, `default`/`large` answer from it, `large` still carries headers, and there is no `fallbacks` entry. Test in Task 2 (render) and Task 4 (smoke against a small-only test config).

---

### Task 1: Probe LiteLLM 1.82.6 on a throwaway test gateway

Facts later tasks depend on. Nothing in this task touches the live gateway.

**Files:**
- Create: `tests/gateway.sh` (kept; used again in Tasks 4, 7)
- Create: `docs/superpowers/plans/2026-11-27-model-names-probe.md` (findings)
- Scratch: `$SCRATCH/probe/` for throwaway configs and plugins

**Interfaces:**
- Produces: `tests/gateway.sh up <config.yaml>`, `tests/gateway.sh down`, `tests/gateway.sh key` (prints a test user key, creating alias `hub-smoke-test` once), `tests/gateway.sh delkey`.
- Produces: `tests/gateway.sh render <out-dir>`, added in Task 4 once the renderer exists. It sources `.env` and `scripts/render-config.sh`, calls `render_litellm_config <out-dir>/config.yaml` (with any `SMALL_MODEL=`/`LARGE_MODEL=` given on its command line taking precedence over `.env`), and copies `litellm/hub_*.py` into `<out-dir>` when it isn't `litellm/` itself.
  - Runs container `hub-litellm-test` from the same image as compose's `litellm`.
  - Network `llm-inference-hub_default`, host port `127.0.0.1:4201`.
  - Same `DATABASE_URL`/`LITELLM_MASTER_KEY`, read by `source`-ing `$HUB_DIR/.env` like `hub` does.
  - Mounts the given config's directory at `/app/hub`, with `--config /app/hub/<basename>`.
- Produces: the probe notes file answering Q1–Q7 below with evidence (curl output excerpts).

- [ ] **Step 1: Write `tests/gateway.sh`.** Set `HUB_DIR` from the script's location and `source` `.env`. `up` waits until `/health/liveliness` answers on 4201 (timeout 120 s). Keys are made through the 4201 admin API (`/key/generate` with `key_alias`) and saved to `$SCRATCH/hub-smoke-test.key` with mode 600. Never print the master key.
- [ ] **Step 2: Write a probe config** in `$SCRATCH/probe/config.yaml`.
  - Real names `gemma-4-e4b` → `http://vllm-small:8001/v1`, `gemma-4-26b-a4b` → `http://vllm-large:8002/v1`.
  - `router_settings.model_group_alias` with `default`, `small`, `large` as `{model: ..., hidden: true}`.
  - `fallbacks: [{"gemma-4-26b-a4b": ["gemma-4-e4b"]}]`.
  - `model_info.description` on each.
  - A probe plugin `probe_hooks.py` that, in `async_pre_call_hook`, `async_post_call_success_hook` and `async_post_call_response_headers_hook`, logs `data.get("model")`, `data.get("metadata",{}).get("model_group")`, any `proxy_server_request.body.model` and the call type. It also returns `{"x-probe": "1"}` from the headers hook and appends tag `probe-tag` to `data["metadata"]["tags"]` in pre-call.
- [ ] **Step 3: `tests/gateway.sh up $SCRATCH/probe/config.yaml`.** Expected: liveliness OK on 4201.
- [ ] **Step 4: Answer and record, each with the command and the excerpt:**
  - **Q1** `GET /v1/models` with the test key: are `default`/`small`/`large` hidden?
  - **Q2** For `model: "small"`, which field in which hook holds the literal `"small"`?
  - **Q3** Does `x-probe` appear on each of these?
    - OpenAI `/v1/chat/completions`, stream false and true
    - Anthropic `/v1/messages`, stream false and true
    - Gemini `/v1beta/models/small:generateContent` and `:streamGenerateContent?alt=sse`
  - **Q4** Gemini auth: does `x-goog-api-key: <key>` work, does `Authorization: Bearer` work? Does `GET /v1beta/models` list models?
  - **Q5** Can the test user key call `GET /v1/model/info`, and does it show `description`?
  - **Q6** In Postgres, does `"LiteLLM_SpendLogs".request_tags` contain `probe-tag` for those calls, and how does it join to `"LiteLLM_VerificationToken".key_alias`? Use `docker compose exec -T postgres psql -U litellm -d litellm -c ...`.
  - **Q7** Fallback via alias: copy the config with the large `api_base` port changed to `9999`, restart the test gateway, request `default`. Answered by e4b? `x-litellm-attempted-fallbacks: 1`?
- [ ] **Step 5: Record the decisions** in the probe notes:
  - The hook/field to detect the requested alias (Task 3 uses it).
  - Which routes carry headers (Task 4 asserts exactly those; any gap goes into docs/02 in Task 7).
  - The Gemini auth header (Task 7 docs).
  - The spend-log query (Task 5).
  - If Q1 fails (aliases listed), stop and report to the owner before continuing.
- [ ] **Step 6: `tests/gateway.sh down`.** Then commit `tests/gateway.sh` and the probe notes.

```bash
git add tests/gateway.sh docs/superpowers/plans/2026-11-27-model-names-probe.md
git commit -m "Add test gateway script and LiteLLM probe findings"
```

### Task 2: Renderer — real names, descriptions, hidden aliases, fallback

**Files:**
- Modify: `scripts/render-config.sh`
- Modify: `litellm/config.template.yaml`
- Modify: `.gitignore` (add `litellm/legacy-aliases.json`)
- Create: `tests/test_render.sh`

**Interfaces:**
- Produces (all in `render-config.sh`, sourced by start.sh, set-model.sh, status.sh, keys.sh):
  - `model_client_name <hf-id>` prints the derived slug. For example `google/gemma-4-26B-A4B-it` → `gemma-4-26b-a4b`, `org/Model_v2` → `model-v2`, `nvidia/Gemma-4-31B-IT-NVFP4` → `gemma-4-31b-it-nvfp4`.
  - `small_client_name` / `large_client_name` print the override if set, else the derived name. They exit non-zero with a message naming the override variable if the result fails `^[a-z0-9.-]+$`.
  - `model_description <hf-id>` prints a built-in one-liner for the five Gemma 4 IDs, else `"<hf-id> served by vLLM"`.
  - `render_litellm_config [out_path]`:
    - Default out is `$HUB_DIR/litellm/config.yaml`.
    - Also writes `$(dirname out)/legacy-aliases.json` = `{"sunset": "<YYYY-MM-DD>", "aliases": {"small": "<name>", "large": "<name>"}}`.
    - Fails (non-zero, nothing written) on duplicate names.
- Built-in descriptions (exact copy):
  - `google/gemma-4-26B-A4B-it`: `Main model. Gemma 4 26B MoE (4B active): text + image, 256K context. Best for coding, agents, reasoning.`
  - `google/gemma-4-12B-it`: `Gemma 4 12B: text + image + audio + video, 256K context. Use for audio and faster multimodal tasks.`
  - `google/gemma-4-E4B-it`: `Gemma 4 E4B: text + image + audio, 128K context. Fast and light.`
  - `google/gemma-4-E2B-it`: `Gemma 4 E2B: text + image + audio, 128K context. Smallest and fastest.`
  - `google/gemma-4-31B-it`: `Gemma 4 31B dense: text + image, 256K context. Highest quality, slower.`
  - The large slot's description gets ` (default)` appended when it is the `default` target. So does the small slot's when no large model is set.

- [ ] **Step 1: Write `tests/test_render.sh`.**
  - It sources `scripts/render-config.sh` with `HUB_DIR` set to the repo and renders into `mktemp -d` dirs.
  - Assertions are a `python3 -c` with `yaml.safe_load`; it exits non-zero with a message on the first failure.
  - Cases:
    - **`both`:** `SMALL_MODEL=google/gemma-4-12B-it`, `LARGE_MODEL=google/gemma-4-26B-A4B-it`.
      - `model_name`s == `["gemma-4-12b","gemma-4-26b-a4b"]`, with api_bases `http://vllm-small:8001/v1` and `http://vllm-large:8002/v1`.
      - Aliases == `{default: gemma-4-26b-a4b, large: gemma-4-26b-a4b, small: gemma-4-12b}`, all hidden.
      - `fallbacks == [{"gemma-4-26b-a4b": ["gemma-4-12b"]}]`.
      - Large description ends `(default)`.
      - `legacy-aliases.json` sunset `2027-02-27`.
    - **`small-only`:** `LARGE_MODEL=""`.
      - One `model_list` entry; `default`/`large`/`small` → `gemma-4-12b`.
      - No `fallbacks` key.
      - Small description ends `(default)`.
    - **`override`:** `LARGE_MODEL_NAME=main-model`, `LEGACY_ALIAS_SUNSET=2027-03-31`. Names and JSON reflect them.
    - **`odd-id`:** `SMALL_MODEL=org/Model_v2` gives `model-v2`. `SMALL_MODEL_NAME="Bad Name"` makes the render fail with output containing `SMALL_MODEL_NAME`.
    - **`duplicate`:** both slots `google/gemma-4-12B-it` makes the render fail, and no out file is written.
    - **`decisivelm`:** `DECISIVELM_URL=http://host.docker.internal:8003` still yields the two pass-through endpoints.
    - **`callbacks`:** `litellm_settings.callbacks == "hub_hooks.proxy_handler_instance"`. The plugin arrives in Task 3, but the line is rendered here.
- [ ] **Step 2: Run `bash tests/test_render.sh`.** Expected: FAIL on the first case (old template).
- [ ] **Step 3: Implement the functions above and the new template.**
  - The template keeps `general_settings` as today.
  - Add `${MODEL_LIST}`, a `router_settings:` block with `model_group_alias:` built from `${MODEL_ALIASES}`, and `${FALLBACKS}`.
  - Keep `${DECISIVELM_PASSTHROUGH}`.
  - `litellm_settings` gets the `callbacks` line and drops the hard-coded `fallbacks`.
  - Build the blocks in bash as `render_litellm_config` already does for DecisiveLM. Write the JSON with `python3 -c 'import json,sys; ...'` and pass values as argv.
  - Use the alias syntax confirmed in Task 1, Q1.
- [ ] **Step 4: Run `bash tests/test_render.sh`.** Expected: `all render tests passed`.
- [ ] **Step 5: Commit.**

```bash
git add scripts/render-config.sh litellm/config.template.yaml .gitignore tests/test_render.sh
git commit -m "Render real model names, hidden legacy aliases and descriptions"
```

### Task 3: Deprecation plugin

**Files:**
- Create: `litellm/hub_deprecation.py` (pure logic, stdlib only)
- Create: `litellm/hub_hooks.py` (LiteLLM glue)
- Create: `tests/test_hub_deprecation.py`
- Modify: `docker-compose.yml` (litellm service only: mount `./litellm:/app/hub:ro`, command `--config /app/hub/config.yaml ...`)

**Interfaces:**
- Consumes: `legacy-aliases.json` format from Task 2. Alias-detection field from probe notes (Task 1).
- Produces, in `hub_deprecation.py`:
  - `load_aliases(path: str) -> dict`. Returns `{"sunset": str, "aliases": {alias: target}}`, or `{"sunset": "", "aliases": {}}` if the file is missing or invalid.
  - `legacy_alias(requested: str | None, aliases: dict) -> str | None`. Exact match on `small`/`large` only; case-sensitive.
  - `deprecation_headers(alias: str, target: str, sunset: str) -> dict[str, str]`. Returns exactly the three headers in Global Constraints. `Deprecation` is a fixed `@1795737600`. `Sunset` is computed from `sunset` as an RFC 7231 HTTP-date at 00:00:00 GMT.
  - `LEGACY_TAG_PREFIX = "legacy-alias:"`
- Produces, in `hub_hooks.py`: `proxy_handler_instance`, a `CustomLogger` subclass.
  - Pre-call: if `legacy_alias(...)`, append `f"legacy-alias:{alias}"` to `data["metadata"]["tags"]` (create the list if needed), and stash the alias where the headers hook can read it (per probe notes).
  - Headers hook: return `deprecation_headers(...)` or `{}`.
  - Every hook body is wrapped so an exception is logged and swallowed. The plugin must never fail a request.

- [ ] **Step 1: Write `tests/test_hub_deprecation.py`** (`unittest`, imports `litellm/hub_deprecation.py` via `sys.path`). Tests:
  - `test_headers_small`: `deprecation_headers("small","gemma-4-12b","2027-02-27")` == `{"Deprecation": "@1795737600", "Sunset": "Sat, 27 Feb 2027 00:00:00 GMT", "X-Hub-Deprecation": 'model "small" is retired on 2027-02-27; use "gemma-4-12b"'}`
  - `test_legacy_alias_matches_only_old_names`: `small` → `small`; `gemma-4-12b`, `default`, `Small`, `None` → `None`
  - `test_load_aliases_missing_file`: a missing path → empty aliases, no exception
  - `test_sunset_override`: `"2027-03-31"` → `"Wed, 31 Mar 2027 00:00:00 GMT"`
- [ ] **Step 2: Run `python3 -m unittest tests/test_hub_deprecation.py -v`.** Expected: FAIL (module missing).
- [ ] **Step 3: Implement `hub_deprecation.py`, then `hub_hooks.py`.** `hub_hooks.py` loads `/app/hub/legacy-aliases.json` once at import.
- [ ] **Step 4: Run the unit tests.** Expected: 4 passed.
- [ ] **Step 5: Verify the compose change without touching the live gateway.** Run `docker compose config` and check the litellm service shows the new mount and command. Do **not** run `up`.
- [ ] **Step 6: Commit.**

```bash
git add litellm/hub_deprecation.py litellm/hub_hooks.py tests/test_hub_deprecation.py docker-compose.yml
git commit -m "Add deprecation headers and legacy-alias tagging plugin"
```

### Task 4: Smoke test across the three SDK formats

**Files:**
- Create: `tests/smoke.sh`

**Interfaces:**
- Consumes: `tests/gateway.sh` (Task 1), the rendered config (Task 2), the plugin (Task 3).
- Produces: `tests/smoke.sh <base-url> <key-file> [--small-only]`. Exits 0 when all checks pass and prints one `PASS`/`FAIL` line per check. It is reused against the live hub in Task 8.

- [ ] **Step 1: Write `tests/smoke.sh`.** It uses curl with `-D` to capture headers, and jq. Each check uses `max_tokens` ≤ 16. Real names are read from `/v1/model/info`. Checks:
  - `/v1/models` ids == the real names exactly. One with `--small-only`.
  - For each of `default`, `small`, `large`, and each real name, call:
    - OpenAI chat, stream false and true
    - Anthropic messages, stream false and true
    - Gemini generateContent and streamGenerateContent, with the auth header from the probe notes
    - Each returns 200 with non-empty text.
  - Headers:
    - `small`/`large` responses carry all three deprecation headers (exact values) on every route the probe notes say supports headers.
    - Real names and `default` carry none.
  - Streamed bodies contain no `retired` text.
  - `/v1/model/info` shows a description for each real name.
- [ ] **Step 2: Add `render` to `tests/gateway.sh`, then render a test config and run the smoke test.**
  - Render with `tests/gateway.sh render $SCRATCH/gw`, which uses the live `SMALL_MODEL`/`LARGE_MODEL` (E4B + 26B) from `.env`.
  - Run `tests/gateway.sh up $SCRATCH/gw/config.yaml`, then `tests/gateway.sh key`, then `bash tests/smoke.sh http://127.0.0.1:4201 $SCRATCH/hub-smoke-test.key`.
  - Expected: all PASS.
- [ ] **Step 3: Repeat for the small-only and fallback cases.**
  - Small-only: `LARGE_MODEL= tests/gateway.sh render $SCRATCH/gw-small`, then up and run with `--small-only`. Expected: all PASS.
  - Fallback: dead large port. Expected: `default` answered, `x-litellm-attempted-fallbacks: 1`.
- [ ] **Step 4: `tests/gateway.sh down`.** Commit.

```bash
git add tests/smoke.sh tests/gateway.sh
git commit -m "Add three-format smoke test for model names and deprecation headers"
```

### Task 5: `./hub legacy-users`

**Files:**
- Modify: `scripts/keys.sh` (new `legacy` action)
- Modify: `hub` (usage text + `legacy-users) source "$HUB_DIR/scripts/keys.sh" legacy "$@" ;;`)

**Interfaces:**
- Consumes: the tag `legacy-alias:<alias>` (Task 3) and the spend-log query (probe notes, Q6).
- Produces: `./hub legacy-users`, which prints a table: `Key`, `Alias used` (small/large), `Requests`, `Last used` (local time), sorted by last used, newest first. With no rows it prints `No requests have used the old names (small/large).` It also prints the sunset date from `litellm/legacy-aliases.json`.

- [ ] **Step 1: Generate data on the test gateway.** Bring it back up with the Task 4 config. Make 2 `small` and 1 `large` requests with the test key.
- [ ] **Step 2: Run `./hub legacy-users`.** Expected before implementing: `unknown command`.
- [ ] **Step 3: Implement.**
  - Query Postgres with `docker compose ... exec -T postgres psql -U litellm -d litellm -At -F $'\t' -c "<query>"`. Use the probe-notes query, grouped by key alias and tag.
  - Format with `column -t` or printf.
  - No interpolation of user input into SQL. The command takes no arguments.
- [ ] **Step 4: Run `./hub legacy-users`.** Expected: a row `hub-smoke-test  small  2  <time>` and one `large  1` row.
- [ ] **Step 5: `tests/gateway.sh down`, then commit.**

```bash
git add scripts/keys.sh hub
git commit -m "Add hub legacy-users report for old model names"
```

### Task 6: Admin scripts show client names; 12B default in setup

**Files:**
- Modify: `scripts/start.sh:27-32`, `scripts/status.sh:5-11`, `scripts/metrics.sh:80-100`, `scripts/set-model.sh` (final echo lines), `scripts/setup.sh:172-203`

**Interfaces:**
- Consumes: `small_client_name`, `large_client_name` (Task 2).

- [ ] **Step 1: Update the start, status and metrics displays.** start/status/metrics show each slot as `small slot: google/gemma-4-12B-it → served as "gemma-4-12b"`. Status adds the line `default → "<name>"`.
- [ ] **Step 2: Update the set-model confirmation.** It prints `Clients now call it "<name>" (old alias "small" still works until <sunset>)`.
- [ ] **Step 3: Update `setup.sh` defaults.**
  - The ≥160 GB and 80–159 GB tiers set `SMALL_MODEL=google/gemma-4-12B-it`, with `SMALL_GPU_MEM_UTIL` = the value measured in Task 9. Use `0.45` until then, with a comment pointing at Task 9.
  - Under 80 GB stays E4B.
  - Update the echo lines to match.
- [ ] **Step 4: Verify.**
  - Run `bash -n` on each changed script.
  - Run `./hub status`, which is read-only. It shows the derived names for the live models (`gemma-4-e4b`, `gemma-4-26b-a4b`).
  - Run `bash tests/test_render.sh`. Expected: still passes.
- [ ] **Step 5: Commit.**

```bash
git add scripts/start.sh scripts/status.sh scripts/metrics.sh scripts/set-model.sh scripts/setup.sh
git commit -m "Show client model names in admin output; default small model to Gemma 4 12B"
```

### Task 7: Examples, docs, CLAUDE.md, user announcement

**Files:**
- Modify: `examples/test_connection.py`, `examples/test_connection.ts`, `examples/chat_session.py`, `examples/streaming.py`, `examples/multimodal.py`, `examples/audio.py`
- Create: `examples/anthropic_sdk.py`, `examples/gemini_sdk.py`
- Modify: `README.md`, `docs/01-server-setup.md`, `docs/02-client-connection.md`, `docs/03-examples.md`, `docs/04-managing-models.md`, `docs/05-troubleshooting.md`, `CLAUDE.md`
- Create: `docs/announcements/2026-11-model-names.md`

**Interfaces:**
- Consumes: names, aliases, headers, the Gemini auth header and route gaps (probe notes), and `./hub legacy-users`.

- [ ] **Step 1: Update the examples.**
  - The default `INFERENCE_HUB_MODEL` becomes `default`.
  - `audio.py` defaults to `INFERENCE_HUB_AUDIO_MODEL`, else the first model whose `/v1/model/info` description mentions `audio`. Its error hint says audio needs Gemma 4 12B, E4B or E2B.
  - `anthropic_sdk.py`: list models, send one message, stream one message.
  - `gemini_sdk.py`, using `google-genai`: `genai.Client(api_key=KEY, http_options=types.HttpOptions(base_url=HUB_ROOT))`, then `generate_content` and `generate_content_stream`, plus `models.list()` if the probe says it works.
  - Each example prints which model answered.
- [ ] **Step 2: Run the examples against the test gateway.**
  - Bring it up with the Task 4 config. Make a venv in `$SCRATCH/venv` with `openai anthropic google-genai`.
  - Run `test_connection.py`, `anthropic_sdk.py`, `gemini_sdk.py`, `streaming.py`, `multimodal.py` with a small generated PNG, and `audio.py` with a short generated WAV (sine tone + `espeak` if present).
  - Expected: each exits 0. `audio.py` succeeds on `gemma-4-e4b`.
- [ ] **Step 3: Update the docs.** Every `small`/`large` client reference becomes real names or `default`, using the review's touchpoint list in the spec.
  - **docs/02:**
    - Connection table for all three SDKs. Gemini base URL is the hub root, not `/gemini`, with the auth header from the probe.
    - "Which model for what" table.
    - How to read descriptions (`/v1/model/info`).
    - Deprecation section with the three headers, the date and any route gap from the probe.
    - Fallback section using real names.
  - **docs/03:** Claude Code env vars. OPUS/SONNET → main name, HAIKU → second name. Add a Codex CLI snippet only if verified working; otherwise leave it for piece 2.
  - **docs/04:**
    - Defaults table: 26B-A4B + 12B, with E4B for under 80 GB.
    - The 12B in the variants table.
    - "Only E2B/E4B take audio" becomes "E2B, E4B and 12B".
    - Delete the "clients always use small/large" section.
    - Replace the four Qwen rows and the `qwen25` hint with a pointer to piece 3 ("alternatives coming"). docs/01:132 gets the same treatment.
  - **CLAUDE.md:** the architecture/model lines, the new `legacy-users` command, the plugin files, `legacy-aliases.json`, and the 12B default.
- [ ] **Step 4: Write `docs/announcements/2026-11-model-names.md`.** At most 150 words, for the owner to send users:
  - New names and `default`.
  - How to see the list.
  - The old names stop working on 27 Feb 2027.
  - What to change in Claude Code / scripts.
- [ ] **Step 5: Verify.**
  - Run `grep -rnE '"(small|large)"|model[=:] *(small|large)\b' README.md docs examples`. Remaining hits are only in deprecation/legacy explanations.
  - Run `grep -rniE 'qwen|deepseek|glm|kimi|minimax' README.md docs examples CLAUDE.md`. Expected: no hits.
  - Run `tests/gateway.sh down`.
- [ ] **Step 6: Commit.**

```bash
git add examples docs README.md CLAUDE.md
git commit -m "Docs and examples use real model names; add Anthropic and Gemini SDK examples"
```

### Task 8: Live switch-over of the gateway (owner go-ahead required)

**Files:** none changed (the deploy step).

- [ ] **Step 1: Ask the owner for a go-ahead.** Say: LiteLLM restarts once (seconds of downtime), old names keep working, and the model backends are untouched. Wait for an explicit yes.
- [ ] **Step 2: Render the live config and recreate the gateway.** Run `tests/gateway.sh render litellm`, then `docker compose -f docker-compose.yml --env-file "$HUB_DIR/.env" up -d --force-recreate --no-deps litellm`. Wrap the second command in a script that sets `HUB_DIR`; the env file is only passed, never read by a tool.
- [ ] **Step 3: Check the live hub.**
  - Run `./hub add-key hub-smoke-test` (or reuse it), then `bash tests/smoke.sh http://127.0.0.1:4200 <key-file>`. Expected: all PASS.
  - Run `./hub list-keys`, which shows the existing users unchanged.
- [ ] **Step 4: Roll back if needed.** If any check fails:
  - Run `git checkout master -- scripts/render-config.sh litellm/config.template.yaml docker-compose.yml`, re-render with `tests/gateway.sh render litellm`, recreate litellm as in Step 2, and confirm `small`/`large` answer.
  - Then `git checkout model-names -- <same files>` to restore the branch, and report.
- [ ] **Step 5: Delete the smoke key with `./hub delete-key hub-smoke-test`.**

### Task 9: Gemma 4 12B check, then live swap (owner go-ahead required for the swap)

**Files:**
- Modify: `scripts/setup.sh` (measured `SMALL_GPU_MEM_UTIL`)
- Modify: `docs/04-managing-models.md` (measured memory)

- [ ] **Step 1: Download the 12B.** Run `hf download google/gemma-4-12B-it` (via `./hub`-sourced env for `HF_TOKEN`).
- [ ] **Step 2: Start a side vLLM on GPU 0** without touching `vllm-small`. Use `docker run -d --name hub-vllm-12b-test --runtime nvidia -e NVIDIA_VISIBLE_DEVICES=0 -p 127.0.0.1:8011:8011`, the same image as `vllm-small`, and the HF cache mount. Flags match the compose `vllm-small` command except:
  - `--model google/gemma-4-12B-it`
  - `--port 8011`
  - `--max-model-len 131072`
  - `--gpu-memory-utilization 0.40`
  - Check first that GPU 0 has ≥ 45 GB free (`nvidia-smi`); if not, stop and report.
- [ ] **Step 3: Test the side vLLM directly.** Run `examples/audio.py`, `examples/multimodal.py` and a tool-call request (one function, `tool_choice: auto`) against `http://127.0.0.1:8011/v1`. Expected:
  - Audio is transcribed or described sensibly.
  - The image is described.
  - The response contains a parsed `tool_calls` entry.
  - If audio fails, stop. Record the error in the probe notes and report. The rename stays shipped with E4B.
- [ ] **Step 4: Measure memory.** Record the side container's GPU memory (`nvidia-smi --query-compute-apps`) and vLLM's logged KV-cache capacity. Pick the smallest utilisation that gives ≥ 2× the 131072-token KV capacity, and write it into `setup.sh` and docs/04.
- [ ] **Step 5: `docker rm -f hub-vllm-12b-test`.** Commit.

```bash
git add scripts/setup.sh docs/04-managing-models.md
git commit -m "Measured memory share for Gemma 4 12B"
```

- [ ] **Step 6: Ask the owner for a go-ahead on the live swap.** Explain: vllm-small restarts with the 12B (a few minutes in which old-`small` and `gemma-4-e4b` calls fail or fall back), the clients' second model name becomes `gemma-4-12b`, and rollback is `./hub set-model small google/gemma-4-E4B-it`. Ask the owner to set `SMALL_GPU_MEM_UTIL` in `.env` to the measured value, or to approve a `sed` on that one key. Then run `./hub set-model small google/gemma-4-12B-it`.
- [ ] **Step 7: Run `bash tests/smoke.sh http://127.0.0.1:4200 <key-file>` and `examples/audio.py` against the live hub.** Expected: all PASS, and audio on `gemma-4-12b`. Delete the smoke key.
