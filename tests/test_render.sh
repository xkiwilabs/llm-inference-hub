#!/usr/bin/env bash
# Offline tests for scripts/render-config.sh: renders configs into temp dirs and checks them.
# Run: bash tests/test_render.sh
set -uo pipefail

HUB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export HUB_DIR
FAILS=0

# render <case-dir> [VAR=value ...]  — renders in a clean subshell with only the given variables set.
render() {
    local dir="$1"; shift
    env -i PATH="$PATH" HOME="$HOME" HUB_DIR="$HUB_DIR" "$@" bash -c \
        'source "$HUB_DIR/scripts/render-config.sh" && render_litellm_config "$0/config.yaml"' "$dir"
}

# check <case-name> <case-dir> <python assertions using cfg, legacy, names, aliases>
check() {
    local name="$1" dir="$2" code="$3"
    if python3 - "$dir" <<EOF
import json, os, sys, yaml
d = sys.argv[1]
cfg = yaml.safe_load(open(os.path.join(d, "config.yaml")))
lp = os.path.join(d, "legacy-aliases.json")
legacy = json.load(open(lp)) if os.path.exists(lp) else None
names = [m["model_name"] for m in cfg["model_list"]]
aliases = (cfg.get("router_settings") or {}).get("model_group_alias") or {}
ls = cfg.get("litellm_settings") or {}
def desc(n):
    return next(m["model_info"]["description"] for m in cfg["model_list"] if m["model_name"] == n)
$code
EOF
    then echo "PASS $name"; else echo "FAIL $name"; FAILS=$((FAILS + 1)); fi
}

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

# --- both slots ---
mkdir -p "$T/both"
render "$T/both" SMALL_MODEL=google/gemma-4-12B-it LARGE_MODEL=google/gemma-4-26B-A4B-it >/dev/null
check both "$T/both" '
assert names == ["gemma-4-12b", "gemma-4-26b-a4b"], names
bases = [m["litellm_params"]["api_base"] for m in cfg["model_list"]]
assert bases == ["http://vllm-small:8001/v1", "http://vllm-large:8002/v1"], bases
assert cfg["model_list"][0]["litellm_params"]["model"] == "hosted_vllm/google/gemma-4-12B-it"
assert {k: v["model"] for k, v in aliases.items()} == {"default": "gemma-4-26b-a4b", "large": "gemma-4-26b-a4b", "small": "gemma-4-12b"}, aliases
assert all(v.get("hidden") is True for v in aliases.values()), aliases
fb = ls["fallbacks"]
assert fb == [{"gemma-4-26b-a4b": ["gemma-4-12b"]}, {"default": ["gemma-4-12b"]}, {"large": ["gemma-4-12b"]}], fb
assert desc("gemma-4-26b-a4b").startswith("Main model. Gemma 4 26B MoE"), desc("gemma-4-26b-a4b")
assert desc("gemma-4-26b-a4b").endswith("(default)"), desc("gemma-4-26b-a4b")
assert "audio" in desc("gemma-4-12b") and not desc("gemma-4-12b").endswith("(default)")
assert legacy == {"sunset": "2027-02-27", "aliases": {"small": "gemma-4-12b", "large": "gemma-4-26b-a4b"}}, legacy
assert ls["callbacks"] == "hub_hooks.proxy_handler_instance", ls.get("callbacks")
assert cfg["general_settings"]["master_key"] == "os.environ/LITELLM_MASTER_KEY"
assert "pass_through_endpoints" not in cfg["general_settings"]
'

# --- descriptions state the context actually served (MAX_MODEL_LEN), not the model's maximum ---
mkdir -p "$T/ctx"
render "$T/ctx" SMALL_MODEL=google/gemma-4-12B-it LARGE_MODEL=google/gemma-4-26B-A4B-it MAX_MODEL_LEN=131072 >/dev/null
check served-context "$T/ctx" '
assert "128K context" in desc("gemma-4-26b-a4b") and "256K" not in desc("gemma-4-26b-a4b"), desc("gemma-4-26b-a4b")
assert "128K context" in desc("gemma-4-12b"), desc("gemma-4-12b")
'
check default-context "$T/both" '
assert "32K context" in desc("gemma-4-26b-a4b"), desc("gemma-4-26b-a4b")
'

