# The demo on Kubernetes

The same demo runs on a local Kubernetes cluster, set up the way a real one would be: SPIRE from its
[Helm chart](https://github.com/spiffe/helm-charts-hardened), with the SPIFFE CSI driver bringing the agent's socket into
each pod. You need Docker, [kind](https://kind.sigs.k8s.io), `kubectl` and `helm`, plus `curl` and `jq`.

```sh
cd spiffe-spring-boot-sample/demo
k8s/up.sh                       # a kind cluster, SPIRE, and the three apps; a few minutes the first time
./tour.sh --k8s                 # the same tour; add --rotation to watch a live certificate rotation
k8s/down.sh                     # deletes the cluster
```

What differs from Docker Compose is how the apps are told apart, and nothing in the apps themselves:

| | Docker Compose | Kubernetes |
|---|---|---|
| The agent identifies an app by | its Unix user (2001, 2002, 2003) | its pod's service account (`alice`, `bob`, `carol`) |
| The apps are registered by | a one-shot setup step | SPIRE's controller manager, from a `ClusterSPIFFEID` |
| The socket reaches an app through | a shared volume, at `/run/spire/sockets/agent.sock` | a CSI volume, at `/spiffe-workload-api/spire-agent.sock` |
| The app's SPIFFE configuration | none | none |

The starter probes both socket paths, so the image and its `application.yml` are the same in both.
The ports are the same too: the cluster publishes alice on `localhost:8443`, bob on `9443` and carol on `10443`.
Stop one demo before starting the other.

## Key files

- [`apps.yaml`](apps.yaml): the three deployments and their CSI volume.
- [`spire-values.yaml`](spire-values.yaml): the SPIRE chart's settings and the rule that gives each service account
  its SPIFFE ID.
- [`kind.yaml`](kind.yaml): the cluster and its published ports.
- [`up.sh`](up.sh) and [`down.sh`](down.sh): the steps in order.
