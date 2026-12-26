#!/usr/bin/env bash
# Register our MCP servers with the gateway and (re)build the company-tools virtual server.
# Safe to re-run: existing gateways are reused, company-tools is recreated with a fixed ID
# so the client URL never changes.
#
#   ./bootstrap.sh            # register + rebuild company-tools
#   ./bootstrap.sh --token    # also mint a 90-day API token for Claude Code -> .env.claude-token
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$HOME/.docker/bin:$PATH"
# .env is not sourced here: it uses Compose syntax (e.g. unquoted values with spaces), not bash.

BASE=http://localhost:8080
COMPANY_TOOLS_ID=932b1bc307b040f0991886bfeead1047

# name|url  (url as seen from inside the Docker network)
GATEWAYS=(
  "graylog|http://graylog_mcp:9000/mcp"
  "dbhub|http://dbhub_mcp:8080/mcp"
  "mongodb|http://mongodb_mcp:3000/mcp"
  "yfinance|http://yfinance_mcp:9000/mcp"
  "jenkins_test|http://jenkins_test_mcp:9887/mcp"
  "jenkins_prod|http://jenkins_prod_mcp:9887/mcp"
  "alpaca|http://alpaca_mcp:8000/mcp"
  "council|http://council_mcp:8000/mcp"
  "serena|http://serena_mcp:8000/mcp"
)

# Minted inside the gateway container, which already has the admin email and JWT secret.
ADMIN_TOKEN=$(docker compose exec -T gateway sh -c \
  'python3 -m mcpgateway.utils.create_jwt_token --username "$PLATFORM_ADMIN_EMAIL" --exp 30 --secret "$JWT_SECRET_KEY"' 2>/dev/null | tail -1)
api() { curl -sf -H "Authorization: Bearer $ADMIN_TOKEN" -H 'Content-Type: application/json' "$@"; }

