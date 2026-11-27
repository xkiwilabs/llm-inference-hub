# Server Setup

How to set up inference-hub on a fresh Ubuntu workstation with NVIDIA GPUs.

## Prerequisites

- Ubuntu (22.04 or later)
- One or more NVIDIA GPUs
- Internet access (for downloading packages and models)
- A [HuggingFace account](https://huggingface.co/settings/tokens) with an access token

Everything else is installed automatically by `./hub setup`.

## Step-by-step

### 1. Clone the repo

```bash
git clone <your-repo-url>
cd inference-hub
```

### 2. Run setup

```bash
./hub setup
```

This does everything automatically (requires `sudo`):

- Installs NVIDIA GPU drivers (if missing)
- Installs Docker from the official apt repo (not snap)
- Installs NVIDIA Container Toolkit so Docker can see your GPUs
- Installs HuggingFace CLI (`hf`) for downloading models
- Detects your GPU hardware (count, VRAM, CUDA version)
- Picks the right vLLM Docker image for your NVIDIA driver
- Chooses appropriate models for your VRAM
- Creates your `.env` config file with everything pre-filled

If something is already installed, it skips it. Safe to run multiple times.

**Important:** If Docker was just installed, you may need to log out and back in (or run `newgrp docker`) before continuing.

### 3. Set your HuggingFace token

The only thing setup can't generate. Get a token from https://huggingface.co/settings/tokens, then:

```bash
sed -i 's/^HF_TOKEN=.*/HF_TOKEN=hf_your_token_here/' .env
```

### 4. Download models

```bash
./hub pull-models
```

Downloads the models to `~/.cache/huggingface`. This way containers start fast instead of downloading on first boot.

### 5. Start the stack

```bash
./hub start
```

Starts the vLLM inference engine(s) and the LiteLLM gateway. Model loading takes 1-2 minutes.

On the first start, `vllm-small` is built locally from `vllm/Dockerfile`: the stock vLLM image plus the audio decoding libraries it ships without (needed for audio input on Gemma 4 E2B/E4B/12B). That adds a minute or so to the first start. Later starts reuse the cached build.

### 6. Verify

```bash
./hub status
```

Wait until all services show healthy. You should see:

```
=== Container Status ===
NAME                             STATUS                   PORTS
llm-inference-hub-litellm-1      Up 30 seconds            0.0.0.0:4200->4000/tcp
llm-inference-hub-vllm-small-1   Up 2 minutes (healthy)   127.0.0.1:8001->8001/tcp

=== GPU Utilization ===
  GPU 0 (NVIDIA GeForce RTX 4090): 4% util, 22118/24564 MiB

=== Model Health Checks ===
  vllm-small: healthy
  litellm: healthy
```

### 7. Create API keys

Create keys for your team:

```bash
./hub add-key alice
./hub add-key bob
```

Share the printed keys with your team. Keys are stored in the database and tracked per-user.

Manage keys anytime:

```bash
./hub list-keys          # see all keys and usage
./hub delete-key alice   # revoke a key
./hub usage              # see spend summary
```

## What setup auto-detects

| GPUs | VRAM | Models configured | Tensor parallel |
|---|---|---|---|
| 1 GPU, < 30GB | e.g. RTX 4090 | Small only (Gemma 4 E4B) | 1 |
| 1 GPU, 30-79GB | e.g. RTX 5090 | Small only (Gemma 4 E4B) | 1 |
| Any, 80-159GB | e.g. 1x 96GB, 2x 48GB | Gemma 4 E4B + 26B MoE (conservative memory) | GPU count |
| Any, 160GB+ | e.g. 2x RTX Pro 6000 | Gemma 4 12B + 26B MoE | GPU count |

The default stack is **Google Gemma 4**:
- large slot = `google/gemma-4-26B-A4B-it` — text + image, 26B MoE (4B active); clients call it `gemma-4-26b-a4b` or `default`
- small slot = `google/gemma-4-12B-it` on 160GB+ (text + image + audio + video), else `google/gemma-4-E4B-it` (text + image + audio); clients call it `gemma-4-12b` / `gemma-4-e4b`

See [Managing Models](04-managing-models.md) to swap in other Gemma variants or non-Gemma models.

## Overriding defaults

Edit `.env` directly, or use `./hub set-model`:

```bash
# Change a model
./hub set-model small google/gemma-4-E4B-it

# Change the port
sed -i 's/^LITELLM_PORT=.*/LITELLM_PORT=8080/' .env
./hub restart
```

See [Managing Models](04-managing-models.md) for more.
