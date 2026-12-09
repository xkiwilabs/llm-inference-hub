#!/usr/bin/env bash
# Called by hub add-key / list-keys / delete-key / usage
# Manages virtual API keys via the LiteLLM admin API.

ACTION="${1:-}"
shift || true

# Every call below checks its own exit status and prints an error. Under hub's set -e,
# a failing VAR=$(...) would exit silently before that check runs.
set +e

LITELLM_URL="http://localhost:${LITELLM_PORT:-4200}"
MASTER_KEY="${LITELLM_MASTER_KEY:-}"

if [[ -z "$MASTER_KEY" ]]; then
    echo "Error: LITELLM_MASTER_KEY not set. Run './hub setup' first."
    exit 1
fi

check_litellm() {
    # /health/liveliness answers without probing the models; /health probes every model
    # and times out when one is busy, which made a running gateway look "not running".
    if ! curl -sf --max-time 3 "$LITELLM_URL/health/liveliness" > /dev/null 2>&1; then
        echo "Error: LiteLLM is not running. Run './hub start' first."
        exit 1
    fi
}

case "$ACTION" in
    add)
        NAME="${1:-}"
        if [[ -z "$NAME" ]]; then
            echo "Usage: ./hub add-key <name>"
            exit 1
        fi

        check_litellm

        RESPONSE=$(curl -sf --max-time 10 \
            -X POST "$LITELLM_URL/key/generate" \
            -H "Authorization: Bearer $MASTER_KEY" \
            -H "Content-Type: application/json" \
            -d "{\"key_alias\": \"$NAME\"}" 2>&1)

        if [[ $? -ne 0 || -z "$RESPONSE" ]]; then
            echo "Error: Failed to create key. Response: ${RESPONSE:-<empty>}"
            exit 1
        fi

        KEY=$(echo "$RESPONSE" | python3 -c "
import sys, json
data = json.load(sys.stdin)
if 'key' in data:
    print(data['key'])
else:
    print('ERROR:' + json.dumps(data), file=sys.stderr)
    sys.exit(1)
" 2>&1)

        if [[ $? -ne 0 ]]; then
            echo "Error: Failed to parse response. $KEY"
            exit 1
        fi

        echo "Created key for $NAME: $KEY"
        ;;

    list)
        check_litellm

        RESPONSE=$(curl -sf --max-time 10 \
            -X GET "$LITELLM_URL/key/list?return_full_object=true&include_team_keys=true" \
            -H "Authorization: Bearer $MASTER_KEY" 2>&1)

        if [[ $? -ne 0 || -z "$RESPONSE" ]]; then
            echo "Error: Failed to list keys. Response: ${RESPONSE:-<empty>}"
            exit 1
        fi

        echo "$RESPONSE" | python3 -c "
import sys, json

data = json.load(sys.stdin)

# The response may be a dict with a 'keys' field or a list directly
if isinstance(data, dict):
    keys = data.get('keys', [])
else:
    keys = data

# Filter out the master key (no alias) and collect virtual keys
virtual_keys = []
for k in keys:
    if not isinstance(k, dict):
        continue
    alias = k.get('key_alias') or k.get('key_name') or ''
    token = k.get('token', k.get('key', ''))
    spend = k.get('spend', 0.0)
    if alias:
        virtual_keys.append((alias, token, spend))

if not virtual_keys:
    print('No API keys found. Create one with: ./hub add-key <name>')
    sys.exit(0)

