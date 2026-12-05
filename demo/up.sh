#!/usr/bin/env bash
# Sets up the whole demo on this Ubuntu VM: k3s, SPIRE in k3s, a SPIRE agent on the VM, bob and carol in pods, alice on the VM.
set -euo pipefail

SPIRE_CHART_VERSION=${SPIRE_CHART_VERSION:-0.31.1}
SPIRE_VERSION=${SPIRE_VERSION:-1.16.0}
TRUST_DOMAIN=example.org
REPO=$(cd "$(dirname "$0")/.." && pwd)
DEMO=$REPO/demo
ARCH=$(dpkg --print-architecture)
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml

step() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
spire_server() { kubectl -n spire-server exec spire-server-0 -c spire-server -- /opt/spire/bin/spire-server "$@"; }

[ "$(id -u)" -ne 0 ] || { echo "Run demo/up.sh as your normal user (it uses sudo where needed)." >&2; exit 1; }
case "$ARCH" in amd64|arm64) ;; *) echo "Unsupported architecture: $ARCH" >&2; exit 1 ;; esac

step "1/6 Packages: Java 17, curl, jq"
if ! command -v javac >/dev/null || ! command -v jq >/dev/null; then
  sudo apt-get update -qq
  sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq openjdk-17-jdk-headless curl jq >/dev/null
fi
java -version 2>&1 | head -1

step "2/6 k3s"
if ! command -v k3s >/dev/null; then
  curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="--write-kubeconfig-mode 644" sh -s - >/dev/null
fi
until kubectl get nodes 2>/dev/null | grep -q ' Ready'; do sleep 3; done
kubectl get nodes
NODE_IP=$(kubectl get nodes -o jsonpath='{.items[0].status.addresses[?(@.type=="InternalIP")].address}')

step "3/6 SPIRE server, agent and CSI driver in k3s (chart $SPIRE_CHART_VERSION)"
if ! command -v helm >/dev/null; then
  curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | sudo bash >/dev/null
fi
helm repo add spiffe https://spiffe.github.io/helm-charts-hardened >/dev/null 2>&1 || true
helm repo update spiffe >/dev/null
helm upgrade --install spire-crds spiffe/spire-crds -n spire-server --create-namespace >/dev/null
# SPIRE_HELM_ARGS adds Helm options, for example --set overrides pointing images to a registry mirror.
# shellcheck disable=SC2086
helm upgrade --install spire spiffe/spire --version "$SPIRE_CHART_VERSION" -n spire-server \
  -f "$DEMO/k8s/spire-values.yaml" ${SPIRE_HELM_ARGS:-} --wait --timeout 10m >/dev/null
kubectl -n spire-server rollout status daemonset/spire-agent --timeout=300s
kubectl -n spire-server get pods

step "4/6 SPIRE agent on the VM (SPIRE $SPIRE_VERSION, join token)"
kubectl apply -f "$DEMO/k8s/spire-server-node.yaml" >/dev/null
if [ ! -x /opt/spire/bin/spire-agent ]; then
  curl -fsSL "https://github.com/spiffe/spire/releases/download/v$SPIRE_VERSION/spire-$SPIRE_VERSION-linux-$ARCH-musl.tar.gz" \
    | sudo tar -xz -C /opt
  sudo ln -sfn "/opt/spire-$SPIRE_VERSION" /opt/spire
fi
sudo install -d -m 0755 /etc/spire /var/lib/spire/agent
sudo install -m 0644 "$DEMO/vm/agent.conf" /etc/spire/agent.conf
spire_server bundle show | sudo tee /etc/spire/bundle.pem >/dev/null
if ! sudo test -s /etc/spire/agent.env; then
  token=$(spire_server token generate -ttl 600 | awk '/Token:/ {print $2}')
  echo "JOIN_TOKEN=$token" | sudo tee /etc/spire/agent.env >/dev/null
  sudo chmod 600 /etc/spire/agent.env
fi
AGENT_ID=spiffe://$TRUST_DOMAIN/spire/agent/join_token/$(sudo sed -n 's/^JOIN_TOKEN=//p' /etc/spire/agent.env)
sudo install -m 0644 "$DEMO/vm/spire-agent.service" /etc/systemd/system/spire-agent.service
sudo systemctl daemon-reload
sudo systemctl enable --now spire-agent >/dev/null 2>&1
until sudo /opt/spire/bin/spire-agent healthcheck -socketPath /run/spire/sockets/agent.sock >/dev/null 2>&1; do sleep 2; done
echo "agent $AGENT_ID is attested"
# Workload entries: alice's service user, and you, the operator, for the curl steps of the tour.
id alice >/dev/null 2>&1 || sudo useradd --system --no-create-home --shell /usr/sbin/nologin alice
register() {
  local id=$1 uid=$2
  if spire_server entry show -spiffeID "$id" | grep -q "Entry ID"; then return; fi
  spire_server entry create -parentID "$AGENT_ID" -spiffeID "$id" -selector "unix:uid:$uid" >/dev/null
}
register "spiffe://$TRUST_DOMAIN/vm/alice" "$(id -u alice)"
register "spiffe://$TRUST_DOMAIN/vm/operator" "$(id -u)"
spire_server entry show -parentID "$AGENT_ID" | grep -E "SPIFFE ID|Selector"

step "5/6 bob and carol in k3s"
cd "$REPO"
./mvnw -B -q -ntp -DskipTests package jib:buildTar -Ddemo.architecture="$ARCH"
sudo k3s ctr images import target/jib-image.tar >/dev/null
IMAGE=spiffe-spring-boot-sample:$(sed -n '/<artifactId>spiffe-spring-boot-sample<\/artifactId>/{n;s:.*<version>\(.*\)</version>.*:\1:p;q;}' pom.xml)
existing=$(kubectl -n spiffe-demo get deploy bob carol -o name 2>/dev/null || true)
IMAGE=$IMAGE NODE_IP=$NODE_IP envsubst '${IMAGE} ${NODE_IP}' < "$DEMO/k8s/workloads.yaml" | kubectl apply -f - >/dev/null
# On a re-run the image tag is unchanged, so restart the pods to pick up the image just imported.
[ -z "$existing" ] || kubectl -n spiffe-demo rollout restart deploy/bob deploy/carol >/dev/null
kubectl -n spiffe-demo rollout status deploy/bob --timeout=300s
kubectl -n spiffe-demo rollout status deploy/carol --timeout=300s

step "6/6 alice on the VM"
sudo install -d -m 0755 /opt/spiffe-demo
sudo install -m 0644 "$(ls target/spiffe-spring-boot-sample-*.jar | grep -v plain | head -1)" /opt/spiffe-demo/app.jar
sudo install -m 0644 "$DEMO/vm/alice.service" /etc/systemd/system/alice.service
sudo systemctl daemon-reload
sudo systemctl enable alice >/dev/null 2>&1
sudo systemctl restart alice
until curl -sf http://localhost:8081/actuator/health/readiness >/dev/null; do sleep 2; done
echo "alice is up"

printf '\n\033[1;32mThe demo is running.\033[0m Take the tour: demo/tour.sh\n'
