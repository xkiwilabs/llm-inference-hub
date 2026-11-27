#!/usr/bin/env python3
"""
Send an audio clip to the model and print its response.

Usage:
    pip install openai
    python audio.py --file clip.wav
    python audio.py --file speech.mp3 --prompt "Translate this to French."

Set these environment variables before running:
    export INFERENCE_HUB_URL="http://192.168.1.100:4200/v1"
    export INFERENCE_HUB_KEY="your-api-key"

Audio support (Gemma 4):
    - 12B / E4B / E2B: text + image + audio  (use these)
    - 26B MoE / 31B dense: text + image only (will return 400 on audio)

Without --model (or INFERENCE_HUB_AUDIO_MODEL), the first hub model whose description mentions
audio is used — on a default hub that's gemma-4-12b (or gemma-4-e4b). See them with:
    curl -H "Authorization: Bearer $INFERENCE_HUB_KEY" "$INFERENCE_HUB_URL/model/info"
"""

import argparse
import base64
import json
import os
import urllib.request
import sys
from pathlib import Path

try:
    from openai import BadRequestError, OpenAI
except ImportError:
    print("Install the OpenAI SDK first:  pip install openai")
    sys.exit(1)

AUDIO_EXTS = {".wav", ".mp3", ".flac", ".ogg", ".m4a"}


def build_audio_block(file_path: str) -> dict:
    ext = Path(file_path).suffix.lower()
    if ext not in AUDIO_EXTS:
        sys.exit(f"Unsupported audio extension '{ext}'. Supported: {sorted(AUDIO_EXTS)}")
    data = base64.b64encode(Path(file_path).read_bytes()).decode()
    return {"type": "input_audio", "input_audio": {"data": data, "format": ext.lstrip(".")}}


def find_audio_model(base_url: str, api_key: str):
    """First model whose /v1/model/info description mentions audio (hidden aliases aren't listed)."""
    req = urllib.request.Request(f"{base_url.rstrip('/')}/model/info", headers={"Authorization": f"Bearer {api_key}"})
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            models = json.load(resp).get("data", [])
    except OSError as err:
        sys.exit(f"Could not list models at {base_url}: {err}")
    for m in models:
        if "audio" in ((m.get("model_info") or {}).get("description") or "").lower():
            return m["model_name"]
    sys.exit("No model on this hub lists audio support. Pass --model explicitly.")


def main() -> None:
    parser = argparse.ArgumentParser(description="Send an audio clip to the inference hub.")
    parser.add_argument("--file", required=True, help="Path to a local audio file (wav, mp3, flac, ogg, m4a).")
    parser.add_argument("--prompt", default="Transcribe this audio.", help="Prompt to send alongside the audio.")
    parser.add_argument("--model", default=os.environ.get("INFERENCE_HUB_AUDIO_MODEL"),
                        help="Model to call (default: the first hub model that lists audio support).")
    args = parser.parse_args()

    audio_block = build_audio_block(args.file)

    messages = [{"role": "user", "content": [
        {"type": "text", "text": args.prompt},
        audio_block,
    ]}]

    base_url = os.environ.get("INFERENCE_HUB_URL", "http://localhost:4200/v1")
    api_key = os.environ.get("INFERENCE_HUB_KEY", "YOUR_KEY_HERE")
    client = OpenAI(base_url=base_url, api_key=api_key)
    if not args.model:
        args.model = find_audio_model(base_url, api_key)

    print(f"Sending audio to '{args.model}' at {base_url}\n")
    try:
        response = client.chat.completions.create(model=args.model, messages=messages)
    except BadRequestError as err:
        print(f"Server rejected the request (400): {err.message}")
        if "invalid or unsupported audio file" in err.message.lower():
            print("The server can't decode audio — its vLLM image is missing the audio extras.")
            print("Ask the hub admin to rebuild vllm-small (see docs/05-troubleshooting.md).")
        else:
            print("Audio requires Gemma 4 12B, E4B or E2B; the 26B MoE and 31B are text+image only.")
            print("Leave out --model to pick the hub's audio-capable model automatically.")
        sys.exit(1)

    print(response.choices[0].message.content)


if __name__ == "__main__":
    main()
