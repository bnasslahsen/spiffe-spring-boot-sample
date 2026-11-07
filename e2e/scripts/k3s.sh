#!/usr/bin/env bash
# End-to-end on a cna-platform SMS-SPIFFE-K8S session VM: SWA (from a local release dir) and SPIRE side by side, the demo on both, then verify.sh; usage: k3s.sh RUN_ID SWA_RELEASE_DIR.
set -euo pipefail
RUN_ID=$1
RELEASE=${2:-$HOME/Documents/workspace/swa-ga/swa-release-v1.2.3}
HERE=$(cd "$(dirname "$0")/.." && pwd)
VM="$HERE/scripts/vm.sh $RUN_ID"
CTX=${CNA_CONTEXT:-gke_prod-e9p9iq_europe-west1-b_cna-platform}
SWA_VERSION=$(sed -n 's/^release: v//p' "$RELEASE/manifest.txt")
IMAGE=${IMAGE:-europe-west1-docker.pkg.dev/prod-e9p9iq/cna/spring-boot-spiffe-demo:0.1.0-SNAPSHOT}
TAR=${TAR:-$HERE/../target/spring-boot-spiffe-demo.tar}
OUT=$HERE/out; mkdir -p "$OUT"
POD=$(kubectl --context "$CTX" -n "cna-$RUN_ID" get pods -o name | grep tools | head -1)

echo "== SWA $SWA_VERSION release onto the VM"
$VM 'mkdir -p /tmp/swa-rel'
for f in "container-images/swa-server-$SWA_VERSION-amd64.tar" "container-images/swa-agent-$SWA_VERSION-amd64.tar" helm/swa-server-0.1.0.tgz helm/swa-agent-0.1.0.tgz; do
  $VM "cat > /tmp/swa-rel/$(basename "$f")" < "$RELEASE/$f"
done
$VM "cd /tmp/swa-rel && sudo k3s ctr images import swa-server-$SWA_VERSION-amd64.tar >/dev/null && sudo k3s ctr images import swa-agent-$SWA_VERSION-amd64.tar >/dev/null"
for f in values-swa-server values-swa-agent; do
  kubectl --context "$CTX" -n "cna-$RUN_ID" exec "$POD" -c ttyd -- cat "helm/$f.yaml" | sed -E "s/tag: .*-amd64/tag: $SWA_VERSION-amd64/" > "$OUT/$f.yaml"
  $VM "cat > /tmp/$f.yaml" < "$OUT/$f.yaml"
done
SWA_TD=$(awk '/^trustDomain:/{getline; print $2}' "$OUT/values-swa-agent.yaml")
SWA_NODE_GROUP=$(awk '/swa_nodegroup:/{print $2}' "$OUT/values-swa-agent.yaml")
$VM 'command -v helm >/dev/null || curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | sudo bash >/dev/null 2>&1
helm upgrade --install swa-server /tmp/swa-rel/swa-server-0.1.0.tgz -f /tmp/values-swa-server.yaml >/dev/null && kubectl rollout status deploy/swa-server --timeout=180s
helm upgrade --install swa-agent /tmp/swa-rel/swa-agent-0.1.0.tgz -f /tmp/values-swa-agent.yaml >/dev/null && kubectl rollout status ds/swa-agent --timeout=180s'

echo "== SPIRE"
$VM 'cat > /tmp/spire-values.yaml' < "$HERE/k8s/spire/values.yaml"
$VM 'helm repo add spiffe https://spiffe.github.io/helm-charts-hardened >/dev/null 2>&1; helm repo update >/dev/null
helm upgrade --install spire-crds spiffe/spire-crds -n spire-server --create-namespace >/dev/null
helm upgrade --install spire spiffe/spire -n spire-server -f /tmp/spire-values.yaml --wait --timeout 8m >/dev/null'

echo "== demo image"
$VM 'cat > /tmp/demo.tar' < "$TAR"
$VM 'sudo k3s ctr images import /tmp/demo.tar >/dev/null'

echo "== workloads"
RUN_ID=$RUN_ID SWA_TD=$SWA_TD SWA_NODE_GROUP=$SWA_NODE_GROUP IMAGE=$IMAGE envsubst < "$HERE/k8s/swa/demo.yaml" > "$OUT/swa-demo.yaml"
IMAGE=$IMAGE envsubst '${IMAGE}' < "$HERE/k8s/spire/demo.yaml" > "$OUT/spire-demo.yaml"
$VM 'cat > /tmp/swa-demo.yaml' < "$OUT/swa-demo.yaml"
$VM 'cat > /tmp/spire-demo.yaml' < "$OUT/spire-demo.yaml"
$VM 'kubectl apply -f /tmp/swa-demo.yaml -f /tmp/spire-demo.yaml >/dev/null
for d in default/alice default/bob spire-demo/carol spire-demo/dave; do kubectl -n ${d%/*} rollout status deploy/${d#*/} --timeout=300s; done'

echo "== verify"
$VM 'cat > /tmp/verify.sh && chmod +x /tmp/verify.sh' < "$HERE/scripts/verify.sh"
$VM "SWA_TD=$SWA_TD SWA_NODE_GROUP=$SWA_NODE_GROUP /tmp/verify.sh swa spire cross ${ROTATION:+rotation}"
