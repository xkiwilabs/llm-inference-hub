# Renders litellm/config.yaml (and litellm/legacy-aliases.json) from litellm/config.template.yaml.
# The one render path: start.sh and set-model.sh both call render_litellm_config, so optional blocks survive a
# model change. Also sourced by status.sh and others for the client-name helpers.
#
# Clients see each model under a name derived from its HF ID (google/gemma-4-26B-A4B-it -> gemma-4-26b-a4b),
# overridable with SMALL_MODEL_NAME / LARGE_MODEL_NAME. "default" always routes to the main (large) model.
# "small" and "large" are retired names kept as hidden aliases until LEGACY_ALIAS_SUNSET; litellm/hub_hooks.py
# adds Deprecation/Sunset headers to their responses.
#
# Optional DecisiveLM route: DECISIVELM_URL is where LiteLLM reaches the DecisiveLM server (blank = no route).
# Hub keys are not checked by LiteLLM on this route (pass-through auth needs an Enterprise licence); the caller's
# Authorization header is forwarded and the DecisiveLM server checks the key against this gateway itself.

# Date the small/large aliases stop working. Change here (or set LEGACY_ALIAS_SUNSET) — nothing auto-disables.
LEGACY_ALIAS_SUNSET_DEFAULT="2027-02-27"

# model_client_name <hf-id>: drop the org, lowercase, drop a trailing -it, underscores to dashes.
model_client_name() {
    local id="${1##*/}"
    id="${id,,}"
    id="${id%-it}"
    printf '%s\n' "${id//_/-}"
}

# _client_name <slot-var> <override-var>: the override if set, else the derived name; validated as a URL-safe slug.
_client_name() {
    local model="${!1:-}" name="${!2:-}"
    if [[ -z "$model" ]]; then
        echo "Error: $1 is not set" >&2
        return 1
    fi
    [[ -n "$name" ]] || name="$(model_client_name "$model")"
    if [[ ! "$name" =~ ^[a-z0-9][a-z0-9.-]*$ ]]; then
        echo "Error: client model name '$name' (for $model) must be lowercase letters, digits, '.' or '-'. Set $2 to override." >&2
        return 1
    fi
    printf '%s\n' "$name"
}
small_client_name() { _client_name SMALL_MODEL SMALL_MODEL_NAME; }
large_client_name() { _client_name LARGE_MODEL LARGE_MODEL_NAME; }

# model_description <hf-id>: one line agents can read from /v1/model/info to pick a model.
# The context figure is what the hub serves (MAX_MODEL_LEN, compose default 32768), not the model's maximum:
# an agent sizing prompts from it must not be told more than vLLM accepts.
model_description() {
    local ctx="$(( ${MAX_MODEL_LEN:-32768} / 1024 ))K context"
    case "$1" in
        google/gemma-4-26B-A4B-it) echo "Main model. Gemma 4 26B MoE (4B active): text + image, $ctx. Best for coding, agents, reasoning." ;;
        google/gemma-4-12B-it)     echo "Gemma 4 12B: text + image + audio + video, $ctx. Use for audio and faster multimodal tasks." ;;
        google/gemma-4-E4B-it)     echo "Gemma 4 E4B: text + image + audio, $ctx. Fast and light." ;;
        google/gemma-4-E2B-it)     echo "Gemma 4 E2B: text + image + audio, $ctx. Smallest and fastest." ;;
        google/gemma-4-31B-it)     echo "Gemma 4 31B dense: text + image, $ctx. Highest quality, slower." ;;
        *)                         echo "$1 served by vLLM, $ctx" ;;
    esac
}

_yaml_quote() {
    local s="${1//\\/\\\\}"
    printf '"%s"' "${s//\"/\\\"}"
}

# _model_entry <client-name> <hf-id> <api-base> <description>
_model_entry() {
    cat <<EOF
  - model_name: $1
    litellm_params:
      model: hosted_vllm/$2
      api_base: $3
      api_key: "no-key-needed"
    model_info:
      description: $(_yaml_quote "$4")
EOF
}

# render_litellm_config [out-path]: default out is litellm/config.yaml; legacy-aliases.json goes beside it.
# Nothing is written if validation fails.
render_litellm_config() {
    local out="${1:-$HUB_DIR/litellm/config.yaml}"
    local legacy_out
    legacy_out="$(dirname "$out")/legacy-aliases.json"
    local sunset="${LEGACY_ALIAS_SUNSET:-$LEGACY_ALIAS_SUNSET_DEFAULT}"
    local small large="" default small_desc large_desc

    if [[ ! "$sunset" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]; then
        echo "Error: LEGACY_ALIAS_SUNSET must be YYYY-MM-DD (got '$sunset')" >&2
        return 1
    fi
    small="$(small_client_name)" || return 1
    if [[ -n "${LARGE_MODEL:-}" ]]; then
        large="$(large_client_name)" || return 1
        if [[ "$large" == "$small" ]]; then
            echo "Error: both models would be served as '$small'. Set SMALL_MODEL_NAME or LARGE_MODEL_NAME to tell them apart." >&2
            return 1
        fi
    fi
    default="${large:-$small}"

    small_desc="${SMALL_MODEL_DESCRIPTION:-$(model_description "$SMALL_MODEL")}"
    [[ "$default" == "$small" ]] && small_desc="$small_desc (default)"
    MODEL_LIST="$(_model_entry "$small" "$SMALL_MODEL" http://vllm-small:8001/v1 "$small_desc")"
    if [[ -n "$large" ]]; then
        large_desc="${LARGE_MODEL_DESCRIPTION:-$(model_description "$LARGE_MODEL")} (default)"
        MODEL_LIST+=$'\n'"$(_model_entry "$large" "$LARGE_MODEL" http://vllm-large:8002/v1 "$large_desc")"
    fi

    MODEL_ALIASES="    default: {model: $default, hidden: true}
    small: {model: $small, hidden: true}
    large: {model: $default, hidden: true}"

    if [[ -n "$large" ]]; then
        # Alias requests need their own entries: LiteLLM doesn't apply the target's fallbacks to them.
        FALLBACKS="  # If the main model is wedged or in cooldown, serve from the other model instead of returning 429.
  fallbacks: [{\"$large\": [\"$small\"]}, {\"default\": [\"$small\"]}, {\"large\": [\"$small\"]}]"
    else
        FALLBACKS=""
    fi

    if [[ -n "${DECISIVELM_URL:-}" ]]; then
        DECISIVELM_PASSTHROUGH="  pass_through_endpoints:
    - path: /decisivelm/v1/systemone
      target: ${DECISIVELM_URL%/}/v1/systemone
      forward_headers: true
    - path: /decisivelm/v1/models
      target: ${DECISIVELM_URL%/}/v1/models
      forward_headers: true"
    else
        DECISIVELM_PASSTHROUGH=""
    fi

    export MODEL_LIST MODEL_ALIASES FALLBACKS DECISIVELM_PASSTHROUGH
    local rendered legacy
    rendered="$(envsubst '${MODEL_LIST} ${MODEL_ALIASES} ${FALLBACKS} ${DECISIVELM_PASSTHROUGH}' \
        < "$HUB_DIR/litellm/config.template.yaml")" || return 1
    legacy="$(python3 -c 'import json, sys; print(json.dumps({"sunset": sys.argv[1], "aliases": {"small": sys.argv[2], "large": sys.argv[3]}}))' \
        "$sunset" "$small" "$default")" || return 1
    # Overwrite in place (keeps the inode, so a file bind-mount sees it on the next container start).
    printf '%s\n' "$rendered" > "$out"
    printf '%s\n' "$legacy" > "$legacy_out"
}
