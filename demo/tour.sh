#!/usr/bin/env bash
# Guided tour of the running demo: each step runs a curl command and checks the answer.
# Usage: demo/tour.sh [--auto] [--rotation] [--k8s]
#   --auto: no pauses; --rotation: also wait for a live SVID rotation; --k8s: the demo runs on Kubernetes (demo/k8s)
set -uo pipefail
cd "$(dirname "$0")"
[[ " $* " == *" --auto "* ]] && AUTO=1 || AUTO=0
# How the agent tells the apps apart, and what identifies a running instance of alice (it changes on a restart).
if [[ " $* " == *" --k8s "* ]]; then
  KNOWN_BY="its Kubernetes service account"
  instance() { kubectl --context kind-spiffe-demo -n spiffe-demo get pods -l app=alice -o jsonpath='{range .items[*]}{.metadata.uid}/{.status.containerStatuses[0].restartCount} {end}'; }
  logs() { kubectl --context kind-spiffe-demo -n spiffe-demo logs "deploy/$1"; }
else
  KNOWN_BY="its Unix user"
  instance() { docker inspect -f '{{.State.StartedAt}}' "$(docker compose ps -q alice)"; }
  logs() { docker compose logs --no-log-prefix "$1"; }
fi
ALICE=https://localhost:8443 BOB=https://localhost:9443 CAROL=https://localhost:10443
fail=0

step() { printf '\n\033[1;36m━━ %s\033[0m\n   %s\n' "$1" "$2"; }
# show CMD JQ_CHECK: prints and runs CMD, pretty-prints its JSON answer, and checks it with jq.
show() {
  printf '\n   \033[33m$ %s\033[0m\n' "$1"
  OUT=$(eval "$1")
  echo "$OUT" | jq '(.body? // empty) |= (fromjson? // .)' 2>/dev/null | sed 's/^/   /'
  if echo "$OUT" | jq -e "$2" >/dev/null 2>&1; then printf '   \033[32m✔ ok\033[0m\n'; else printf '   \033[31m✘ expected %s\033[0m\n' "$2"; fail=1; fi
}
pause() { [ "$AUTO" = 1 ] || read -rp $'\n   \033[2mPress Enter…\033[0m' _; }

step "1. Every app has a SPIFFE identity, with zero configuration" \
  "The starter finds the SPIRE agent's socket; the agent knows each app by $KNOWN_BY."
show "curl -sk $ALICE/whoami" '.spiffeId == "spiffe://example.org/alice"'
show "curl -sk $BOB/whoami" '.spiffeId == "spiffe://example.org/bob"'; pause

step "2. mTLS is enforced" "/hello needs a client SVID: a plain curl is refused."
show "curl -sk -o /dev/null -w '{\"status\": %{http_code}}' $ALICE/hello" '.status == 401'; pause

step "3. App to app over mTLS" "alice calls bob with RestClientSsl.fromBundle(\"spiffe\"); bob reads the caller with @SpiffePeer."
show "curl -sk '$ALICE/call/mtls?target=https://bob:8443/hello'" '.status == 200 and (.body | fromjson | .caller) == "spiffe://example.org/alice"'; pause

step "4. Authorization by SPIFFE ID" "spiffe.mtls.server.allowed-ids: alice only accepts bob, so carol gets 403."
show "curl -sk '$CAROL/call/mtls?target=https://alice:8443/hello'" '.status == 403'; pause

step "5. JWT-SVIDs" "alice calls bob's resource server with a JWT-SVID; a token for another audience gets 401."
show "curl -sk '$ALICE/call/jwt?target=https://bob:8443/api/jwt-hello&audience=spiffe-demo'" '.status == 200 and (.body | fromjson | .caller) == "spiffe://example.org/alice"'
show "curl -sk '$ALICE/call/jwt?target=https://bob:8443/api/jwt-hello&audience=other'" '.status == 401'; pause

step "6. Rules per path" "spiffe.mtls.server.rules: alice's /admin accepts carol only, ahead of alice's list, so carol gets in and bob gets 403."
show "curl -sk '$CAROL/call/mtls?target=https://alice:8443/admin'" '.status == 200 and (.body | fromjson | .caller) == "spiffe://example.org/carol"'
show "curl -sk '$BOB/call/mtls?target=https://alice:8443/admin'" '.status == 403'; pause

step "7. Spring Security" "http.with(spiffe()): the caller's SPIFFE ID is the principal; /workload requires hasSpiffeId(alice), so bob gets 403."
show "curl -sk '$ALICE/call/mtls?target=https://bob:8443/workload'" '.status == 200 and (.body | fromjson | .name) == "spiffe://example.org/alice"'
show "curl -sk '$BOB/call/mtls?target=https://alice:8443/workload'" '.status == 403'; pause

step "8. Audit mode" "carol's list names nobody, but spiffe.mtls.server.mode=audit: alice gets through, and carol logs what it would refuse."
show "curl -sk '$ALICE/call/mtls?target=https://carol:8443/hello'" '.status == 200'
show "logs carol | grep -c 'SPIFFE audit: GET /hello would be refused' | jq '{auditLines: .}'" '.auditLines >= 1'; pause

step "9. Actuator" "The 'spiffe' health indicator shows the identity; the spiffe.peer.denied meter counts alice's refusals."
show "curl -s http://localhost:8081/actuator/health/spiffe" '.status == "UP"'
show "curl -s 'http://localhost:8081/actuator/metrics/spiffe.peer.denied?tag=mode:enforce'" '.measurements[0].value >= 2'

if [[ " $* " == *" --rotation "* ]]; then
  step "10. Rotation with no restart" "SVIDs live 6 minutes here; waiting for alice's to be renewed (up to 6 minutes)…"
  started=$(instance)
  first=$(curl -sk $ALICE/whoami | jq -r .serial)
  for _ in $(seq 24); do sleep 15; [ "$(curl -sk $ALICE/whoami | jq -r .serial)" != "$first" ] && break; done
  show "curl -sk $ALICE/whoami | jq --arg s '$first' --arg before '$started' --arg now \"\$(instance)\" '{serial, previous: \$s, restarted: (\$now != \$before)}'" \
    '.serial != .previous and .restarted == false'
fi

[ "$fail" = 0 ] && printf '\n\033[1;32mAll checks passed.\033[0m\n' || { printf '\n\033[1;31mSome checks failed.\033[0m\n'; exit 1; }
