# Inference hub: real model names (action needed by 27 Feb 2027)

The hub now lists its models by their real names instead of `small` and `large`:

- **`default`** — always the main model (today Gemma 4 26B MoE, `gemma-4-26b-a4b`). Use this if you don't want to track names.
- **The second model** — the hub's audio-capable model, e.g. `gemma-4-e4b` (or `gemma-4-12b` once upgraded).

See the current list, with what each model is for: `GET http://<hub>:4200/v1/model/info` with your key.

**`small` and `large` keep working until 27 February 2027**, then stop. Please switch:

- Scripts: `large` → `default`; `small` → the second model's name from the list.
- Claude Code: set `ANTHROPIC_DEFAULT_OPUS_MODEL` and `ANTHROPIC_DEFAULT_SONNET_MODEL` to `gemma-4-26b-a4b`, and `ANTHROPIC_DEFAULT_HAIKU_MODEL` to the second model's name.

Responses to the old names now carry a `Deprecation` header. The hub also speaks Google's Gemini SDK format. Details: https://github.com/xkiwilabs/llm-inference-hub/blob/master/docs/02-client-connection.md
