# inference-hub

A reproducible LLM inference stack built on vLLM + LiteLLM, designed for multi-GPU Ubuntu workstations. Serves multiple models simultaneously over one API that speaks the OpenAI, Anthropic and Gemini formats.

Ships with **Google Gemma 4** by default: the 26B MoE as the main model, plus Gemma 4 12B (text + image + audio + video) on 160GB+ machines or Gemma 4 E4B on smaller ones.

## What you get

- **Multiple models running at once**, each under its own name — default: `gemma-4-26b-a4b` (main) + `gemma-4-12b`
- **Multimodal by default** — text + image on both models, plus audio (and video) on the 12B or E4B
- **Tool calling** pre-wired with Gemma 4's native tool-call format
- **Parallel request handling** via vLLM's continuous batching
- **One unified API endpoint** for the whole team (`http://<machine>:4200/v1`)
- **OpenAI-compatible** — works with any tool that speaks the OpenAI API
- **Anthropic-compatible** — also works with tools that speak the Anthropic Messages API (Claude Code, etc.)
- **Gemini-compatible** — Google's Gen AI SDK works too (`generateContent`)
- **One command to start** on any workstation
- **Optional [DecisiveLM](docs/06-decisivelm.md)** — calibrated probabilities for typed questions about text, images and audio, behind the same API keys

## Quick start

```bash
git clone <repo-url>
cd inference-hub
./hub setup                    # installs everything, detects GPUs
# edit .env to add your HF_TOKEN
./hub pull-models              # download models
./hub start                    # start the stack
./hub status                   # verify everything is healthy
```

Setup auto-detects your hardware and configures everything. The only manual step is adding your [HuggingFace token](https://huggingface.co/settings/tokens).

## Connect to the API

```
OpenAI endpoint:    http://<machine-ip>:4200/v1
Anthropic endpoint: http://<machine-ip>:4200        (no path; the SDK adds /v1/messages)
Gemini endpoint:    http://<machine-ip>:4200        (api_version "v1beta"; not /gemini)
API Key:            your API key (create with `./hub add-key`)
Model:              "default", or a name from the model list, e.g. "gemma-4-26b-a4b", "gemma-4-12b"
```

List the models and what each is for with `GET /v1/model/info`. Works with any OpenAI-, Anthropic- or Gemini-compatible client — Python, JavaScript, curl, Open WebUI, LangChain, Cursor, Claude Code, etc.

> **`small` and `large` are retired.** They still work until **27 Feb 2027**, with a deprecation warning header; switch to `default` or a real model name. See [Client Connection](docs/02-client-connection.md#retired-names-small-and-large).

## Documentation

| Doc | Description |
|---|---|
| [Server Setup](docs/01-server-setup.md) | Full walkthrough for setting up a new workstation |
| [Client Connection](docs/02-client-connection.md) | How to connect from any machine or tool |
| [Examples](docs/03-examples.md) | Python scripts, curl, JavaScript, Open WebUI, Agent Frameworks |
| [Managing Models](docs/04-managing-models.md) | Swapping models, adding/removing the second model |
| [Troubleshooting](docs/05-troubleshooting.md) | Common issues and fixes |
| [DecisiveLM](docs/06-decisivelm.md) | Optional: download, run and call DecisiveLM through the hub |

## Hub commands

| Command | What it does |
|---|---|
| `./hub setup` | Install prerequisites, detect hardware |
| `./hub start` | Start all services |
| `./hub stop` | Stop all services |
| `./hub restart` | Stop + start |
| `./hub status` | Container state, GPU usage, health checks |
| `./hub pull-models` | Download models to local cache |
| `./hub set-model small <model>` | Switch the model in the small slot (GPU 0) |
| `./hub set-model large <model>` | Switch the main model in the large slot |
| `./hub set-model large --clear` | Disable the large slot (`default` then goes to the small slot) |
| `./hub add-key <name>` | Create a named API key |
| `./hub list-keys` | List all API keys and usage |
| `./hub show-key <name>` | Rotate a key and print the new token (old token is revoked) |
| `./hub delete-key <name>` | Revoke an API key |
| `./hub usage [name]` | Show spend/token usage summary |
| `./hub legacy-users` | Show which keys still call the retired names `small`/`large` |
| `./hub metrics` | Show live model and request metrics |
| `./hub logs [service]` | Tail logs (`vllm-small`, `vllm-large`, `litellm`, `postgres`) |

## Default models

| Name clients use | Slot | Model | Size | Modalities |
|---|---|---|---|---|
| `gemma-4-26b-a4b` (also `default`) | large | `google/gemma-4-26B-A4B-it` | 26B MoE, 4B active | text + image |
| `gemma-4-12b` (160GB+ machines) | small | `google/gemma-4-12B-it` | 12B dense | text + image + **audio** + video |
| `gemma-4-e4b` (smaller machines) | small | `google/gemma-4-E4B-it` | ~8B params (4.5B effective) | text + image + **audio** |

All support tool calling via Gemma 4's native parser. Names come from the model ID, so swapping a model with `./hub set-model small|large <hf-model-id>` changes what clients see — see [Managing Models](docs/04-managing-models.md).

## Optional: DecisiveLM

[DecisiveLM](https://github.com/xkiwilabs/decisive-lm) answers typed questions ("is this customer angry?", "which category is this photo?") with calibrated probabilities instead of generated text. It is a Gemma 4 model plus a small adapter, published on HuggingFace in two sizes, [`xkiwilabs/decisivelm-e4b-general`](https://huggingface.co/xkiwilabs/decisivelm-e4b-general) (~16 GB GPU) and [`xkiwilabs/decisivelm-26b-a4b-general`](https://huggingface.co/xkiwilabs/decisivelm-26b-a4b-general) (~70 GB GPU), and runs as its own server beside the hub.

```bash
# in .env
DECISIVELM_BUNDLE_REPO=xkiwilabs/decisivelm-e4b-general   # ./hub pull-models downloads it
DECISIVELM_URL=http://host.docker.internal:8003           # route /decisivelm/v1/... to the server
```

Then call `POST http://<machine-ip>:4200/decisivelm/v1/systemone` with your usual hub API key. Full setup in [docs/06-decisivelm.md](docs/06-decisivelm.md).

## Hardware reference

| Hardware | VRAM | Config |
|---|---|---|
| RTX 4090 | 24GB | `gemma-4-e4b` only |
| RTX 5090 | 32GB | `gemma-4-e4b` only |
| RTX Pro 6000 x2 | 192GB | `gemma-4-26b-a4b` (main) + `gemma-4-12b` |

Setup auto-detects your hardware and configures `.env` accordingly.
