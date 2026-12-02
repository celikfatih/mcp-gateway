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
set -a; . ./.env; set +a

BASE=http://localhost:8080
COMPANY_TOOLS_ID=932b1bc307b040f0991886bfeead1047

# name|url  (url as seen from inside the Docker network)
GATEWAYS=(
  "graylog|http://graylog_mcp:9000/mcp"
  "mongodb|http://mongodb_mcp:3000/mcp"
  "yfinance|http://yfinance_mcp:9000/mcp"
  "jenkins_test|http://jenkins_test_mcp:9887/mcp"
  "jenkins_prod|http://jenkins_prod_mcp:9887/mcp"
)

ADMIN_TOKEN=$(docker compose exec -T gateway python3 -m mcpgateway.utils.create_jwt_token \
  --username "$PLATFORM_ADMIN_EMAIL" --exp 30 --secret "$JWT_SECRET_KEY" 2>/dev/null | tail -1)
api() { curl -sf -H "Authorization: Bearer $ADMIN_TOKEN" -H 'Content-Type: application/json' "$@"; }

existing=$(api "$BASE/gateways?limit=0" | python3 -c 'import sys,json;print(" ".join(g["name"] for g in json.load(sys.stdin)))')
for entry in "${GATEWAYS[@]}"; do
  name=${entry%%|*}; url=${entry#*|}
  if [[ " $existing " == *" $name "* ]]; then
    echo "gateway $name: already registered"
  else
    api "$BASE/gateways" -d "{\"name\":\"$name\",\"url\":\"$url\",\"transport\":\"STREAMABLEHTTP\"}" >/dev/null
    echo "gateway $name: registered"
  fi
done

# company-tools = every tool from the gateways above
sleep 2
prefixes=$(printf '%s\n' "${GATEWAYS[@]}" | cut -d'|' -f1 | tr '_' '-' | paste -sd, -)
# limit=0 = no pagination (the API returns only 50 tools by default)
tool_ids=$(api "$BASE/tools?limit=0" | python3 -c '
import sys, json
prefixes = tuple(p + "-" for p in sys.argv[1].split(","))
print(json.dumps([t["id"] for t in json.load(sys.stdin) if t["name"].startswith(prefixes)]))' "$prefixes")

curl -s -o /dev/null -X DELETE -H "Authorization: Bearer $ADMIN_TOKEN" "$BASE/servers/$COMPANY_TOOLS_ID" || true
api "$BASE/servers" -d "{\"server\":{\"id\":\"$COMPANY_TOOLS_ID\",\"name\":\"company-tools\",\"description\":\"Curated tools for Claude Code\",\"associated_tools\":$tool_ids,\"visibility\":\"public\"}}" \
  | python3 -c 'import sys,json;d=json.load(sys.stdin);print("company-tools:",d["url"]);print("  tools:",d["associatedTools"])'

if [[ "${1:-}" == "--token" ]]; then
  umask 077
  api "$BASE/tokens" -d '{"name":"claude-code-local","description":"Claude Code on this Mac","expires_in_days":90}' \
    | python3 -c 'import sys,json;d=json.load(sys.stdin);print("CLAUDE_CODE_GATEWAY_TOKEN="+(d.get("access_token") or d["token"]))' > .env.claude-token
  echo "API token written to .env.claude-token (90 days)"
fi
