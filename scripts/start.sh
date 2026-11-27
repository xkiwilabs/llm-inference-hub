# Called by hub start / hub restart
# Sets LARGE_MODEL_REPLICAS based on whether LARGE_MODEL is set, then runs compose up.

if [[ -z "${SMALL_MODEL:-}" ]]; then
    echo "Error: SMALL_MODEL not set in .env"
    exit 1
fi

# Auto-set replicas: 1 if LARGE_MODEL is set, 0 otherwise
if [[ -n "${LARGE_MODEL:-}" ]]; then
    export LARGE_MODEL_REPLICAS=1
else
    export LARGE_MODEL_REPLICAS=0
fi

# Generate litellm config from template. Done before a restart's "down", so a config that can't render
# (bad name override, two slots with the same name) leaves the running hub up.
source "$HUB_DIR/scripts/render-config.sh"
render_litellm_config || exit 1

if [[ "${1:-}" == "--restart" ]]; then
    docker compose -f "$HUB_DIR/docker-compose.yml" --env-file "$HUB_DIR/.env" down
fi

echo "Starting inference hub..."
echo "  Small slot: ${SMALL_MODEL} -> clients call \"$(small_client_name)\""
if [[ "${LARGE_MODEL_REPLICAS}" == "1" ]]; then
    echo "  Large slot: ${LARGE_MODEL} -> clients call \"$(large_client_name)\" (also \"default\")"
else
    echo "  Large slot: (none) — \"default\" goes to the small slot"
fi
if [[ -n "${DECISIVELM_URL:-}" ]]; then
    echo "  DecisiveLM: /decisivelm/v1/systemone -> ${DECISIVELM_URL}"
fi

docker compose -f "$HUB_DIR/docker-compose.yml" --env-file "$HUB_DIR/.env" up -d

echo ""
echo "Services starting. Run './hub status' to check health."
