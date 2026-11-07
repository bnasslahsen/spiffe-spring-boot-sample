# End-to-end tests

These tests run the sample on the infrastructure it targets, using
[cna-platform](https://github.com/bnasslahsen/cna-platform) to provision it.

| Leg | Where | Identity backend |
|---|---|---|
| SWA | k3s VM of an `SMS-SPIFFE-K8S` session | CyberArk SWA `swa-server` + `swa-agent` (any release dir, e.g. v1.2.3) over the Workload API |
| SPIRE | the same k3s VM | SPIRE server + agent + CSI driver (`spiffe/helm-charts-hardened`), trust domain `spire-e2e.demo` |
| Agentless | a GKE session namespace (`SAI-SMS-SPIFFE-JAVA`) | swa-server's IdentityExchange, using the pod's Workload Identity token |

## What `scripts/verify.sh` asserts

| Suite | Checks |
|---|---|
| `swa` | alice and bob get `spiffe://<td>/k8s-workloads/ns/default/sa/<name>` from swa-agent.<br>alice→bob over mTLS: bob's `@SpiffePeer` sees alice.<br>bob→alice: **403**, because bob is not on alice's allow-list.<br>alice→bob with a JWT-SVID: bob's resource server sees `sub` = alice.<br>A token for the wrong audience: **401**.<br>`/actuator/health/spiffe` is UP. |
| `spire` | The same checks for carol and dave.<br>dave sets no `SPIFFE_ENDPOINT_SOCKET`, which proves the starter finds the socket on its own. |
| `cross` | SWA→SPIRE and SPIRE→SWA calls fail the TLS handshake, because neither trusts the other's bundle. |
| `rotation` | dave's SVID (6-minute TTL) changes serial with no pod restart, and mTLS still works afterwards. |
| `agentless` | Identity source is `swa-agentless`.<br>mTLS works, and JWT-SVIDs minted over mTLS work.<br>Health is UP. |

## Running

```sh
export CNA_PASSWORD=$(kubectl --context gke_prod-e9p9iq_europe-west1-b_cna-platform -n cna-system get secret cna-users -o jsonpath='{.data.admin}' | base64 -d)

# 1. Image tarball (the k3s VM has no Google identity, so the image is imported, not pulled)
(cd .. && ./mvnw -q package jib:buildTar -DskipTests -Djib.outputPaths.tar=target/spring-boot-spiffe-demo.tar)

# 2. A session: k3s VM + SWA trust domain, server group, node group and component on the tenant
RUN=$(python3 -I scripts/cna_session.py launch SMS-SPIFFE-K8S TRUST_DOMAIN=swa-sbs.demo SAFE=swa-sbs-app WORKLOAD=orders-api)
python3 -I scripts/cna_session.py wait "$RUN"

# 3. SWA from a local release + SPIRE + the demo on both, then verify (ROTATION=1 adds the ~6 min rotation check)
ROTATION=1 scripts/k3s.sh "$RUN" ~/Documents/workspace/swa-ga/swa-release-v1.2.3

# 4. Tear down (sessions also expire on their own TTL)
python3 -I scripts/cna_session.py destroy "$RUN"
```

`scripts/vm.sh RUN 'command'` runs a command on the session VM, using the session pod's SSH key. It
forwards stdin, so `vm.sh RUN 'cat > /tmp/x' < x` copies a file onto the VM.

### Agentless leg

```sh
(cd .. && ./mvnw -q package jib:build -DskipTests)      # GKE pulls the demo from Artifact Registry
RUN=$(python3 -I scripts/cna_session.py launch SAI-SMS-SPIFFE-JAVA TRUST_DOMAIN=swa-sbs-agentless.demo)
python3 -I scripts/cna_session.py wait "$RUN"
scripts/gke-agentless.sh "$RUN" ~/Documents/workspace/swa-ga/swa-release-v1.2.3
python3 -I scripts/cna_session.py destroy "$RUN"
```

`gke-agentless.sh` does the following:
1. Installs swa-server for that release in the session namespace.
2. Deploys alice and bob with only `SPIFFE_SWA_AGENTLESS_*` settings (no socket, no node agent).
3. Runs `verify.sh agentless`.

The swa-server image for the chosen release has to be in Artifact Registry. cna-platform's
`deploy/swa-onboard.sh <release-dir> prod-e9p9iq prod-e9p9iq-swa-release <version> <signing-SA>` stages
it there.

## Results

| Date | SWA | SPIRE | Result |
|---|---|---|---|
| 2026-11-07 | swa-server/swa-agent **1.2.3** | chart 0.30.4 (SPIRE 1.15.5) | `swa` 7/7, `spire` 6/6, `cross` 2/2, `rotation` 2/2 passed on session `r-deb0373e`; `agentless` 4/4 passed on GKE session `r-3249af11` (swa-server 1.2.3) |