# --- small only ---
mkdir -p "$T/small"
render "$T/small" SMALL_MODEL=google/gemma-4-12B-it LARGE_MODEL= >/dev/null
check small-only "$T/small" '
assert names == ["gemma-4-12b"], names
assert {k: v["model"] for k, v in aliases.items()} == {"default": "gemma-4-12b", "large": "gemma-4-12b", "small": "gemma-4-12b"}, aliases
assert "fallbacks" not in ls, ls
assert desc("gemma-4-12b").endswith("(default)")
assert legacy["aliases"] == {"small": "gemma-4-12b", "large": "gemma-4-12b"}, legacy
'

# --- overrides ---
mkdir -p "$T/override"
render "$T/override" SMALL_MODEL=google/gemma-4-E4B-it LARGE_MODEL=google/gemma-4-26B-A4B-it \
    LARGE_MODEL_NAME=main-model SMALL_MODEL_DESCRIPTION="Custom text" LEGACY_ALIAS_SUNSET=2027-03-31 >/dev/null
check override "$T/override" '
assert names == ["gemma-4-e4b", "main-model"], names
assert aliases["default"]["model"] == "main-model"
assert desc("gemma-4-e4b") == "Custom text", desc("gemma-4-e4b")
assert legacy == {"sunset": "2027-03-31", "aliases": {"small": "gemma-4-e4b", "large": "main-model"}}, legacy
'

# --- odd model ids ---
mkdir -p "$T/odd"
render "$T/odd" SMALL_MODEL=org/Model_v2 LARGE_MODEL=nvidia/Gemma-4-31B-IT-NVFP4 >/dev/null
check odd-id "$T/odd" '
assert names == ["model-v2", "gemma-4-31b-it-nvfp4"], names
assert desc("model-v2") == "org/Model_v2 served by vLLM, 32K context", desc("model-v2")
'

# --- invalid override fails, naming the variable ---
mkdir -p "$T/bad"
if out=$(render "$T/bad" SMALL_MODEL=google/gemma-4-12B-it SMALL_MODEL_NAME="Bad Name" 2>&1); then
    echo "FAIL bad-name (render succeeded)"; FAILS=$((FAILS + 1))
elif [[ "$out" != *SMALL_MODEL_NAME* || -e "$T/bad/config.yaml" ]]; then
    echo "FAIL bad-name (message: $out)"; FAILS=$((FAILS + 1))
else
    echo "PASS bad-name"
fi

# --- duplicate names fail, nothing written ---
mkdir -p "$T/dup"
if out=$(render "$T/dup" SMALL_MODEL=google/gemma-4-12B-it LARGE_MODEL=google/gemma-4-12B-it 2>&1); then
    echo "FAIL duplicate (render succeeded)"; FAILS=$((FAILS + 1))
elif [[ -e "$T/dup/config.yaml" || -e "$T/dup/legacy-aliases.json" ]]; then
    echo "FAIL duplicate (files written)"; FAILS=$((FAILS + 1))
else
    echo "PASS duplicate"
fi

# --- DecisiveLM pass-through still rendered ---
mkdir -p "$T/dlm"
render "$T/dlm" SMALL_MODEL=google/gemma-4-12B-it LARGE_MODEL=google/gemma-4-26B-A4B-it \
    DECISIVELM_URL=http://host.docker.internal:8003/ >/dev/null
check decisivelm "$T/dlm" '
pt = cfg["general_settings"]["pass_through_endpoints"]
assert [(p["path"], p["target"]) for p in pt] == [
    ("/decisivelm/v1/systemone", "http://host.docker.internal:8003/v1/systemone"),
    ("/decisivelm/v1/models", "http://host.docker.internal:8003/v1/models")], pt
'

if [[ $FAILS -eq 0 ]]; then echo "all render tests passed"; else echo "$FAILS render test(s) failed"; exit 1; fi
