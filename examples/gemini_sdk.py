#!/usr/bin/env python3
"""
Call inference-hub with Google's Gen AI SDK (Gemini format): one request, one streamed request.

Usage:
    pip install google-genai
    python gemini_sdk.py

Set these environment variables before running:
    export INFERENCE_HUB_ROOT="http://192.168.1.100:4200"   # hub root — NOT /gemini (that forwards to Google)
    export INFERENCE_HUB_KEY="your-api-key"
    export INFERENCE_HUB_MODEL="default"                    # optional; any name from the model list

Notes:
    - The hub serves generateContent and streamGenerateContent, not models.list(); see the model list with
      GET /v1/model/info (examples/test_connection.py prints it).
    - Retired names (small/large) work here too, but this route carries no deprecation warning header.
"""

import os
import sys

try:
    from google import genai
    from google.genai import types
except ImportError:
    print("Install the Google Gen AI SDK first:  pip install google-genai")
    sys.exit(1)

ROOT = os.environ.get("INFERENCE_HUB_ROOT", "http://localhost:4200")
API_KEY = os.environ.get("INFERENCE_HUB_KEY", "YOUR_KEY_HERE")
MODEL = os.environ.get("INFERENCE_HUB_MODEL", "default")

# api_version="v1beta" matters: newer SDKs default to /v1/models/..., which the hub doesn't serve.
client = genai.Client(api_key=API_KEY, http_options=types.HttpOptions(base_url=ROOT, api_version="v1beta"))

print(f"Request to '{MODEL}' at {ROOT}...")
response = client.models.generate_content(
    model=MODEL,
    contents="What is 2+2? Reply in one sentence.",
    config=types.GenerateContentConfig(max_output_tokens=100),
)
print(f"Response: {response.text}")

print(f"\nStreaming from '{MODEL}': ", end="", flush=True)
for chunk in client.models.generate_content_stream(
    model=MODEL,
    contents="Name three primary colours, comma separated.",
    config=types.GenerateContentConfig(max_output_tokens=100),
):
    print(chunk.text or "", end="", flush=True)
print()
