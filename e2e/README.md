# End-to-end tests

These tests run the sample on the infrastructure it targets, using
[cna-platform](https://github.com/bnasslahsen/cna-platform) to provision it.

| Where | Identity backend |
|---|---|
| the k3s VM of a cna-platform session | SPIRE server + agent + CSI driver (`spiffe/helm-charts-hardened`), trust domain `spire-e2e.demo` |

## What `scripts/verify.sh` asserts

| Suite | Checks |
|---|---|
| `spire` | carol and dave get `spiffe://spire-e2e.demo/ns/spire-demo/sa/<name>` from the SPIRE agent; dave sets no `SPIFFE_ENDPOINT_SOCKET`, which proves the starter finds the socket on its own.<br>carol→dave over mTLS: dave's `@SpiffePeer` sees carol.<br>dave→carol: **403**, because dave is not on carol's allow-list.<br>carol→dave with a JWT-SVID: dave's resource server sees `sub` = carol.<br>`/actuator/health/spiffe` is UP. |
| `rotation` | dave's SVID (6-minute TTL) changes serial with no pod restart, and mTLS still works afterwards. |

## Running

```sh
export CNA_PASSWORD=$(kubectl --context gke_prod-e9p9iq_europe-west1-b_cna-platform -n cna-system get secret cna-users -o jsonpath='{.data.admin}' | base64 -d)

# 1. Image tarball (the k3s VM has no Google identity, so the image is imported, not pulled)
(cd .. && ./mvnw -q package jib:buildTar -DskipTests -Djib.outputPaths.tar=target/spring-boot-spiffe-demo.tar)

# 2. A session from a cna-platform blueprint that provisions a k3s VM
RUN=$(python3 -I scripts/cna_session.py launch "$CNA_BLUEPRINT")
python3 -I scripts/cna_session.py wait "$RUN"

# 3. SPIRE + the demo, then verify (ROTATION=1 adds the ~6 min rotation check)
ROTATION=1 scripts/k3s.sh "$RUN"

# 4. Tear down (sessions also expire on their own TTL)
python3 -I scripts/cna_session.py destroy "$RUN"
```

`scripts/vm.sh RUN 'command'` runs a command on the session VM, using the session pod's SSH key. It
forwards stdin, so `vm.sh RUN 'cat > /tmp/x' < x` copies a file onto the VM.

## Results

| Date | SPIRE | Result |
|---|---|---|
| 2026-11-07 | chart 0.30.4 (SPIRE 1.15.5) | `spire` 6/6, `rotation` 2/2 passed |
