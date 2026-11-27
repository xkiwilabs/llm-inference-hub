#!/usr/bin/env bash
# Called by hub set-model <slot> <model|--clear>
# Updates .env, pulls the model, restarts the affected service and the gateway.
# Slots (small/large) are the admin's GPU slots; clients see each model under its own name (see render-config.sh).

SLOT="${1:-}"
MODEL="${2:-}"

if [[ -z "$SLOT" ]]; then
    echo "Usage: ./hub set-model <small|large> <model-name>"
    echo "       ./hub set-model large --clear"
    exit 1
fi

ENV_FILE="$HUB_DIR/.env"

if [[ ! -f "$ENV_FILE" ]]; then
    echo "Error: .env not found. Run './hub setup' first."
    exit 1
fi

update_env_var() {
    local key="$1" value="$2"
    if grep -q "^${key}=" "$ENV_FILE"; then
        sed -i "s|^${key}=.*|${key}=${value}|" "$ENV_FILE"
    else
        echo "${key}=${value}" >> "$ENV_FILE"
    fi
}

compose() {
    docker compose -f "$HUB_DIR/docker-compose.yml" --env-file "$ENV_FILE" "$@"
}

pull() {
    export HUGGING_FACE_HUB_TOKEN="${HF_TOKEN:-}"
    local hf_cmd
    hf_cmd=$(command -v hf || command -v huggingface-cli || true)
    if [[ -z "$hf_cmd" ]]; then
        echo "Error: HuggingFace CLI (hf) not found. Run './hub setup' first."
        exit 1
    fi
    echo "Pulling $1..."
    "$hf_cmd" download "$1"
}

source "$HUB_DIR/scripts/render-config.sh"
SUNSET="${LEGACY_ALIAS_SUNSET:-$LEGACY_ALIAS_SUNSET_DEFAULT}"

# check_renders <VAR> <value>: dry-run render with VAR=value, before .env is touched or anything is downloaded,
# so a clashing or invalid client name is rejected while the hub's settings are still good.
check_renders() {
    local tmp rc
    tmp="$(mktemp -d)"
    ( export "$1=$2"; render_litellm_config "$tmp/config.yaml" )
    rc=$?
    rm -rf "$tmp"
    return $rc
}

case "$SLOT" in
    small)
        if [[ -z "$MODEL" ]]; then
            echo "Error: specify a model name"
            exit 1
        fi
        check_renders SMALL_MODEL "$MODEL" || exit 1
        echo "Setting small model to: $MODEL"
        update_env_var "SMALL_MODEL" "$MODEL"
        set -a; source "$ENV_FILE"; set +a

        pull "$MODEL"
        render_litellm_config || exit 1
        compose up -d --force-recreate vllm-small litellm
        echo "Done. vllm-small restarting with $MODEL"
        echo "Clients now call it \"$(small_client_name)\" (old alias \"small\" still works until $SUNSET)."
        ;;

    large)
        if [[ "$MODEL" == "--clear" ]]; then
            echo "Clearing large model..."
            update_env_var "LARGE_MODEL" ""
            set -a; source "$ENV_FILE"; set +a
            export LARGE_MODEL_REPLICAS=0
            render_litellm_config || exit 1
            compose up -d --scale vllm-large=0
            compose up -d --force-recreate --no-deps litellm
            echo "Done. Large model disabled; \"default\" now goes to \"$(small_client_name)\"."
        else
            if [[ -z "$MODEL" ]]; then
                echo "Error: specify a model name or --clear"
                exit 1
            fi
            check_renders LARGE_MODEL "$MODEL" || exit 1
            echo "Setting large model to: $MODEL"
            update_env_var "LARGE_MODEL" "$MODEL"
            set -a; source "$ENV_FILE"; set +a

            pull "$MODEL"
            export LARGE_MODEL_REPLICAS=1
            render_litellm_config || exit 1
            compose up -d --force-recreate vllm-large litellm
            echo "Done. vllm-large restarting with $MODEL"
            echo "Clients now call it \"$(large_client_name)\" or \"default\" (old alias \"large\" still works until $SUNSET)."
        fi
        ;;

    *)
        echo "Error: slot must be 'small' or 'large'"
        exit 1
        ;;
esac
