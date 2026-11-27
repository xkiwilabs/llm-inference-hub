# Client Connection

How to connect to inference-hub from any machine on your network.

## Connection details

| Setting | OpenAI SDK | Anthropic SDK | Google Gen AI SDK (Gemini format) |
|---|---|---|---|
| Base URL | `http://<server-ip>:4200/v1` | `http://<server-ip>:4200` (no path; the SDK adds `/v1/messages`) | `http://<server-ip>:4200` with `api_version="v1beta"` (no path) |
| API Key | Your key from `./hub add-key` | Same key | Same key (sent as `x-goog-api-key`; `Authorization: Bearer` also works) |
| Model | `default`, or a name from the model list | same | same |

- **Same machine:** use `localhost` instead of the IP
- **LAN:** use the server's local IP (e.g. `192.168.1.100`)
- **Remote via Tailscale:** use the server's Tailscale IP (e.g. `100.x.x.x`)

Two look-alike routes are **not** the hub's models: `/anthropic/*` forwards to Anthropic's real API, and `/gemini/*` forwards to Google's. Use the base URLs above.

## Which model to use

Each model is listed under its own name, taken from the model it runs, so check the list (next section) for what your hub serves. A default install on a 160GB+ machine runs:

| Name | What it is | Use it for |
|---|---|---|
| `default` | Always the hub's main model (today `gemma-4-26b-a4b`) | Anything, when you don't want to track model names. Safe to hard-code. |
| `gemma-4-26b-a4b` | Gemma 4 26B MoE (4B active): text + image, 256K context | Coding, agents, reasoning, vision |
| `gemma-4-12b` | Gemma 4 12B: text + image + **audio** + video, 256K context | Audio, quick multimodal tasks, a second opinion |

80–159GB machines run `gemma-4-26b-a4b` with `gemma-4-e4b` (Gemma 4 E4B: text + image + audio) as the second model. Machines under 80GB run only `gemma-4-e4b`, and `default` points to it. Admins can run other models, and the names follow.

## What models are available?

The model list, with a one-line description of each that agents can read to pick a model:

```bash
curl http://SERVER_IP:4200/v1/model/info \
  -H "Authorization: Bearer YOUR_API_KEY" | jq '.data[] | {name: .model_name, about: .model_info.description}'
```

Plain list of names (the OpenAI SDK's `client.models.list()` gives the same):

```bash
curl http://SERVER_IP:4200/v1/models -H "Authorization: Bearer YOUR_API_KEY"
```

`default` and the retired `small`/`large` don't appear in these lists, but they route. The Gemini SDK's `models.list()` isn't served; use one of the calls above.

## Testing your connection

```bash
curl http://SERVER_IP:4200/v1/chat/completions \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer YOUR_API_KEY" \
  -d '{"model": "default", "messages": [{"role": "user", "content": "Hello"}]}'
```

If you get a JSON response with a `choices` array, you're connected. Working examples for all three SDKs are in [`examples/`](../examples): `test_connection.py` (OpenAI), `anthropic_sdk.py`, `gemini_sdk.py`.

## Retired names: `small` and `large`

Until **27 February 2027**, `small` and `large` still work: `small` goes to the hub's second model (`gemma-4-12b` or `gemma-4-e4b`), `large` to the main one (same as `default`). After that date they stop working. Switch now:

| Was | Use |
|---|---|
| `large` | `default` (or `gemma-4-26b-a4b`) |
| `small` | the second model's name from the list, e.g. `gemma-4-12b` |

Responses to the old names carry three headers. The response body is never changed.

```
Deprecation: @1795737600
Sunset: Sat, 27 Feb 2027 00:00:00 GMT
X-Hub-Deprecation: model "small" is retired on 2027-02-27; use "gemma-4-12b"
```

They're added on the OpenAI (`/v1/chat/completions`) and Anthropic (`/v1/messages`) routes, streaming included. **The Gemini route carries no warning:** the gateway doesn't run its hooks there, so make sure Gemini-format code uses the new names. Admins can see who still uses the old names with `./hub legacy-users`.

## Automatic fallback to the second model

If the main model is unavailable (still loading, stalled, or in cooldown after repeated failures), requests for `default`, `large` or the main model's name are **served by the second model instead**.

This keeps the endpoint responsive rather than hanging or returning `429`. But it is quiet: you get a normal `200 OK`. To detect it, check the response headers:

```bash
curl -i http://SERVER_IP:4200/v1/chat/completions \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer YOUR_API_KEY" \
  -d '{"model": "default", "messages": [{"role": "user", "content": "Hello"}]}' \
  | grep -i 'x-litellm-model-group\|x-litellm-attempted-fallbacks'
```

| Header | Meaning |
|---|---|
| `x-litellm-attempted-fallbacks: 0` | Served by the model you asked for |
| `x-litellm-attempted-fallbacks: 1` | Fell back: a different model answered |
| `x-litellm-model-group` | After a fallback, the name of the model that answered (e.g. `gemma-4-12b`) |

**This matters if you are benchmarking, running evals, or comparing model quality.** A substituted model will corrupt your results with no error to alert you. Check the headers, or ask for the second model by name so there is no ambiguity about what answered. Coding agents also do noticeably worse on the smaller model, so if an agent session suddenly gets weaker, check for fallback.

For everyday chat, the fallback is what you want: a fast answer from the smaller model beats waiting on an unavailable one.

## DecisiveLM (if your hub has it)

Some hubs also serve [DecisiveLM](06-decisivelm.md), which returns calibrated probabilities for typed questions rather than chat replies. It is not a chat model, so it doesn't appear in `/v1/models`, and none of the chat SDKs can call it. Use plain HTTP with the same key:

| Setting | Value |
|---|---|
| Endpoint | `POST http://<server-ip>:4200/decisivelm/v1/systemone` |
| Bundles | `GET http://<server-ip>:4200/decisivelm/v1/models` |
| Headers | `Authorization: Bearer <your key>` and `Content-Type: application/json` |

There is no fallback on this route: if the DecisiveLM server is down you get an error, never a different model's answer.

## Compatibility

Inference-hub speaks the OpenAI, Anthropic and Gemini APIs. Any tool with a "custom OpenAI endpoint", "OpenAI-compatible", Anthropic base-URL or Gemini base-URL option works. This includes:

- Python (OpenAI SDK, Anthropic SDK, Google Gen AI SDK, LangChain, LlamaIndex, AutoGen, CrewAI)
- JavaScript/TypeScript (OpenAI SDK, Anthropic SDK)
- Rust, Go, Java (any OpenAI client library)
- Open WebUI, LibreChat (browser-based chat UIs)
- Claude Code, Cursor, Continue.dev, Aider (AI coding tools)
- Anything else that can hit an OpenAI-, Anthropic- or Gemini-compatible REST API

See [Examples](03-examples.md) for specific setup instructions for each.
