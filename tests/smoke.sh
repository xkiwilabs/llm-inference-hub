#!/usr/bin/env bash
# Smoke test of a hub gateway across the OpenAI, Anthropic and Gemini formats.
#   bash tests/smoke.sh <base-url> <key-file> [--small-only]
# Checks: /v1/models lists only real names; every real name, default, small and large answers on every route
# (streaming and not); small/large responses carry the deprecation headers on the OpenAI and Anthropic routes and
# nothing else does; descriptions are readable. Set SMOKE_SUNSET if the hub uses a non-default sunset date.
set -uo pipefail

BASE="${1:?usage: smoke.sh <base-url> <key-file> [--small-only]}"
KEY="$(cat "${2:?key file}")"
SMALL_ONLY="${3:-}"
SUNSET="${SMOKE_SUNSET:-2027-02-27}"
SUNSET_HTTP="$(date -u -d "$SUNSET" '+%a, %d %b %Y 00:00:00 GMT')"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
FAILS=0; N=0

pass() { N=$((N + 1)); echo "PASS $1"; }
fail() { N=$((N + 1)); FAILS=$((FAILS + 1)); echo "FAIL $1${2:+ — $2}"; }

# Header lookup (case-insensitive) in a curl -D dump.
header() { grep -i "^$2:" "$1" | head -1 | cut -d: -f2- | sed 's/^ //' | tr -d '\r'; }

# --- model list and descriptions ---
curl -sf "$BASE/v1/model/info" -H "Authorization: Bearer $KEY" > "$T/info.json" || { echo "FAIL cannot reach $BASE"; exit 1; }
mapfile -t NAMES < <(jq -r '.data[].model_name' "$T/info.json")
LISTED="$(curl -sf "$BASE/v1/models" -H "Authorization: Bearer $KEY" | jq -r '[.data[].id] | sort | join(",")')"
WANT_COUNT=2; [[ "$SMALL_ONLY" == --small-only ]] && WANT_COUNT=1
if [[ "$LISTED" == "$(printf '%s\n' "${NAMES[@]}" | sort | paste -sd,)" && ${#NAMES[@]} -eq $WANT_COUNT ]] \
   && [[ ",$LISTED," != *,small,* && ",$LISTED," != *,large,* && ",$LISTED," != *,default,* ]]; then
    pass "/v1/models lists only real names ($LISTED)"
else
    fail "/v1/models" "listed=$LISTED info=${NAMES[*]}"
fi
if [[ "$(jq '[.data[] | select((.model_info.description // "") == "")] | length' "$T/info.json")" == 0 ]]; then
    pass "descriptions present"
else
    fail "descriptions present"
fi

SMALL_NAME="$(jq -r '.data[] | select(.litellm_params.api_base | test("vllm-small")) | .model_name' "$T/info.json" 2>/dev/null)"
[[ -n "$SMALL_NAME" ]] || SMALL_NAME="${NAMES[0]}"
DEFAULT_NAME="$(jq -r '.data[] | select(.model_info.description | endswith("(default)")) | .model_name' "$T/info.json")"

expect_target() { case "$1" in small) echo "$SMALL_NAME" ;; large) echo "$DEFAULT_NAME" ;; esac; }

# check_headers <label> <model> <header-file> <route-supports-headers: yes|no>
check_headers() {
    local label="$1" model="$2" h="$3" supported="$4"
    local dep sun msg
    dep="$(header "$h" Deprecation)"; sun="$(header "$h" Sunset)"; msg="$(header "$h" X-Hub-Deprecation)"
    if [[ ( "$model" == small || "$model" == large ) && "$supported" == yes ]]; then
        local want="model \"$model\" is retired on $SUNSET; use \"$(expect_target "$model")\""
        if [[ "$dep" == "@1795737600" && "$sun" == "$SUNSET_HTTP" && "$msg" == "$want" ]]; then
            pass "$label deprecation headers"
        else
            fail "$label deprecation headers" "Deprecation='$dep' Sunset='$sun' X-Hub-Deprecation='$msg'"
        fi
    elif [[ -z "$dep$sun$msg" ]]; then
        pass "$label no deprecation headers"
    else
        fail "$label unexpected deprecation headers" "$dep|$sun|$msg"
    fi
}

# call <label> <header-supported> <url> <body> <text-jq-or-grep> <auth-header...>
call() {
    local label="$1" supported="$2" url="$3" body="$4" extract="$5"; shift 5
    local code
    code="$(curl -s -o "$T/body" -D "$T/h" -w '%{http_code}' --max-time 180 "$url" "$@" -H 'Content-Type: application/json' -d "$body")"
    if [[ "$code" != 200 ]]; then fail "$label HTTP $code" "$(head -c 200 "$T/body")"; return; fi
    local text
    if [[ "$extract" == stream ]]; then
        text="$(grep -c '^data:' "$T/body")"; [[ "$text" -gt 0 ]] || text=""
        if grep -qi retired "$T/body"; then fail "$label stream body clean" "found 'retired' in body"; fi
    else
        text="$(jq -r "$extract" "$T/body" 2>/dev/null)"
    fi
    if [[ -n "$text" && "$text" != null ]]; then pass "$label answered"; else fail "$label answered" "$(head -c 200 "$T/body")"; fi
    check_headers "$label" "$MODEL" "$T/h" "$supported"
}

MSG='[{"role":"user","content":"Reply with one word: hello"}]'
GEM='{"contents":[{"role":"user","parts":[{"text":"Reply with one word: hello"}]}],"generationConfig":{"maxOutputTokens":16}}'
for MODEL in "${NAMES[@]}" default small large; do
    call "openai $MODEL" yes "$BASE/v1/chat/completions" \
        "{\"model\":\"$MODEL\",\"messages\":$MSG,\"max_tokens\":16}" \
        '.choices[0].message.content // .choices[0].message.reasoning_content' -H "Authorization: Bearer $KEY"
    call "openai-stream $MODEL" yes "$BASE/v1/chat/completions" \
        "{\"model\":\"$MODEL\",\"messages\":$MSG,\"max_tokens\":16,\"stream\":true}" stream -H "Authorization: Bearer $KEY"
    call "anthropic $MODEL" yes "$BASE/v1/messages" \
        "{\"model\":\"$MODEL\",\"messages\":$MSG,\"max_tokens\":16}" '.content[0].text // .content[0].thinking' \
        -H "x-api-key: $KEY" -H 'anthropic-version: 2023-06-01'
    call "anthropic-stream $MODEL" yes "$BASE/v1/messages" \
        "{\"model\":\"$MODEL\",\"messages\":$MSG,\"max_tokens\":16,\"stream\":true}" stream \
        -H "x-api-key: $KEY" -H 'anthropic-version: 2023-06-01'
    # Gemini route: LiteLLM 1.82.6 runs no callbacks here, so no deprecation headers (documented gap).
    call "gemini $MODEL" no "$BASE/v1beta/models/$MODEL:generateContent" "$GEM" \
        '.candidates[0].content.parts[0].text' -H "x-goog-api-key: $KEY"
    call "gemini-stream $MODEL" no "$BASE/v1beta/models/$MODEL:streamGenerateContent?alt=sse" "$GEM" stream \
        -H "x-goog-api-key: $KEY"
done

echo "$((N - FAILS))/$N checks passed"
[[ $FAILS -eq 0 ]]
