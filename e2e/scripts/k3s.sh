#!/usr/bin/env bash
# End-to-end on a cna-platform session's k3s VM: SPIRE, the demo on it, then verify.sh; usage: k3s.sh RUN_ID.
set -euo pipefail
RUN_ID=$1
HERE=$(cd "$(dirname "$0")/.." && pwd)
VM="$HERE/scripts/vm.sh $RUN_ID"
CTX=${CNA_CONTEXT:-gke_prod-e9p9iq_europe-west1-b_cna-platform}
IMAGE=${IMAGE:-europe-west1-docker.pkg.dev/prod-e9p9iq/cna/spring-boot-spiffe-demo:0.1.0-SNAPSHOT}
TAR=${TAR:-$HERE/../target/spring-boot-spiffe-demo.tar}
OUT=$HERE/out; mkdir -p "$OUT"

echo "== SPIRE"
$VM 'cat > /tmp/spire-values.yaml' < "$HERE/k8s/spire/values.yaml"
$VM 'command -v helm >/dev/null || curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | sudo bash >/dev/null 2>&1
helm repo add spiffe https://spiffe.github.io/helm-charts-hardened >/dev/null 2>&1; helm repo update >/dev/null
helm upgrade --install spire-crds spiffe/spire-crds -n spire-server --create-namespace >/dev/null
helm upgrade --install spire spiffe/spire -n spire-server -f /tmp/spire-values.yaml --wait --timeout 8m >/dev/null'

echo "== demo image"
$VM 'cat > /tmp/demo.tar' < "$TAR"
$VM 'sudo k3s ctr images import /tmp/demo.tar >/dev/null'

echo "== workloads"
IMAGE=$IMAGE envsubst '${IMAGE}' < "$HERE/k8s/spire/demo.yaml" > "$OUT/spire-demo.yaml"
$VM 'cat > /tmp/spire-demo.yaml' < "$OUT/spire-demo.yaml"
$VM 'kubectl apply -f /tmp/spire-demo.yaml >/dev/null
for d in spire-demo/carol spire-demo/dave; do kubectl -n ${d%/*} rollout status deploy/${d#*/} --timeout=300s; done'

echo "== verify"
$VM 'cat > /tmp/verify.sh && chmod +x /tmp/verify.sh' < "$HERE/scripts/verify.sh"
$VM "/tmp/verify.sh spire ${ROTATION:+rotation}"
