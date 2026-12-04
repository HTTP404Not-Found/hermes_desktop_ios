#!/usr/bin/env bash
# Probe every endpoint the app calls against a real Hermes backend.
#
#   HERMES_HOME=/tmp/hermes-shape-home \
#   HERMES_DASHBOARD_SESSION_TOKEN=audit-token-123 \
#   hermes dashboard --port 8899 --host 127.0.0.1 --skip-build --no-open &
#
#   sh scripts/probe-live.sh
#
# The mock gateway answers what the app expects, which is exactly how the
# "skills are empty" bug survived: every mock response was shaped the way the
# Swift models wanted it. This script asks a real gateway and prints what
# actually came back.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BASE="${BASE:-http://127.0.0.1:8899}"
TOKEN="${HERMES_AUDIT_TOKEN:-audit-token-123}"

cd "$ROOT"

# Every literal path the client uses, with the method it uses.
cat > /tmp/hermes-endpoints.txt <<'LIST'
GET /api/status
GET /api/webapp-access/status
GET /api/sessions
GET /api/sessions/search
GET /api/profiles
GET /api/profiles/sessions/sidebar
GET /api/skills
GET /api/skills/content?name=apple-notes
GET /api/tools/toolsets
GET /api/mcp/servers
GET /api/config
GET /api/config/defaults
GET /api/config/schema
GET /api/curator
GET /api/memory
GET /api/memory/provider
GET /api/model/info
GET /api/model/options
GET /api/model/auxiliary
GET /api/messaging/platforms
GET /api/webhooks
GET /api/cron/jobs
GET /api/cron/blueprints
GET /api/cron/delivery-targets
GET /api/learning/graph
GET /api/learning/node?id=apple-notes
GET /api/desktop-plugins/list
GET /api/desktop-plugins/root
GET /api/env
GET /api/logs
GET /api/ops/doctor
GET /api/ops/security-audit
GET /api/analytics/usage
GET /api/pairing
GET /api/providers/oauth
GET /api/providers/custom-endpoints
GET /api/providers/validate
GET /api/delegation/backend
GET /api/delegation/routing
GET /api/delegation/backends/model_map
GET /api/delegation/backends/profile_routes
GET /api/git/review/list
GET /api/fs/list
GET /api/hermes/update/check
GET /api/tools/terminal/backend
GET /api/tools/terminal/backends
LIST

printf "%-6s %-46s %-6s %s\n" METHOD PATH CODE NOTE
while read -r method path; do
  [ -z "$method" ] && continue
  body=$(curl -s -m 15 -X "$method" -H "X-Hermes-Session-Token: $TOKEN" \
    -H "Accept: application/json" "$BASE$path" 2>/dev/null)
  code=$(curl -s -m 15 -o /dev/null -w '%{http_code}' -X "$method" \
    -H "X-Hermes-Session-Token: $TOKEN" -H "Accept: application/json" "$BASE$path" 2>/dev/null)
  note=$(printf '%s' "$body" | head -c 90 | tr '\n' ' ')
  printf "%-6s %-46s %-6s %s\n" "$method" "$path" "$code" "$note"
done < /tmp/hermes-endpoints.txt
