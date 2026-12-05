#!/usr/bin/env bash
# Guided tour of the running demo: each step explains a capability, runs the curl command and checks the answer.
# Usage: demo/tour.sh [--auto] [--rotation]   (--auto: no pauses; --rotation: also wait for a live SVID rotation)
set -uo pipefail

AUTO=0
ROTATION=0
for arg in "$@"; do
  case $arg in
    --auto) AUTO=1 ;;
    --rotation) ROTATION=1 ;;
    *) sed -n '2,3p' "$0" | sed 's/^# //'; exit 2 ;;
  esac
done

export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
NODE_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')
SOCKET=/run/spire/sockets/agent.sock
ALICE=https://localhost:8443
BOB=https://$NODE_IP:30443
CAROL=https://$NODE_IP:31443
ALICE_FROM_PODS=https://alice.spiffe-demo.svc:8443
TD=spiffe://example.org
ID_ALICE=$TD/vm/alice
ID_OPERATOR=$TD/vm/operator
ID_BOB=$TD/ns/spiffe-demo/sa/bob
ID_CAROL=$TD/ns/spiffe-demo/sa/carol
SVID_DIR=$(mktemp -d)
trap 'rm -rf "$SVID_DIR"' EXIT
pass=0
fail=0

bold() { printf '\033[1m%s\033[0m\n' "$*"; }
chapter() {
  printf '\n\033[1;36m━━ %s\033[0m\n' "$1"; shift
  for line in "$@"; do printf '   %s\n' "$line"; done
}
pause() { [ "$AUTO" = 1 ] || read -rp $'\n   \033[2mPress Enter for the next step…\033[0m' _; }
# run CMD: shows the command, runs it, prints the answer (pretty JSON when it is JSON) and keeps it in $OUT.
run() {
  printf '\n   \033[33m$ %s\033[0m\n' "$1"
  OUT=$(eval "$1" 2>&1)
  if echo "$OUT" | jq -e . >/dev/null 2>&1; then
    echo "$OUT" | jq '(.body? // empty) |= (fromjson? // .)' 2>/dev/null | sed 's/^/   /' || echo "$OUT" | sed 's/^/   /'
  else
    echo "$OUT" | sed 's/^/   /'
  fi
}
# check DESCRIPTION JQ_FILTER: asserts the filter is true for the last answer.
check() {
  if echo "$OUT" | jq -e "$2" >/dev/null 2>&1; then
    printf '   \033[32m✔ %s\033[0m\n' "$1"; pass=$((pass + 1))
  else
    printf '   \033[31m✘ %s\033[0m\n' "$1"; fail=$((fail + 1))
  fi
}
# call FROM TARGET [AUDIENCE]: asks the app at FROM to call TARGET, over mTLS, or with a JWT-SVID for AUDIENCE.
call() {
  if [ $# -eq 3 ]; then
    echo "curl -sk '$1/call/jwt' -G --data-urlencode 'target=$2' --data-urlencode 'audience=$3'"
  else
    echo "curl -sk '$1/call/mtls' -G --data-urlencode 'target=$2'"
  fi
}

bold "SPIFFE Spring Boot: the guided tour"
cat <<EOF
   Three copies of the same Spring Boot app, all with the starter and no SPIFFE code of their own:
     alice  on this VM, a plain JVM process (systemd), identity from the VM's SPIRE agent  $ID_ALICE
     bob    in a k3s pod, identity from the in-cluster SPIRE agent (CSI driver)          $ID_BOB
     carol  in a k3s pod, same as bob, but accepts no mTLS caller at all                 $ID_CAROL
   You, in this shell, are a workload too: the VM's agent gives you                       $ID_OPERATOR
EOF
pause

chapter "1. Every app has a SPIFFE identity, with zero configuration" \
  "None of the apps sets a SPIFFE property: the starter finds the agent's socket on its own" \
  "(/run/spire/sockets/agent.sock on the VM, /spiffe-workload-api/spire-agent.sock in pods)."
run "curl -sk $ALICE/whoami"
check "alice is $ID_ALICE, from the Workload API" ".spiffeId == \"$ID_ALICE\" and .source == \"workload-api\""
run "curl -sk $BOB/whoami"
check "bob is $ID_BOB" ".spiffeId == \"$ID_BOB\""
run "curl -sk $CAROL/whoami"
check "carol is $ID_CAROL" ".spiffeId == \"$ID_CAROL\""
pause

chapter "2. mTLS is enforced: no SVID, no access" \
  "Spring Boot serves HTTPS with the 'spiffe' SSL bundle (server.ssl.bundle=spiffe)." \
  "/hello requires a client certificate: a plain curl is refused."
run "curl -sk -o /dev/null -w '{\"status\": %{http_code}}' $ALICE/hello"
check "alice refuses a caller with no SVID" ".status == 401 or .status == 403"
pause

chapter "3. You get an SVID from the agent, and call the apps with curl" \
  "The VM's agent recognises your Unix user and issues your X.509 SVID: no key or certificate to manage." \
  "alice and bob both allow $ID_OPERATOR; carol allows nobody."
run "/opt/spire/bin/spire-agent api fetch x509 -socketPath $SOCKET -write $SVID_DIR | grep -E 'SPIFFE ID|Valid until'"
OUT="{\"ok\": $(grep -q "$ID_OPERATOR" <<<"$OUT" && echo true || echo false)}"
check "your SVID is $ID_OPERATOR" ".ok"
run "curl -sk --cert $SVID_DIR/svid.0.pem --key $SVID_DIR/svid.0.key $ALICE/hello"
check "alice sees you as the caller (@SpiffePeer)" ".caller == \"$ID_OPERATOR\""
run "curl -sk --cert $SVID_DIR/svid.0.pem --key $SVID_DIR/svid.0.key $BOB/hello"
check "bob, in Kubernetes, sees you too: one trust domain across the VM and the cluster" ".caller == \"$ID_OPERATOR\""
run "curl -sk --cert $SVID_DIR/svid.0.pem --key $SVID_DIR/svid.0.key -o /dev/null -w '{\"status\": %{http_code}}' $CAROL/hello"
check "carol refuses you: you are not on its allow-list" ".status == 403"
pause

chapter "4. App to app over mTLS, from the VM to Kubernetes and back" \
  "The apps call each other with RestClientSsl.fromBundle(\"spiffe\"): the client presents its SVID and" \
  "checks the server's SPIFFE ID, not a hostname."
run "$(call "$ALICE" "$BOB/hello")"
check "alice (VM) -> bob (pod): bob sees alice" ".status == 200 and (.body | fromjson | .caller == \"$ID_ALICE\")"
run "$(call "$BOB" "$ALICE_FROM_PODS/hello")"
check "bob (pod) -> alice (VM): alice sees bob" ".status == 200 and (.body | fromjson | .caller == \"$ID_BOB\")"
pause

chapter "5. Authorization by SPIFFE ID" \
  "spiffe.mtls.server.allowed-ids lists who may call: alice allows bob and you, not carol." \
  "A caller with a valid SVID that is not on the list gets 403."
run "$(call "$CAROL" "$ALICE_FROM_PODS/hello")"
check "carol -> alice is refused with 403" ".status == 403"
run "$(call "$ALICE" "$CAROL/hello")"
check "alice -> carol is refused with 403 (carol allows nobody)" ".status == 403"
pause

chapter "6. JWT-SVIDs for HTTP APIs" \
  "/api/** is a Spring Security resource server; the starter's JwtDecoder validates JWT-SVIDs against" \
  "the trust domain's JWT bundle and the expected audience (spiffe-demo)."
run "$(call "$ALICE" "$BOB/api/jwt-hello" spiffe-demo)"
check "alice -> bob with a JWT-SVID: bob sees alice as the token's subject" \
  ".status == 200 and (.body | fromjson | .caller == \"$ID_ALICE\")"
run "TOKEN=\$(/opt/spire/bin/spire-agent api fetch jwt -socketPath $SOCKET -audience spiffe-demo -output json | jq -r '.[0].svids[0].svid'); curl -sk -H \"Authorization: Bearer \$TOKEN\" $BOB/api/jwt-hello"
check "your own JWT-SVID, fetched from the agent, works with curl" ".caller == \"$ID_OPERATOR\""
run "TOKEN=\$(/opt/spire/bin/spire-agent api fetch jwt -socketPath $SOCKET -audience someone-else -output json | jq -r '.[0].svids[0].svid'); curl -sk -o /dev/null -w '{\"status\": %{http_code}}' -H \"Authorization: Bearer \$TOKEN\" $BOB/api/jwt-hello"
check "a JWT-SVID for another audience is refused with 401" ".status == 401"
pause

chapter "7. Health and info through Actuator" \
  "The 'spiffe' health indicator and info contributor show the identity, its expiry and the trust domains;" \
  "health turns DOWN when the SVID gets closer to expiry than spiffe.health.min-remaining (1m in this demo)."
run "curl -s http://localhost:8081/actuator/health/spiffe"
check "alice's spiffe health is UP" ".status == \"UP\""
run "curl -s http://localhost:8081/actuator/info"
check "info shows alice's SPIFFE ID" "[.. | strings] | index(\"$ID_ALICE\") != null"
pause

if [ "$ROTATION" = 1 ]; then
  chapter "8. Certificates rotate with no restart" \
    "SVIDs here live 6 minutes; the agent renews them and the starter swaps them in the running server." \
    "Waiting for alice's SVID serial to change (up to 6 minutes)…"
  pid=$(systemctl show -p MainPID --value alice)
  first=$(curl -sk $ALICE/whoami | jq -r .serial)
  now=$first
  deadline=$(( $(date +%s) + 360 ))
  while [ "$now" = "$first" ] && [ "$(date +%s)" -lt "$deadline" ]; do sleep 15; now=$(curl -sk $ALICE/whoami | jq -r .serial); done
  OUT="{\"before\": \"$first\", \"after\": \"$now\", \"pidBefore\": $pid, \"pidAfter\": $(systemctl show -p MainPID --value alice)}"
  echo "$OUT" | jq . | sed 's/^/   /'
  check "alice moved to a new SVID with the same process" ".before != .after and .pidBefore == .pidAfter"
  run "$(call "$BOB" "$ALICE_FROM_PODS/hello")"
  check "bob -> alice still works with the new certificate" ".status == 200"
fi

printf '\n'
bold "Done: $pass checks passed, $fail failed."
[ "$fail" -eq 0 ]
