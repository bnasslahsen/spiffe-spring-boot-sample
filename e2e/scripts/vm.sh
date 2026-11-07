#!/usr/bin/env bash
# Runs a command on a cna-platform session's k3s VM through the session pod's SSH key (stdin is forwarded); usage: vm.sh RUN_ID 'command'.
set -euo pipefail
RUN_ID=$1; shift
CTX=${CNA_CONTEXT:-gke_prod-e9p9iq_europe-west1-b_cna-platform}
NS=cna-$RUN_ID
POD=$(kubectl --context "$CTX" -n "$NS" get pods -o name | grep tools | head -1)
IP=${VM_IP:-$(gcloud compute instances list --project "${CNA_PROJECT:-prod-e9p9iq}" --filter="labels.run_id=$RUN_ID AND name~k3s" --format='value(networkInterfaces[0].networkIP)')}
kubectl --context "$CTX" -n "$NS" exec -i "$POD" -c ttyd -- sh -c \
  "chmod 600 node/vm-ssh-key 2>/dev/null; exec ssh -i node/vm-ssh-key -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=10 -o LogLevel=ERROR session@$IP \"\$0\"" "$*"
