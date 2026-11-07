#!/usr/bin/env bash
# Agentless leg on a cna-platform SAI-SMS-SPIFFE-JAVA session: swa-server from a local release into the session namespace, the demo with no node agent, then verify.sh agentless; usage: gke-agentless.sh RUN_ID SWA_RELEASE_DIR.
set -euo pipefail
RUN_ID=$1
RELEASE=${2:-$HOME/Documents/workspace/swa-ga/swa-release-v1.2.3}
HERE=$(cd "$(dirname "$0")/.." && pwd)
CTX=${CNA_CONTEXT:-gke_prod-e9p9iq_europe-west1-b_cna-platform}
NS=cna-$RUN_ID
SWA_VERSION=$(sed -n 's/^release: v//p' "$RELEASE/manifest.txt")
OUT=$HERE/out; mkdir -p "$OUT"
POD=$(kubectl --context "$CTX" -n "$NS" get pods -o name | grep tools | head -1)
ws() { kubectl --context "$CTX" -n "$NS" exec "$POD" -c ttyd -- cat "$1"; }
env_of() { ws manifests/agent.yaml | grep -A1 "name: $1$" | sed -n 's/.*value: //p' | head -1; }

ws helm/values-swa-server.yaml | sed -E "s/^(  tag: ).*/\1$SWA_VERSION/" > "$OUT/values-swa-server.yaml"
helm --kube-context "$CTX" upgrade --install swa-server "$RELEASE/helm/swa-server-0.1.0.tgz" -n "$NS" -f "$OUT/values-swa-server.yaml" >/dev/null
kubectl --context "$CTX" -n "$NS" rollout status deploy/swa-server --timeout=240s

export NS
export GSA=$(ws manifests/agent.yaml | sed -n 's/.*iam.gke.io\/gcp-service-account: //p' | head -1)
export SWA_TD=$(env_of SWA_TRUST_DOMAIN)
export CRED_AUD=$(env_of SWA_ID_TOKEN_AUDIENCE)
export BUNDLE_URL=$(env_of SWA_BUNDLE_URL)
export JWKS_URL=${BUNDLE_URL%/ca-bundles*}/jwks
export IMAGE=${IMAGE:-europe-west1-docker.pkg.dev/prod-e9p9iq/cna/spring-boot-spiffe-demo:0.1.0-SNAPSHOT}
envsubst < "$HERE/k8s/agentless/demo.yaml" > "$OUT/agentless.yaml"
kubectl --context "$CTX" apply -f "$OUT/agentless.yaml" >/dev/null
for d in alice bob; do kubectl --context "$CTX" -n "$NS" rollout status "deploy/$d" --timeout=300s; done

kubectl config view --raw --minify --context "$CTX" > "$OUT/kubeconfig"
KUBECONFIG=$OUT/kubeconfig CURL_NS=$NS SWA_TD=$SWA_TD bash "$HERE/scripts/verify.sh" agentless
