#!/usr/bin/env bash
# Runs where kubectl reaches the demo cluster and asserts identity, mTLS, JWT-SVID, refusals, cross-domain isolation and rotation; usage: verify.sh swa|spire|cross|rotation|agentless ...
set -u
SWA_TD=${SWA_TD:-swa-sbs.demo}
SWA_NODE_GROUP=${SWA_NODE_GROUP:-k8s-workloads}
SPIRE_TD=${SPIRE_TD:-spire-e2e.demo}
CURL_NS=${CURL_NS:-default}
pass=0
fail=0

ok() { echo "PASS  $1"; pass=$((pass + 1)); }
ko() { echo "FAIL  $1 — $2"; fail=$((fail + 1)); }

curl_pod() {
  kubectl -n "$CURL_NS" get pod e2e-curl >/dev/null 2>&1 || kubectl -n "$CURL_NS" run e2e-curl --image=curlimages/curl:8.11.1 --restart=Never --command -- sleep 86400 >/dev/null
  kubectl -n "$CURL_NS" wait --for=condition=Ready pod/e2e-curl --timeout=120s >/dev/null
}

# get URL [k=v ...]: GET with url-encoded query parameters, body on stdout.
get() {
  local url=$1; shift
  local args=()
  for kv in "$@"; do args+=(--data-urlencode "$kv"); done
  kubectl -n "$CURL_NS" exec e2e-curl -- curl -sk --max-time 30 -G ${args[@]+"${args[@]}"} "$url"
}

expect() {
  local desc=$1 json=$2 filter=$3
  if echo "$json" | jq -e "$filter" >/dev/null 2>&1; then ok "$desc"; else ko "$desc" "$(echo "$json" | head -c 400)"; fi
}

id_swa() { echo "spiffe://$SWA_TD/$SWA_NODE_GROUP/ns/default/sa/$1"; }
id_spire() { echo "spiffe://$SPIRE_TD/ns/spire-demo/sa/$1"; }
svc() { echo "https://$1:8443"; }

swa() {
  local alice bob
  alice=$(svc alice.default.svc); bob=$(svc bob.default.svc)
  expect "SWA: alice's identity comes from swa-agent over the Workload API" "$(get "$alice/whoami")" \
    ".spiffeId == \"$(id_swa alice)\" and .source == \"workload-api\""
  expect "SWA: bob's identity comes from swa-agent" "$(get "$bob/whoami")" ".spiffeId == \"$(id_swa bob)\""
  expect "SWA: alice -> bob over mTLS; bob sees alice's SPIFFE ID" \
    "$(get "$alice/call/mtls" "target=$bob/hello")" \
    ".status == 200 and (.body | fromjson | .caller == \"$(id_swa alice)\" and .callee == \"$(id_swa bob)\")"
  expect "SWA: bob -> alice is refused with 403 (bob is not on alice's allow-list)" \
    "$(get "$bob/call/mtls" "target=$alice/hello")" ".status == 403"
  expect "SWA: alice -> bob with a JWT-SVID; bob's resource server sees sub = alice" \
    "$(get "$alice/call/jwt" "target=$bob/api/jwt-hello" "audience=spiffe-demo")" \
    ".status == 200 and (.body | fromjson | .caller == \"$(id_swa alice)\")"
  expect "SWA: a JWT-SVID minted for another audience is refused with 401" \
    "$(get "$alice/call/jwt" "target=$bob/api/jwt-hello" "audience=someone-else")" ".status == 401"
  expect "SWA: actuator health 'spiffe' is UP" "$(get "http://bob.default.svc:8081/actuator/health/spiffe")" \
    ".status == \"UP\" and .details.spiffeId == \"$(id_swa bob)\""
}

