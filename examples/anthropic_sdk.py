#!/usr/bin/env python3
"""
Call inference-hub with the Anthropic SDK (Messages API): list models, one message, one streamed message.

Usage:
    pip install anthropic
    python anthropic_sdk.py

Set these environment variables before running:
    export INFERENCE_HUB_ROOT="http://192.168.1.100:4200"   # hub root, no /v1 — the SDK adds /v1/messages
    export INFERENCE_HUB_KEY="your-api-key"
    export INFERENCE_HUB_MODEL="default"                    # optional; any name from the model list
"""

import os
import sys

try:
    import anthropic
except ImportError:
    print("Install the Anthropic SDK first:  pip install anthropic")
    sys.exit(1)

ROOT = os.environ.get("INFERENCE_HUB_ROOT", "http://localhost:4200")
API_KEY = os.environ.get("INFERENCE_HUB_KEY", "YOUR_KEY_HERE")
MODEL = os.environ.get("INFERENCE_HUB_MODEL", "default")

client = anthropic.Anthropic(base_url=ROOT, api_key=API_KEY)

# 1. Models (the Anthropic SDK's models.list() isn't served by the hub; use the OpenAI-style list)
import json  # noqa: E402
import urllib.request  # noqa: E402

req = urllib.request.Request(f"{ROOT}/v1/model/info", headers={"Authorization": f"Bearer {API_KEY}"})
with urllib.request.urlopen(req, timeout=10) as resp:
    for m in json.load(resp)["data"]:
        print(f"  {m['model_name']:<20} {m['model_info'].get('description', '')}")

# 2. One message — the raw response carries fallback and deprecation headers
print(f"\nMessage to '{MODEL}'...")
raw = client.messages.with_raw_response.create(
    model=MODEL,
    max_tokens=100,
    messages=[{"role": "user", "content": "What is 2+2? Reply in one sentence."}],
)
message = raw.parse()
print(f"Response: {''.join(b.text for b in message.content if b.type == 'text')}")
if raw.headers.get("x-litellm-attempted-fallbacks", "0") != "0":
    print(f"Note: answered by fallback model {raw.headers.get('x-litellm-model-group')}")
if raw.headers.get("x-hub-deprecation"):
    print(f"Warning: {raw.headers['x-hub-deprecation']}")

# 3. Streaming
print(f"\nStreaming from '{MODEL}': ", end="", flush=True)
with client.messages.stream(
    model=MODEL,
    max_tokens=100,
    messages=[{"role": "user", "content": "Name three primary colours, comma separated."}],
) as stream:
    for text in stream.text_stream:
        print(text, end="", flush=True)
print()