# Print table
print(f\"{'Name':<20} {'Key':<18} {'Spend':>10}\")
print(f\"{'-'*20} {'-'*18} {'-'*10}\")
for alias, token, spend in virtual_keys:
    truncated = token[:10] + '...' if len(token) > 10 else token
    spend_str = f'\${spend:.4f}' if spend else '\$0.0000'
    print(f'{alias:<20} {truncated:<18} {spend_str:>10}')
"
        ;;

    show)
        NAME="${1:-}"
        if [[ -z "$NAME" ]]; then
            echo "Usage: ./hub show-key <name>"
            echo "Rotates the key and prints the new token. The old token will stop working."
            exit 1
        fi

        check_litellm

        RESPONSE=$(curl -sf --max-time 10 \
            -X GET "$LITELLM_URL/key/list?return_full_object=true&include_team_keys=true" \
            -H "Authorization: Bearer $MASTER_KEY" 2>&1)

        if [[ $? -ne 0 || -z "$RESPONSE" ]]; then
            echo "Error: Failed to list keys. Response: ${RESPONSE:-<empty>}"
            exit 1
        fi

        KEY_TOKEN=$(echo "$RESPONSE" | python3 -c "
import sys, json

name = '$NAME'
data = json.load(sys.stdin)

if isinstance(data, dict):
    keys = data.get('keys', [])
else:
    keys = data

for k in keys:
    if not isinstance(k, dict):
        continue
    alias = k.get('key_alias') or k.get('key_name') or ''
    if alias == name:
        print(k.get('token', k.get('key', '')))
        sys.exit(0)

sys.exit(1)
" 2>&1)

        if [[ $? -ne 0 || -z "$KEY_TOKEN" ]]; then
            echo "Error: No key found with name '$NAME'."
            exit 1
        fi

        REGEN=$(curl -sf --max-time 10 \
            -X POST "$LITELLM_URL/key/$KEY_TOKEN/regenerate" \
            -H "Authorization: Bearer $MASTER_KEY" \
            -H "Content-Type: application/json" \
            -d '{}' 2>&1)

        if [[ $? -ne 0 || -z "$REGEN" ]]; then
            echo "Error: Failed to regenerate key. Response: ${REGEN:-<empty>}"
            exit 1
        fi

        NEW_KEY=$(echo "$REGEN" | python3 -c "
import sys, json
data = json.load(sys.stdin)
key = data.get('key') if isinstance(data, dict) else None
if not key:
    print('ERROR:' + json.dumps(data), file=sys.stderr)
    sys.exit(1)
print(key)
" 2>&1)

        if [[ $? -ne 0 ]]; then
            echo "Error: Failed to parse regenerate response. $NEW_KEY"
            exit 1
        fi

        echo "Rotated key for $NAME: $NEW_KEY"
        echo "(Old token is now revoked. Save this — it can't be retrieved again.)"
        ;;

    delete)
        NAME="${1:-}"
        if [[ -z "$NAME" ]]; then
            echo "Usage: ./hub delete-key <name>"
            exit 1
        fi

        check_litellm

        # First, find the key token by alias
        RESPONSE=$(curl -sf --max-time 10 \
            -X GET "$LITELLM_URL/key/list?return_full_object=true&include_team_keys=true" \
            -H "Authorization: Bearer $MASTER_KEY" 2>&1)

        if [[ $? -ne 0 || -z "$RESPONSE" ]]; then
            echo "Error: Failed to list keys. Response: ${RESPONSE:-<empty>}"
            exit 1
        fi

        KEY_TOKEN=$(echo "$RESPONSE" | python3 -c "
import sys, json

name = '$NAME'
data = json.load(sys.stdin)

if isinstance(data, dict):
    keys = data.get('keys', [])
else:
    keys = data

for k in keys:
    if not isinstance(k, dict):
        continue
    alias = k.get('key_alias') or k.get('key_name') or ''
    if alias == name:
        print(k.get('token', k.get('key', '')))
        sys.exit(0)

print('', file=sys.stderr)
sys.exit(1)
" 2>&1)

        if [[ $? -ne 0 || -z "$KEY_TOKEN" ]]; then
            echo "Error: No key found with name '$NAME'."
            exit 1
        fi

        # Delete the key
        DEL_RESPONSE=$(curl -sf --max-time 10 \
            -X POST "$LITELLM_URL/key/delete" \
            -H "Authorization: Bearer $MASTER_KEY" \
            -H "Content-Type: application/json" \
            -d "{\"keys\": [\"$KEY_TOKEN\"]}" 2>&1)

        if [[ $? -ne 0 ]]; then
            echo "Error: Failed to delete key '$NAME'. Response: ${DEL_RESPONSE:-<empty>}"
            exit 1
        fi

        echo "Deleted key '$NAME'."
        ;;

    limit)
        # ./hub limit-key <name> <n|off>: cap how many requests one key may have in flight.
        # Over the cap the gateway answers 429, which most clients retry.
        NAME="${1:-}"
        LIMIT="${2:-}"
        if [[ -z "$NAME" || ! "$LIMIT" =~ ^([1-9][0-9]*|off)$ ]]; then
            echo "Usage: ./hub limit-key <name> <n|off>   (n = max requests at once)"
            exit 1
        fi

        check_litellm

        RESPONSE=$(curl -sf --max-time 10 \
            -X GET "$LITELLM_URL/key/list?return_full_object=true&include_team_keys=true&size=100" \
            -H "Authorization: Bearer $MASTER_KEY" 2>&1)
        if [[ $? -ne 0 || -z "$RESPONSE" ]]; then
            echo "Error: Failed to list keys. Response: ${RESPONSE:-<empty>}"
            exit 1
        fi

        # The name reaches Python as an argument, never inside the code.
        BODY=$(echo "$RESPONSE" | python3 -c '
import sys, json
name, limit = sys.argv[1], sys.argv[2]
data = json.load(sys.stdin)
keys = data.get("keys", []) if isinstance(data, dict) else data
tokens = [k.get("token") for k in keys
          if isinstance(k, dict) and (k.get("key_alias") or k.get("key_name")) == name]
if len(tokens) != 1:
    sys.exit(1)
print(json.dumps({"key": tokens[0],
                  "max_parallel_requests": None if limit == "off" else int(limit)}))
' "$NAME" "$LIMIT")
        if [[ $? -ne 0 || -z "$BODY" ]]; then
            echo "Error: No single key found with name '$NAME'."
            exit 1
        fi

        UPD=$(curl -sf --max-time 10 \
            -X POST "$LITELLM_URL/key/update" \
            -H "Authorization: Bearer $MASTER_KEY" \
            -H "Content-Type: application/json" \
            -d "$BODY" 2>&1)
        if [[ $? -ne 0 ]]; then
            echo "Error: Failed to update key '$NAME'. Response: ${UPD:-<empty>}"
            exit 1
        fi

        if [[ "$LIMIT" == "off" ]]; then
            echo "Removed the request limit on '$NAME'."
        else
            echo "'$NAME' may now have at most $LIMIT requests in flight."
        fi
        ;;

    usage)
        NAME="${1:-}"

        check_litellm

        RESPONSE=$(curl -sf --max-time 10 \
            -X GET "$LITELLM_URL/key/list?return_full_object=true&include_team_keys=true" \
            -H "Authorization: Bearer $MASTER_KEY" 2>&1)

        if [[ $? -ne 0 || -z "$RESPONSE" ]]; then
            echo "Error: Failed to fetch key usage. Response: ${RESPONSE:-<empty>}"
            exit 1
        fi

        echo "$RESPONSE" | python3 -c "
import sys, json

name = '$NAME' if '$NAME' else None
data = json.load(sys.stdin)

if isinstance(data, dict):
    keys = data.get('keys', [])
else:
    keys = data

virtual_keys = []
for k in keys:
    if not isinstance(k, dict):
        continue
    alias = k.get('key_alias') or k.get('key_name') or ''
    spend = k.get('spend', 0.0)
    if alias:
        virtual_keys.append((alias, spend))

if not virtual_keys:
    print('No API keys found. Create one with: ./hub add-key <name>')
    sys.exit(0)

if name:
    found = [vk for vk in virtual_keys if vk[0] == name]
    if not found:
        print(f\"Error: No key found with name '{name}'.\", file=sys.stderr)
        sys.exit(1)
    alias, spend = found[0]
    spend_str = f'\${spend:.4f}' if spend else '\$0.0000'
    print(f'Key: {alias}')
    print(f'Spend: {spend_str}')
else:
    total = 0.0
    print(f\"{'Name':<20} {'Spend':>10}\")
    print(f\"{'-'*20} {'-'*10}\")
    for alias, spend in virtual_keys:
        spend_str = f'\${spend:.4f}' if spend else '\$0.0000'
        print(f'{alias:<20} {spend_str:>10}')
        total += spend or 0.0
    print(f\"{'-'*20} {'-'*10}\")
    total_str = f'\${total:.4f}'
    print(f\"{'Total':<20} {total_str:>10}\")
"
        ;;

    legacy)
        # Who still calls the retired names. LiteLLM's spend logs record the requested name as model_group for
        # OpenAI and Anthropic calls; Gemini-format calls don't record it, so they can't be listed here.
        ROWS=$(docker compose -f "$HUB_DIR/docker-compose.yml" --env-file "$HUB_DIR/.env" exec -T postgres \
            psql -U litellm -d litellm -At -F $'\t' -c "
                SELECT COALESCE(NULLIF(t.key_alias, ''), '(deleted key)'), s.model_group, count(*),
                       to_char(max(s.\"startTime\"), 'YYYY-MM-DD\"T\"HH24:MI:SS')
                FROM \"LiteLLM_SpendLogs\" s
                LEFT JOIN \"LiteLLM_VerificationToken\" t ON s.api_key = t.token
                WHERE s.model_group IN ('small', 'large')
                GROUP BY 1, 2 ORDER BY 4 DESC;" 2>&1)
        if [[ $? -ne 0 ]]; then
            echo "Error: could not query the spend logs. ${ROWS}"
            exit 1
        fi

        source "$HUB_DIR/scripts/render-config.sh"
        echo "Retired model names small/large stop working on: ${LEGACY_ALIAS_SUNSET:-$LEGACY_ALIAS_SUNSET_DEFAULT}"
        echo ""
        if [[ -z "$ROWS" ]]; then
            echo "No requests have used the old names (small/large)."
            exit 0
        fi
        printf '%s\n' "$ROWS" | python3 -c '
import sys
from datetime import datetime, timezone
row = "%-24s %-11s %9s  %s"
print(row % ("Key", "Alias used", "Requests", "Last used"))
print(row % ("-" * 24, "-" * 11, "-" * 9, "-" * 16))
for line in sys.stdin:
    key, alias, count, last = line.rstrip("\n").split("\t")
    when = datetime.fromisoformat(last).replace(tzinfo=timezone.utc).astimezone().strftime("%Y-%m-%d %H:%M")
    print(row % (key, alias, int(count), when))
'
        echo ""
        echo "Gemini-format (/v1beta) calls are not recorded by name and don't appear here."
        ;;

    *)
        cat <<'EOF'
Usage: ./hub <command> [args]

Key management commands:
  add-key <name>       Create a new API key
  list-keys            List all API keys
  show-key <name>      Rotate the named key and print the new token
  delete-key <name>    Delete an API key by name
  usage [name]         Show spend for all keys or a specific key
  legacy-users         Show which keys still call the retired names small/large
EOF
        ;;
esac
