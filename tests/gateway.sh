#!/usr/bin/env bash
# Throwaway LiteLLM gateway on 127.0.0.1:4201, beside the live one, for trying a config before it goes live.
# Same image, network, database and master key as the live gateway; the live containers are never touched.
#
#   tests/gateway.sh up <config.yaml>   start (or replace) the test gateway with this config
#   tests/gateway.sh down               remove it
#   tests/gateway.sh key                print the path of a test user key file (creates key alias hub-smoke-test once)
#   tests/gateway.sh delkey             delete that test key
#
# Scratch files (the key) go in $HUB_TEST_DIR (default: $TMPDIR/hub-test).
set -euo pipefail

HUB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
set -a
# shellcheck disable=SC1091
source "$HUB_DIR/.env"
set +a

NAME=hub-litellm-test
PORT=4201
NETWORK=llm-inference-hub_default
TEST_DIR="${HUB_TEST_DIR:-${XDG_RUNTIME_DIR:-$HOME/.cache}/hub-test}"
umask 077
KEY_ALIAS=hub-smoke-test
KEY_FILE="$TEST_DIR/$KEY_ALIAS.key"
URL="http://127.0.0.1:$PORT"

# Exactly the image the live gateway runs (main-latest may have moved since it started).
image() {
    docker inspect llm-inference-hub-litellm-1 --format '{{.Image}}' 2>/dev/null || echo ghcr.io/berriai/litellm:main-latest
}

wait_live() {
    for _ in $(seq 1 60); do
        curl -sf --max-time 2 "$URL/health/liveliness" >/dev/null 2>&1 && return 0
        sleep 2
    done
    echo "Error: test gateway did not come up; last logs:" >&2
    docker logs --tail 40 "$NAME" >&2 || true
    return 1
}

admin() {  # admin <method> <path> [json] — the master key goes via stdin, never argv
    curl -sf --max-time 20 -X "$1" "$URL$2" -H @- \
        -H "Content-Type: application/json" ${3:+-d "$3"} <<<"Authorization: Bearer $LITELLM_MASTER_KEY"
}

case "${1:-}" in
    up)
        config="${2:?usage: tests/gateway.sh up <config.yaml>}"
        config_dir="$(cd "$(dirname "$config")" && pwd)"
        docker rm -f "$NAME" >/dev/null 2>&1 || true
        export DATABASE_URL="postgresql://litellm:${POSTGRES_PASSWORD}@postgres:5432/litellm"
        docker run -d --name "$NAME" --network "$NETWORK" -p "127.0.0.1:$PORT:4000" \
            -e LITELLM_MASTER_KEY -e DATABASE_URL \
            --add-host host.docker.internal:host-gateway \
            -v "$config_dir:/app/hub:ro" \
            "$(image)" --config "/app/hub/$(basename "$config")" --port 4000 --host 0.0.0.0 >/dev/null
        wait_live
        echo "Test gateway up at $URL"
        ;;
    down)
        docker rm -f "$NAME" >/dev/null 2>&1 || true
        echo "Test gateway removed"
        ;;
    key)
        install -d -m 700 "$TEST_DIR"
        if [[ -L "$TEST_DIR" || ! -O "$TEST_DIR" ]]; then
            echo "Error: $TEST_DIR must be a directory owned by you (not a symlink)" >&2
            exit 1
        fi
        if [[ ! -s "$KEY_FILE" ]]; then
            tmp="$(mktemp "$TEST_DIR/key.XXXXXX")"
            admin POST /key/generate "{\"key_alias\": \"$KEY_ALIAS\"}" \
                | python3 -c 'import json,sys; print(json.load(sys.stdin)["key"])' > "$tmp"
            mv -f "$tmp" "$KEY_FILE"
        fi
        echo "$KEY_FILE"
        ;;
    delkey)
        admin POST /key/delete "{\"key_aliases\": [\"$KEY_ALIAS\"]}" >/dev/null || true
        rm -f "$KEY_FILE"
        echo "Deleted test key $KEY_ALIAS"
        ;;
    *)
        sed -n '2,10p' "$0"
        exit 1
        ;;
esac
