# Managing Models

How to swap, add, and remove models.

## Default models

Out of the box, inference-hub runs Google's **Gemma 4** family in two slots:

| Slot | HF model ID | Clients call it | Params | Modalities | Notes |
|---|---|---|---|---|---|
| large | `google/gemma-4-26B-A4B-it` | `gemma-4-26b-a4b`, `default` | 26B MoE, 4B active | text + image | Main model. Mixture-of-experts, runs near dense-4B speed |
| small (160GB+) | `google/gemma-4-12B-it` | `gemma-4-12b` | 12B dense | text + image + **audio** + video | 256K context. Needs vLLM ≥ 0.34. `SMALL_GPU_MEM_UTIL=0.46` on a 96GB card ≈ 41.7GB: 24GB weights + cache for two 128K-token requests (measured) |
| small (<160GB) | `google/gemma-4-E4B-it` | `gemma-4-e4b` | ~8B (4.5B effective) | text + image + **audio** | ~16GB in bf16 |

All support tool calling with the `gemma4` parser (already wired up in `docker-compose.yml`).

The slots (`small`, `large`) are only an admin's handle for "which GPU and which vLLM service". Clients never see them; they see each model's own name (see [Model names in the API](#model-names-in-the-api)).

### Other Gemma 4 variants

| Model | Size | Modalities | When to use |
|---|---|---|---|
| `google/gemma-4-E2B-it` | ~2B | text + image + audio | Very low VRAM / edge |
| `google/gemma-4-E4B-it` | ~8B | text + image + audio | **Default second model** under 160GB |
| `google/gemma-4-12B-it` | 12B dense | text + image + audio + video | **Default second model** on 160GB+ |
| `google/gemma-4-26B-A4B-it` | 26B MoE | text + image | **Default main model** |
| `google/gemma-4-31B-it` | 31B dense | text + image | Slightly higher quality, much slower than the 26B MoE; ~62GB of weights in bf16 |
| `nvidia/Gemma-4-31B-IT-NVFP4` | 31B @ NVFP4 | text + image | 31B dense in ~18GB (Blackwell only) |

E2B, E4B and 12B accept audio input. 26B MoE and 31B dense are text + image only — sending audio to them returns a 400.

## Changing models

```bash
# Put the 12B in the small slot
./hub set-model small google/gemma-4-12B-it

# Switch the main model
./hub set-model large google/gemma-4-31B-it

# Remove the large-slot model (free up VRAM; "default" then goes to the small slot)
./hub set-model large --clear
```

Each command updates `.env`, downloads the new model if needed, and restarts the affected service. LiteLLM is also restarted so it picks up the new model name, and the command prints the name clients now use.

## Adding a large model

If your machine was set up with only a small-slot model (single GPU), you can add a main model later:

```bash
./hub set-model large google/gemma-4-26B-A4B-it
```

This sets `LARGE_MODEL` in `.env`, downloads the model, and starts the `vllm-large` container. `default` moves to it.

## Removing the large model

```bash
./hub set-model large --clear
```

Blanks `LARGE_MODEL` in `.env`, scales the `vllm-large` container to 0 replicas and restarts LiteLLM so the model disappears from the list. VRAM is freed immediately, and `default` goes to the small-slot model.

## Pre-downloading models

To download models without starting them (useful for slow connections):

```bash
./hub pull-models
```

This downloads whatever is in `SMALL_MODEL` and `LARGE_MODEL` in `.env` to `~/.cache/huggingface`, plus the DecisiveLM bundle and its backbone if `DECISIVELM_BUNDLE_REPO` is set (see [DecisiveLM](06-decisivelm.md)).

## Using non-Gemma models

Any model on HuggingFace that vLLM supports works. A reviewed list of non-Gemma alternatives (Mistral, Meta, NVIDIA and others), with licences and vLLM flags, is coming in a follow-up update to this page.

> **Heads up:** the default vLLM command in `docker-compose.yml` passes `--tool-call-parser gemma4`, `--reasoning-parser gemma4`, and a Gemma-specific chat template. If you swap to a non-Gemma model, change `TOOL_CALL_PARSER` in `.env` to that model's parser (e.g. `mistral`, `openai`) and update the chat-template flag accordingly, or remove those flags entirely.

## Model names in the API

Clients see each model under a name derived from its HF ID: the org is dropped, it's lowercased, and a trailing `-it` is dropped. So `google/gemma-4-26B-A4B-it` becomes `gemma-4-26b-a4b`. Swapping a model changes the name clients see; `./hub status` shows the mapping.

- **`default`** always routes to the large-slot model (or the small-slot one if there's no large model). Clients that don't care which model they get should use it; it survives model swaps.
- **Descriptions:** each model carries a one-line description that agents read from `/v1/model/info`. Gemma 4 models get a built-in one. Set `SMALL_MODEL_DESCRIPTION` / `LARGE_MODEL_DESCRIPTION` in `.env` to override.
- **Fixed names:** set `SMALL_MODEL_NAME` / `LARGE_MODEL_NAME` in `.env` to pin a name, e.g. to keep `main` across swaps. Names must be lowercase letters, digits, `.` and `-`.
- **Retired aliases:** `small` and `large` still route (to the small slot and to `default`) until `LEGACY_ALIAS_SUNSET`, 2027-02-27 by default, with deprecation headers (see [Client Connection](02-client-connection.md#retired-names-small-and-large)). Run `./hub legacy-users` to see who still uses them. Nothing switches them off automatically; remove them from `scripts/render-config.sh` after that date.

## VRAM tuning

Memory utilization is set per-service in `.env`:

```
SMALL_GPU_MEM_UTIL=0.25   # E4B; the 12B needs more (see setup.sh) — leave room on GPU 0 for anything else there
LARGE_GPU_MEM_UTIL=0.65   # 26B MoE needs weights + KV + CUDA graphs
MAX_MODEL_LEN=32768       # per-request context window
```

Lower these if you need to share the GPU with other workloads (e.g. computer-vision training). Raise `MAX_MODEL_LEN` only after verifying the KV cache still fits.

## Optional: DecisiveLM

DecisiveLM (calibrated answers to typed questions, built on Gemma 4 E4B or 26B-A4B) runs as its own server beside the hub, and the hub routes `/decisivelm/v1/...` to it. Its bundle and pinned backbone download with `./hub pull-models` when `DECISIVELM_BUNDLE_REPO` is set. See [DecisiveLM](06-decisivelm.md) for setup, GPU headroom and the API.
