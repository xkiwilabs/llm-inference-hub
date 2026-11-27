# Inference hub: real model names (action needed by 27 Feb 2027)

The hub now lists its models by their real names instead of `small` and `large`:

- **`default`** — always the main model (today Gemma 4 26B MoE). Use this if you don't want to track names.
- **`gemma-4-26b-a4b`** — main model: coding, agents, reasoning, images.
- **`gemma-4-12b`** — text, images, **audio** and video.

See the list, with what each model is for: `GET http://<hub>:4200/v1/model/info` with your key.

**`small` and `large` keep working until 27 February 2027**, then stop. Please switch:

- Scripts: `large` → `default`; `small` → `gemma-4-12b`.
- Claude Code: set `ANTHROPIC_DEFAULT_OPUS_MODEL` and `ANTHROPIC_DEFAULT_SONNET_MODEL` to `gemma-4-26b-a4b`, and `ANTHROPIC_DEFAULT_HAIKU_MODEL` to `gemma-4-12b`.

Responses to the old names now carry a `Deprecation` header. The hub also speaks Google's Gemini SDK format now. Details: docs/02-client-connection.md.
