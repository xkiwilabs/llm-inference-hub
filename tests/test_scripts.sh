#!/usr/bin/env bash
# Offline tests for the admin scripts' failure paths, against a throwaway copy of the hub with fake docker/hf.
# Run: bash tests/test_scripts.sh   (the python-3.10 check uses the python:3.10-slim docker image)
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FAILS=0
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1${2:+ — $2}"; FAILS=$((FAILS + 1)); }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

# A copy of the hub (scripts + template) and fake docker/hf that only log their arguments.
setup_hub() {
    rm -rf "$T/hub" "$T/bin" "$T/calls"
    mkdir -p "$T/hub/litellm" "$T/bin"
    cp -r "$REPO/scripts" "$T/hub/"
    cp "$REPO/hub" "$T/hub/"
    cp "$REPO/litellm/config.template.yaml" "$T/hub/litellm/"
    printf '#!/bin/sh\necho "docker $*" >> "%s/calls"\n' "$T" > "$T/bin/docker"
    printf '#!/bin/sh\necho "hf $*" >> "%s/calls"\n' "$T" > "$T/bin/hf"
    chmod +x "$T/bin/docker" "$T/bin/hf"
    touch "$T/calls"
    # hub settings file for the copy
    printf '%s\n' "$@" > "$T/hub/.env"
}
run_hub() { env -i PATH="$T/bin:$PATH" HOME="$HOME" bash "$T/hub/hub" "$@" > "$T/out" 2>&1; }

# 1. restart with a config that can't render must not stop the running hub
setup_hub SMALL_MODEL=google/gemma-4-E4B-it LARGE_MODEL=google/gemma-4-26B-A4B-it 'LARGE_MODEL_NAME=Main'
run_hub restart; rc=$?
if [[ $rc -ne 0 ]] && ! grep -q 'compose.* down' "$T/calls"; then
    pass "restart with bad name exits without compose down"
else
    fail "restart with bad name exits without compose down" "rc=$rc calls: $(tr '\n' ';' < "$T/calls")"
fi

# 2. set-model to a model whose name would clash must not touch the settings file or download anything
setup_hub SMALL_MODEL=google/gemma-4-12B-it LARGE_MODEL=google/gemma-4-26B-A4B-it
cp "$T/hub/.env" "$T/env.before"
run_hub set-model large google/gemma-4-12B-it; rc=$?
if [[ $rc -ne 0 ]] && cmp -s "$T/hub/.env" "$T/env.before" && ! grep -q '^hf ' "$T/calls"; then
    pass "set-model with clashing name leaves settings and cache alone"
else
    fail "set-model with clashing name leaves settings and cache alone" "rc=$rc out: $(tail -2 "$T/out" | tr '\n' ' ')"
fi

# 2b. set-model with an invalid override for the new model is rejected the same way
setup_hub SMALL_MODEL=google/gemma-4-E4B-it LARGE_MODEL=google/gemma-4-26B-A4B-it 'SMALL_MODEL_NAME="Bad Name"'
cp "$T/hub/.env" "$T/env.before"
run_hub set-model small google/gemma-4-12B-it; rc=$?
if [[ $rc -ne 0 ]] && cmp -s "$T/hub/.env" "$T/env.before" && ! grep -q '^hf ' "$T/calls"; then
    pass "set-model with invalid name override leaves settings and cache alone"
else
    fail "set-model with invalid name override leaves settings and cache alone" "rc=$rc"
fi

# 2c. a valid set-model still updates the settings and downloads
setup_hub SMALL_MODEL=google/gemma-4-E4B-it LARGE_MODEL=google/gemma-4-26B-A4B-it
run_hub set-model small google/gemma-4-12B-it; rc=$?
if [[ $rc -eq 0 ]] && grep -q '^SMALL_MODEL=google/gemma-4-12B-it$' "$T/hub/.env" && grep -q '^hf download google/gemma-4-12B-it' "$T/calls"; then
    pass "valid set-model updates settings and downloads"
else
    fail "valid set-model updates settings and downloads" "rc=$rc out: $(tail -3 "$T/out" | tr '\n' ' ')"
fi

# 3. the legacy-users formatter runs on Python 3.10 (Ubuntu 22.04's default)
snippet="$(awk '/^    legacy\)/{f=1} f && /python3 -c .$/{p=1; next} p && /^.$/{exit} p' "$REPO/scripts/keys.sh")"
if [[ -z "$snippet" ]]; then
    fail "legacy-users formatter found in keys.sh"
elif printf 'alice\tsmall\t3\t2026-11-27T01:02:03\n' | docker run --rm -i python:3.10-slim python -c "$snippet" > "$T/py310" 2>&1 \
     && grep -q '^alice ' "$T/py310"; then
    pass "legacy-users formatter runs on python 3.10"
else
    fail "legacy-users formatter runs on python 3.10" "$(tail -2 "$T/py310" | tr '\n' ' ')"
fi

if [[ $FAILS -eq 0 ]]; then echo "all script tests passed"; else echo "$FAILS script test(s) failed"; exit 1; fi