existing=$(api "$BASE/gateways?limit=0" | python3 -c 'import sys,json;print(" ".join(g["name"] for g in json.load(sys.stdin)))')
for entry in "${GATEWAYS[@]}"; do
  name=${entry%%|*}; url=${entry#*|}
  if [[ " $existing " == *" $name "* ]]; then
    echo "gateway $name: already registered"
  elif api "$BASE/gateways" -d "{\"name\":\"$name\",\"url\":\"$url\",\"transport\":\"STREAMABLEHTTP\"}" >/dev/null; then
    echo "gateway $name: registered"
  else
    # E.g. alpaca idles until its keys are in .env. Re-run bootstrap once it is up.
    echo "gateway $name: NOT reachable, skipped (check: docker compose logs ${url#http://} )" | sed -E 's/:[0-9]+\/mcp//'
  fi
done

# Stitch: remote Google server, authenticated with STITCH_API_KEY from .env. The key is re-sent on
# every run so a rotated key takes effect, and passed on stdin so it never shows in the process list.
STITCH_URL=https://stitch.googleapis.com/mcp
stitch_key=$(docker compose config --environment 2>/dev/null | sed -n 's/^STITCH_API_KEY=//p')
stitch_id=$(api "$BASE/gateways?limit=0" | python3 -c 'import sys,json;print(next((g["id"] for g in json.load(sys.stdin) if g["name"]=="stitch"),""))')
if [[ -z "$stitch_key" ]]; then
  [[ -z "$stitch_id" ]] || api -X DELETE "$BASE/gateways/$stitch_id" >/dev/null
  echo "gateway stitch: skipped (STITCH_API_KEY is empty in .env)"
else
  if STITCH_KEY="$stitch_key" python3 -c '
import json, os, sys
print(json.dumps({"name": "stitch", "url": sys.argv[1], "transport": "STREAMABLEHTTP", "auth_type": "authheaders",
                  "auth_headers": [{"key": "X-Goog-Api-Key", "value": os.environ["STITCH_KEY"]}]}))' "$STITCH_URL" \
    | api -X "$([[ -n "$stitch_id" ]] && echo PUT || echo POST)" "$BASE/gateways${stitch_id:+/$stitch_id}" -d @- >/dev/null; then
    echo "gateway stitch: registered"
  else
    echo "gateway stitch: registration FAILED, skipped"
  fi
  # Stitch lists its tools for any key, so check the key with a real read call.
  code=$(printf 'X-Goog-Api-Key: %s\n' "$stitch_key" | curl -s -m 30 -o /dev/null -w '%{http_code}' -H @- \
    -H 'Content-Type: application/json' -H 'Accept: application/json, text/event-stream' "$STITCH_URL" \
    -d '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_projects","arguments":{}}}' || true)
  [[ "$code" == 200 ]] && echo "  stitch: API key accepted" || echo "  stitch: API key REJECTED (HTTP $code), check STITCH_API_KEY"
fi

# Alpaca: switch off every tool that is not a read (get/list/search/fetch) unless
# ALPACA_ALLOW_TRADING=true. Deny by default, so new write tools in later versions stay off too.
allow_trading=$(docker compose config --format json alpaca_mcp 2>/dev/null \
  | python3 -c 'import sys,json;e=json.load(sys.stdin)["services"]["alpaca_mcp"]["environment"];print(str(e.get("ALPACA_ALLOW_TRADING","false")).lower())' 2>/dev/null || echo false)
api "$BASE/tools?limit=0&include_inactive=true" | python3 -c '
import sys, json
allow = sys.argv[1] == "true"
for t in json.load(sys.stdin):
    n = t["name"]
    if not n.startswith("alpaca-"):
        continue
    # Read tools are left as the gateway has them (some are refused by the validation policy).
    if n[len("alpaca-"):].startswith(("get-", "list-", "search-", "fetch-")):
        continue
    want = allow
    if bool(t.get("enabled")) != want:
        print(t["id"], "true" if want else "false", n)' "$allow_trading" \
| while read -r id want tname; do
    if api -X POST "$BASE/tools/$id/state?activate=$want" >/dev/null; then
      echo "  alpaca: $tname -> $([[ $want == true ]] && echo on || echo OFF)"
    else
      # E.g. update_account_config, which the gateway's description policy refuses to switch on.
      echo "  alpaca: $tname -> could not switch $([[ $want == true ]] && echo on || echo OFF)"
    fi
  done
echo "alpaca: trading tools $([[ $allow_trading == true ]] && echo ENABLED || echo 'off (read-only)')"

# Per-gateway tool validation policy (CEL, true = allowed). Overrides the global
# TOOL_DESCRIPTION_FORBIDDEN_PATTERNS for that gateway only.
# dbhub: DBHub's max_rows text contains "rows; capped", so the ";" check is dropped there.
# serena: descriptions contain "depth > 0" and "->", so the "> " check is dropped there.
set_policy() {
  local name=$1 policy=$2
  local id; id=$(api "$BASE/gateways?limit=0" | python3 -c 'import sys,json;print(next((g["id"] for g in json.load(sys.stdin) if g["name"]==sys.argv[1]),""))' "$name")
  [[ -n "$id" ]] || return 0
  python3 -c 'import sys,json;print(json.dumps({"tool_validation_policy":sys.argv[1]}))' "$policy" \
    | api -X PUT "$BASE/gateways/$id" -d @- >/dev/null
  api -X POST "$BASE/gateways/$id/tools/refresh" >/dev/null || true
  echo "gateway $name: validation policy applied"
}
# Show which databases DBHub loaded from .env, and any it skipped.
docker compose logs --no-log-prefix dbhub_config 2>/dev/null | grep '^DBHub config:' || true
set_policy dbhub '!(description.contains("&&") || description.contains("||") || description.contains("$(") || description.contains("> ") || description.contains("< "))'
set_policy serena '!(description.contains("&&") || description.contains(";") || description.contains("||") || description.contains("$(") || description.contains("< "))'

# company-tools = every tool from the gateways above
sleep 2
prefixes=$(printf '%s\n' "${GATEWAYS[@]}" stitch | cut -d'|' -f1 | tr '_' '-' | paste -sd, -)
# limit=0 = no pagination (the API returns only 50 tools by default)
tool_ids=$(api "$BASE/tools?limit=0" | python3 -c '
import sys, json
prefixes = tuple(p + "-" for p in sys.argv[1].split(","))
print(json.dumps([t["id"] for t in json.load(sys.stdin) if t["name"].startswith(prefixes)]))' "$prefixes")

curl -s -o /dev/null -X DELETE -H "Authorization: Bearer $ADMIN_TOKEN" "$BASE/servers/$COMPANY_TOOLS_ID" || true
api "$BASE/servers" -d "{\"server\":{\"id\":\"$COMPANY_TOOLS_ID\",\"name\":\"company-tools\",\"description\":\"Curated tools for Claude Code\",\"associated_tools\":$tool_ids,\"visibility\":\"public\"}}" \
  | python3 -c '
import sys, json, collections
d = json.load(sys.stdin)
print("company-tools:", d["url"])
counts = collections.Counter(next((p for p in sys.argv[1].split(",") if t.startswith(p + "-")), "?") for t in d["associatedTools"])
print("  tools:", len(d["associatedTools"]), dict(counts))' "$prefixes"

if [[ "${1:-}" == "--token" ]]; then
  umask 077
  api "$BASE/tokens" -d '{"name":"claude-code-local","description":"Claude Code on this Mac","expires_in_days":90}' \
    | python3 -c 'import sys,json;d=json.load(sys.stdin);print("CLAUDE_CODE_GATEWAY_TOKEN="+(d.get("access_token") or d["token"]))' > .env.claude-token
  echo "API token written to .env.claude-token (90 days)"
fi
