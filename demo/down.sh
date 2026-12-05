#!/usr/bin/env bash
# Removes what demo/up.sh installed: alice, the VM's SPIRE agent, the demo workloads and SPIRE; --k3s also uninstalls k3s.
set -uo pipefail
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml

sudo systemctl disable --now alice spire-agent >/dev/null 2>&1
sudo rm -f /etc/systemd/system/alice.service /etc/systemd/system/spire-agent.service
sudo systemctl daemon-reload
sudo rm -rf /opt/spiffe-demo /etc/spire /var/lib/spire /opt/spire /opt/spire-*
sudo userdel alice >/dev/null 2>&1
if command -v kubectl >/dev/null && kubectl get nodes >/dev/null 2>&1; then
  kubectl delete namespace spiffe-demo --ignore-not-found --wait=false >/dev/null
  kubectl delete clusterspiffeid spiffe-demo --ignore-not-found >/dev/null 2>&1
  helm uninstall spire -n spire-server >/dev/null 2>&1
  helm uninstall spire-crds -n spire-server >/dev/null 2>&1
  kubectl delete namespace spire-server spire-system --ignore-not-found --wait=false >/dev/null
fi
if [ "${1:-}" = "--k3s" ] && [ -x /usr/local/bin/k3s-uninstall.sh ]; then
  sudo /usr/local/bin/k3s-uninstall.sh >/dev/null
fi
echo "The demo is removed."
