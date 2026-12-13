#!/usr/bin/env bash
# Starts the demo on Kubernetes: a kind cluster, SPIRE from its Helm chart, and the three apps.
# Needs docker, kind, kubectl and helm. Then: ../tour.sh --k8s    Clean up with: ./down.sh
set -euo pipefail
cd "$(dirname "$0")"
CLUSTER=spiffe-demo
CHARTS=https://spiffe.github.io/helm-charts-hardened/
k() { kubectl --context "kind-$CLUSTER" "$@"; }
h() { helm --kube-context "kind-$CLUSTER" "$@"; }

echo "==> kind cluster '$CLUSTER'"
kind get clusters 2>/dev/null | grep -qx "$CLUSTER" || kind create cluster --config kind.yaml --wait 120s

echo "==> the app's image, built from source and loaded into the cluster"
docker build -q -t spiffe-demo-app:latest -f ../Dockerfile ../..
kind load docker-image spiffe-demo-app:latest --name "$CLUSTER"

echo "==> SPIRE: server, agent, SPIFFE CSI driver and controller manager"
h upgrade --install spire-crds spire-crds --repo "$CHARTS" --version 0.6.1 -n spire --create-namespace --wait
h upgrade --install spire spire --repo "$CHARTS" --version 0.31.1 -n spire -f spire-values.yaml --wait --timeout 5m

echo "==> alice, bob and carol"
k apply -f apps.yaml
for app in alice bob carol; do
  k -n spiffe-demo rollout status "deployment/$app" --timeout=5m
done

# A pod that is ready is not yet reachable: the cluster still has to route its service. Wait until every app answers
# on its published port, and until alice reaches bob and carol inside the cluster.
echo "==> waiting for the apps to answer"
answers() { curl -sk --max-time 5 "$1" 2>/dev/null | grep -Eq "$2"; }
for _ in $(seq 60); do
  if answers https://localhost:8443/whoami '"spiffeId"' && answers https://localhost:9443/whoami '"spiffeId"' \
      && answers https://localhost:10443/whoami '"spiffeId"' \
      && answers 'https://localhost:8443/call/mtls?target=https://bob:8443/whoami' '"status": ?200' \
      && answers 'https://localhost:8443/call/mtls?target=https://carol:8443/whoami' '"status": ?200'; then
    echo "Ready. Take the tour: demo/tour.sh --k8s"
    exit 0
  fi
  sleep 2
done
echo "The apps are running but do not answer on localhost:8443, 9443 and 10443." >&2
exit 1