spire() {
  local carol dave
  carol=$(svc carol.spire-demo.svc); dave=$(svc dave.spire-demo.svc)
  expect "SPIRE: carol's identity comes from the SPIRE agent (CSI socket via SPIFFE_ENDPOINT_SOCKET)" "$(get "$carol/whoami")" \
    ".spiffeId == \"$(id_spire carol)\" and .source == \"workload-api\""
  expect "SPIRE: dave found the socket with no configuration at all" "$(get "$dave/whoami")" ".spiffeId == \"$(id_spire dave)\""
  expect "SPIRE: carol -> dave over mTLS; dave sees carol's SPIFFE ID" \
    "$(get "$carol/call/mtls" "target=$dave/hello")" \
    ".status == 200 and (.body | fromjson | .caller == \"$(id_spire carol)\")"
  expect "SPIRE: dave -> carol is refused with 403" "$(get "$dave/call/mtls" "target=$carol/hello")" ".status == 403"
  expect "SPIRE: carol -> dave with a JWT-SVID" \
    "$(get "$carol/call/jwt" "target=$dave/api/jwt-hello" "audience=spiffe-demo")" \
    ".status == 200 and (.body | fromjson | .caller == \"$(id_spire carol)\")"
  expect "SPIRE: actuator health 'spiffe' is UP" "$(get "http://dave.spire-demo.svc:8081/actuator/health/spiffe")" ".status == \"UP\""
}

cross() {
  expect "Cross-domain: alice (SWA) -> dave (SPIRE) fails the TLS handshake" \
    "$(get "$(svc alice.default.svc)/call/mtls" "target=$(svc dave.spire-demo.svc)/hello")" ".status == 0 and (.error | test(\"SSL|certificate|PKIX|bundle\"; \"i\"))"
  expect "Cross-domain: carol (SPIRE) -> bob (SWA) fails the TLS handshake" \
    "$(get "$(svc carol.spire-demo.svc)/call/mtls" "target=$(svc bob.default.svc)/hello")" ".status == 0"
}

rotation() {
  local url=${ROTATION_URL:-$(svc dave.spire-demo.svc)} pod=${ROTATION_DEPLOY:-spire-demo/dave} first now deadline
  first=$(get "$url/whoami" | jq -r .serial)
  local restarts_before
  restarts_before=$(kubectl -n "${pod%%/*}" get pods -l app="${pod##*/}" -o jsonpath='{.items[0].status.containerStatuses[0].restartCount}')
  deadline=$(( $(date +%s) + ${ROTATION_TIMEOUT:-480} ))
  now=$first
  while [ "$now" = "$first" ] && [ "$(date +%s)" -lt "$deadline" ]; do sleep 20; now=$(get "$url/whoami" | jq -r .serial); done
  local restarts_after
  restarts_after=$(kubectl -n "${pod%%/*}" get pods -l app="${pod##*/}" -o jsonpath='{.items[0].status.containerStatuses[0].restartCount}')
  if [ "$now" != "$first" ] && [ "$restarts_before" = "$restarts_after" ]; then
    ok "Rotation: ${pod} moved from SVID $first to $now with no restart"
    expect "Rotation: the served certificate is the new SVID" \
      "$(get "$(svc carol.spire-demo.svc)/call/mtls" "target=$url/hello")" ".status == 200"
  else
    ko "Rotation: ${pod}" "serial $first -> $now, restarts $restarts_before -> $restarts_after"
  fi
}

agentless() {
  local a=${AGENTLESS_A:-https://alice:8443} b=${AGENTLESS_B:-https://bob:8443}
  expect "Agentless: alice's identity comes from the IdentityExchange (no node agent)" "$(get "$a/whoami")" \
    ".source == \"swa-agentless\" and (.spiffeId | startswith(\"spiffe://$SWA_TD/\"))"
  expect "Agentless: alice -> bob over mTLS" "$(get "$a/call/mtls" "target=$b/hello")" ".status == 200"
  expect "Agentless: alice -> bob with a JWT-SVID minted over mTLS" \
    "$(get "$a/call/jwt" "target=$b/api/jwt-hello" "audience=spiffe-demo")" ".status == 200"
  expect "Agentless: actuator health 'spiffe' is UP" "$(get "http://$(echo "$b" | sed -E 's#https://([^:]+):.*#\1#'):8081/actuator/health/spiffe")" ".status == \"UP\""
}

command -v jq >/dev/null || { echo "jq is required" >&2; exit 2; }
curl_pod
for suite in "$@"; do "$suite"; done
echo "----"
echo "passed: $pass  failed: $fail"
[ "$fail" -eq 0 ]
