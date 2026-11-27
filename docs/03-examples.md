# Examples

How to connect to inference-hub from different languages, tools, and frameworks.

For all examples below, replace:
- `SERVER_IP` with the machine's IP address (or `localhost` if on the same machine)
- `YOUR_API_KEY` with your actual API key (from `./hub add-key`)

## Python

### Quick test

```bash
pip install openai
export INFERENCE_HUB_URL="http://SERVER_IP:4200/v1"
export INFERENCE_HUB_KEY="YOUR_API_KEY"
python examples/test_connection.py
```

This lists available models, sends a test message to `default`, and confirms the connection works. Set `INFERENCE_HUB_MODEL` to try another model by name.

### Anthropic and Gemini SDKs

```bash
pip install anthropic google-genai
export INFERENCE_HUB_ROOT="http://SERVER_IP:4200"   # hub root, no /v1
python examples/anthropic_sdk.py   # model list with descriptions, one message, one stream
python examples/gemini_sdk.py      # generate_content and generate_content_stream
```

### Interactive chat

```bash
python examples/chat_session.py
```

A multi-turn chat in your terminal. Maintains conversation history.

### Streaming

```bash
python examples/streaming.py
```

Watch tokens arrive in real time.

### Image input (vision)

```bash
python examples/multimodal.py --file path/to/photo.jpg
python examples/multimodal.py --file https://example.com/photo.jpg --prompt "What breed is this dog?"
python examples/multimodal.py --file diagram.png --model gemma-4-12b
```

Sends an image (local file or URL) alongside a text prompt. All Gemma 4 models accept images; without `--model` it uses `default`.

### Audio input

```bash
python examples/audio.py --file clip.wav
python examples/audio.py --file speech.mp3 --prompt "Translate this to French."
```

Audio requires Gemma 4 **12B**, **E4B** or **E2B**. The script picks the hub's audio-capable model for you: the first one whose description mentions audio, usually `gemma-4-12b` or `gemma-4-e4b`. The main model (`gemma-4-26b-a4b`, `default`) is text + image only and returns a 400 on audio. If the audio model itself returns "Invalid or unsupported audio file", see [Troubleshooting](05-troubleshooting.md#400-error-when-sending-audio).

### DecisiveLM (calibrated question answering)

```bash
python examples/decisivelm.py --text "My card was declined twice today."
python examples/decisivelm.py --image path/to/photo.jpg
python examples/decisivelm.py --list-bundles
```

Only if your hub has [DecisiveLM](06-decisivelm.md) connected. Asks a few example questions (a probability, a multiple choice and a score) and prints the calibrated answers. Uses only the standard library; same `INFERENCE_HUB_URL` / `INFERENCE_HUB_KEY` as the other examples.

### In your own code

```python
from openai import OpenAI

client = OpenAI(
    base_url="http://SERVER_IP:4200/v1",
    api_key="YOUR_API_KEY",
)

response = client.chat.completions.create(
    model="default",
    messages=[
        {"role": "system", "content": "You are a helpful assistant."},
        {"role": "user", "content": "Explain transformers in one paragraph."},
    ],
)
print(response.choices[0].message.content)
```

## curl

### Simple request

```bash
curl http://SERVER_IP:4200/v1/chat/completions \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer YOUR_API_KEY" \
  -d '{
    "model": "default",
    "messages": [{"role": "user", "content": "Hello!"}]
  }'
```

### List models (with what each is for)

```bash
curl http://SERVER_IP:4200/v1/model/info \
  -H "Authorization: Bearer YOUR_API_KEY" | jq '.data[] | {name: .model_name, about: .model_info.description}'
```

### Gemini format

```bash
curl "http://SERVER_IP:4200/v1beta/models/default:generateContent" \
  -H "Content-Type: application/json" \
  -H "x-goog-api-key: YOUR_API_KEY" \
  -d '{"contents": [{"role": "user", "parts": [{"text": "Hello!"}]}]}'
```

### Streaming

```bash
curl http://SERVER_IP:4200/v1/chat/completions \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer YOUR_API_KEY" \
  -d '{
    "model": "default",
    "stream": true,
    "messages": [{"role": "user", "content": "Hello!"}]
  }'
```

### DecisiveLM

```bash
curl http://SERVER_IP:4200/decisivelm/v1/systemone \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer YOUR_API_KEY" \
  -d '{
    "state": "My card was declined twice today.",
    "questions": {"angry": {"type": "noul", "instructions": "The customer is angry"}}
  }'
```

