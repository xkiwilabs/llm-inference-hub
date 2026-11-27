# LiteLLM 1.82.6 probe findings (Task 1)

Run 2026-11-27 on a test gateway (`tests/gateway.sh`, port 4201): same image as the live gateway, live vLLM backends, live Postgres, test key `hub-smoke-test`. Probe plugin logged the hook inputs.

| Q | Finding | Evidence |
|---|---|---|
| Q1 hidden aliases | **Work.** `/v1/models` = `["gemma-4-e4b","gemma-4-26b-a4b"]` with `default`/`small`/`large` defined as `model_group_alias: {name: {model: ..., hidden: true}}` under `router_settings`. | curl `/v1/models` |
| Q2 requested name | `data["model"]` holds the literal alias (`"small"`) in `async_pre_call_hook` **and** in `async_post_call_response_headers_hook`. So does `data["proxy_server_request"]["body"]["model"]`. No stashing needed. | probe log lines, OpenAI and Anthropic |
| Q3 headers hook | Fires on OpenAI chat (stream and non-stream) and Anthropic messages (stream and non-stream): `x-probe: 1` present. **Does not fire on Gemini** `:generateContent` / `:streamGenerateContent`; the pre-call hook doesn't run there either. | `-D` header dumps |
| Q4 Gemini | `x-goog-api-key: <hub key>` and `Authorization: Bearer <hub key>` both work. Streaming with `?alt=sse` works. **`GET /v1beta/models` → 404**, so the Gemini SDK can't list models; use `/v1/models` or `/v1/model/info`. | curl |
| Q5 model info | A normal user key can call `GET /v1/model/info`, and each entry carries `model_info.description`. Hidden aliases are absent. | curl |
| Q6 spend logs | `"LiteLLM_SpendLogs".model_group` = the requested name (`small`) for OpenAI and Anthropic calls. Join: `s.api_key = t.token` on `"LiteLLM_VerificationToken"` gives `key_alias`. Gemini rows have `model_group = ''` and the resolved backend model only, so old-name Gemini calls can't be identified. Tags added in pre-call land in `request_tags` for OpenAI only (not Anthropic). | psql |
| Q7 fallback | `fallbacks: [{"gemma-4-26b-a4b": [...]}]` does **not** cover requests made via an alias: `default`/`large` → 500, "No fallback model group found for original model_group=default". **Adding entries keyed by the alias names fixes it:** `{"default": ["gemma-4-e4b"]}, {"large": ["gemma-4-e4b"]}` → 200, `x-litellm-attempted-fallbacks: 1`, OpenAI and Anthropic. | curl with large api_base on a dead port |

## Decisions for later tasks

- **Task 2:** render one fallback entry per name that resolves to the large model: the real large name, plus `default` and `large`.
- **Task 3:** the plugin detects old names from `data["model"]` in the headers hook. The pre-call tag isn't needed for the report (see Q6), so the plugin only adds headers.
  - Ruling: drop the `legacy-alias:` tag. Spend logs already record the requested name for every route the tag could reach; Anthropic doesn't keep tags anyway.
- **Task 4:** assert headers on OpenAI and Anthropic, stream and non-stream. For Gemini, assert the call works and that no header appears; that gap is documented.
- **Task 5:** the report queries `model_group IN ('small','large')`, grouped by `key_alias` and `model_group`, with `max("startTime")`.
- **Task 7 (docs/02):**
  - Old-name calls through the Gemini format get no warning header and don't show in `./hub legacy-users`. Gemini format wasn't documented before this change, so existing users are unlikely to be on it.
  - The Gemini SDK can't list models.
  - Both auth headers work.

## Noticed in passing (out of scope — piece 2)

The Anthropic and Gemini responses from Gemma included reasoning-style text ("Here's a thinking process…", "The user is issuing…") in the answer with `max_tokens` 8. The OpenAI route answered directly. It may just be the truncation, or the reasoning parser's output not being separated on those routes. Check in piece 2 with normal `max_tokens`, since it would matter to Claude Code users.

## Gemma 4 12B check (Task 9, 2026-11-27)

Side vLLM on GPU 0, port 8021; the live `vllm-small` was untouched.

- **The current images can't load it.** Both `vllm-small` (built 2026-10-13 on base `cu130-nightly`) and the base nightly date from 2026-04-22: vLLM 0.19.2-dev with transformers 5.5.4. They fail with "model type `gemma4_unified` … Transformers does not recognize this architecture".
- **It works on vLLM 0.34.0** (released 2026-11-16, transformers 5.22.2, CUDA 13.0, matches driver 580 / CUDA 13.0). Test image built from our Dockerfile with `VLLM_IMAGE_TAG=v0.34.0` as `llm-inference-hub/vllm-audio:v0.34.0`. Healthy in ~95 s with the same flags as `vllm-small`, including the gemma4 parsers and chat template.
- **Memory:**
  - At 0.40: KV cache 161,448 tokens (1.23× a 131,072-token request).
  - At 0.46: 263,121 tokens (2.01×), GPU use 41.7 GB.
  - Weights + non-torch: 24.06 GiB. Peak activation: 3.62 GiB. CUDA graphs: 0.59 GiB.
  - Chosen value: **0.46**.
- **Function check:** audio is transcribed, the image is described, and the tool call parsed (`get_weather {"city": "Sydney"}`, content null).
- **Side-by-side with the live E4B** (temperature 0, max_tokens 150; synthetic espeak voice, a 64×64 pure-red PNG):

| Test | E4B (live, vLLM 0.19) | 12B (vLLM 0.34) |
|---|---|---|
| Transcribe "quick brown fox" | exact | "the weak brown fox jumped…" |
| Transcribe meeting request | exact | "…for **my** research team" |
| Translate meeting request → FR | correct | invented "le 10 mai" for Thursday |
| Image colour | red ✓ | "pink" ✗ |
| Bat-and-ball | leaked reasoning text into `content`, hit max_tokens | correct, 15 tokens |

Small, synthetic sample, but the 12B was *less* accurate on audio and image than the E4B here. It was better on text reasoning. The owner should decide the swap with this in hand. Also note that an earlier translate request with no `max_tokens` was still running at 120 s.