Returns `{"answers": {"angry": {"type": "noul", "noul": 0.53}}, ...}` — the probability the statement is true. See [DecisiveLM](06-decisivelm.md) for the request format.

## JavaScript / TypeScript

```bash
npm install openai
```

```typescript
import OpenAI from "openai";

const client = new OpenAI({
  baseURL: "http://SERVER_IP:4200/v1",
  apiKey: "YOUR_API_KEY",
});

const response = await client.chat.completions.create({
  model: "default",
  messages: [{ role: "user", content: "Hello!" }],
});
console.log(response.choices[0].message.content);
```

## Open WebUI

[Open WebUI](https://github.com/open-webui/open-webui) gives you a ChatGPT-like browser interface for your models.

```bash
docker run -d -p 3000:8080 \
  -e OPENAI_API_BASE_URL=http://HOST_IP:4200/v1 \
  -e OPENAI_API_KEY=YOUR_API_KEY \
  --add-host=host.docker.internal:host-gateway \
  --name open-webui \
  ghcr.io/open-webui/open-webui:main
```

Replace `HOST_IP` with the server's LAN IP (not `localhost` — the container needs to reach the host network). Then open `http://localhost:3000` in your browser and pick a model from the list (`gemma-4-26b-a4b` is the main one).

## Agent Frameworks

Inference-hub works as a private backend for AI agent frameworks. Both OpenAI and Anthropic API patterns are supported.

### OpenAI-compatible agents

Any framework using the OpenAI SDK:

```python
from openai import OpenAI

client = OpenAI(
    base_url="http://SERVER_IP:4200/v1",
    api_key="YOUR_API_KEY",
)

response = client.chat.completions.create(
    model="default",
    messages=[{"role": "user", "content": "Hello"}],
)
```

### Anthropic-compatible agents

Any framework using the Anthropic SDK:

```python
import anthropic

client = anthropic.Anthropic(
    base_url="http://SERVER_IP:4200",
    api_key="YOUR_API_KEY",
)

message = client.messages.create(
    model="default",
    max_tokens=1024,
    messages=[{"role": "user", "content": "Hello"}],
)
print(message.content[0].text)
```

### Environment variable pattern

Most frameworks accept endpoint configuration via environment variables:

```bash
# For OpenAI-compatible frameworks
export OPENAI_BASE_URL="http://SERVER_IP:4200/v1"
export OPENAI_API_KEY="YOUR_API_KEY"

# For Anthropic-compatible frameworks
export ANTHROPIC_BASE_URL="http://SERVER_IP:4200"
export ANTHROPIC_API_KEY="YOUR_API_KEY"
```

Both endpoints serve the same models. Use whichever matches your framework's SDK.

Don't use `http://SERVER_IP:4200/anthropic`: that LiteLLM route forwards to Anthropic's own API, not to the hub's models.

### Claude Code

Claude Code asks for Claude model names, so map them to the hub's models. Use the main model for the main work, and the second model for the quick background calls Claude Code makes with its "haiku" model:

```bash
export ANTHROPIC_BASE_URL="http://SERVER_IP:4200"
export ANTHROPIC_AUTH_TOKEN="YOUR_API_KEY"
export ANTHROPIC_DEFAULT_OPUS_MODEL=gemma-4-26b-a4b
export ANTHROPIC_DEFAULT_SONNET_MODEL=gemma-4-26b-a4b
export ANTHROPIC_DEFAULT_HAIKU_MODEL=gemma-4-e4b      # your hub's second model, from /v1/model/info
claude
```

Inside a session, `/model` switches between these. To let the agent itself choose a model per task, tell it the names and what each is for (from `/v1/model/info`), e.g. in your project's `CLAUDE.md`.

## Any OpenAI- or Anthropic-compatible tool

The pattern is always the same:

| Setting | OpenAI SDK | Anthropic SDK |
|---|---|---|
| Base URL / API Base | `http://SERVER_IP:4200/v1` | `http://SERVER_IP:4200` (no path) |
| API Key | `YOUR_API_KEY` | `YOUR_API_KEY` |
| Model name | `default` or a listed name | `default` or a listed name |

This includes LangChain, LlamaIndex, AutoGen, CrewAI, Semantic Kernel, Continue.dev, Cursor, Aider, and anything else with an OpenAI- or Anthropic-compatible mode.
