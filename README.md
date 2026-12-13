# SPIFFE Spring Boot Sample

[![CI](https://github.com/bnasslahsen/spiffe-spring-boot-sample/actions/workflows/ci.yml/badge.svg)](https://github.com/bnasslahsen/spiffe-spring-boot-sample/actions/workflows/ci.yml)

A hands-on demo of [SPIFFE Spring Boot](https://github.com/bnasslahsen/spiffe-spring-boot): a SPIRE server and agent,
and the same Spring Boot app running three times as **alice**, **bob** and **carol**. None of them has a line of SPIFFE
configuration or code for its identity: the starter does it all.

## Demo architecture

Everything runs in Docker Compose on your machine:

```
                    ┌──────────────────┐
                    │   SPIRE server   │   trust domain example.org: issues every SVID,
                    │                  │   knows which Unix user is which app
                    └────────▲─────────┘
                             │ the agent proves itself once, with a join token
                    ┌────────┴─────────┐
                    │   SPIRE agent    │   serves the SPIFFE Workload API on
                    │                  │   /run/spire/sockets/agent.sock
                    └──▲─────▲──────▲──┘
       Workload API    │     │      │    (a shared volume: each app sees the socket)
           ┌───────────┘     │      └───────────┐
   ┌───────┴───────┐ ┌───────┴───────┐ ┌────────┴──────┐
   │     alice     │ │      bob      │ │     carol     │   the same Spring Boot app,
   │   uid 2001    │ │   uid 2002    │ │   uid 2003    │   run as three Unix users
   │ :8443         │ │ :9443         │ │ :10443        │
   └───────────────┘ └───────────────┘ └───────────────┘
     allows bob        allows alice      allows nobody     (spiffe.mtls.server.allowed-ids)
```

How an app gets its identity:

1. **The agent joins the server.** A one-shot setup step asks the server for a join token and gives it to the agent;
   the agent uses it once to prove itself, then holds its own SVID.
2. **The apps are registered by Unix user.** The setup step also tells the server that uid 2001 is
   `spiffe://example.org/alice`, 2002 is `bob` and 2003 is `carol`.
3. **The starter connects to the agent.** At startup it finds the agent's socket (a well-known path, so the apps carry
   no SPIFFE settings) and asks for its identity.
4. **The agent checks who is asking.** It looks up the calling process, sees its Unix user, and hands back that app's
   X.509 SVID and the trust bundle. JWT-SVIDs are fetched the same way, on demand.
5. **The starter does the rest.** It serves HTTPS with the SVID (the `spiffe` SSL bundle), verifies callers' SVIDs
   and SPIFFE IDs, attaches JWT-SVIDs to outgoing calls, validates incoming ones, and swaps certificates in place when
   the agent renews them (every few minutes in this demo).

The apps then talk to each other over mTLS (`https://bob:8443`, …) and you watch it from your machine with `curl`
through the published ports.

## Run it

You need Docker (Docker Desktop, Docker Engine or Podman), plus `curl` and `jq`.

```sh
git clone https://github.com/bnasslahsen/spiffe-spring-boot-sample && cd spiffe-spring-boot-sample/demo
docker compose up -d --wait     # a few minutes the first time: it builds the app
./tour.sh                       # the guided tour; add --rotation to watch a live certificate rotation
docker compose down -v          # clean up
```

## Run it on Kubernetes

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

## What the tour shows

Each step prints a `curl` command, runs it and checks the answer:

| Step | Capability | Command |
|---|---|---|
| 1 | Each app gets its SPIFFE identity from the agent, with no configuration | `curl -sk https://localhost:8443/whoami` |
| 2 | mTLS is enforced: no client SVID, **401** | `curl -sk https://localhost:8443/hello` |
| 3 | App-to-app mTLS: alice calls bob, bob sees alice | `curl -sk 'https://localhost:8443/call/mtls?target=https://bob:8443/hello'` |
| 4 | Authorization by SPIFFE ID: carol is not on alice's list, **403** | `curl -sk 'https://localhost:10443/call/mtls?target=https://alice:8443/hello'` |
| 5 | JWT-SVIDs: alice calls bob's resource server; a wrong audience gets **401** | `curl -sk 'https://localhost:8443/call/jwt?target=https://bob:8443/api/jwt-hello&audience=spiffe-demo'` |
| 6 | Health through Actuator | `curl -s http://localhost:8081/actuator/health/spiffe` |
| 7 | Rotation with no restart (`--rotation`) | alice's SVID serial changes, same container (or pod) |

alice is on `localhost:8443`, bob on `9443` and carol on `10443`. Every app serves:

| Endpoint | Shows |
|---|---|
| `GET /whoami` | The app's SPIFFE ID, SVID serial and validity |
| `GET /hello` | mTLS: the caller's SPIFFE ID via `@SpiffePeer`; **403** when the caller is not allowed |
| `GET /api/jwt-hello` | JWT-SVID: the token's subject, validated by the starter's `JwtDecoder` |
| `GET /call/mtls?target=URL` | Makes the app call `URL` over mTLS |
| `GET /call/jwt?target=URL&audience=AUD` | Makes the app call `URL` with a JWT-SVID for `AUD` |

## Where to look

- [`demo/compose.yaml`](demo/compose.yaml): the services, the setup step and each app's Unix user and allow-list.
- [`demo/spire/server.conf`](demo/spire/server.conf) and [`demo/spire/agent.conf`](demo/spire/agent.conf): SPIRE.
- [`demo/tour.sh`](demo/tour.sh): the tour's commands and checks.
- [`demo/k8s`](demo/k8s): the Kubernetes version. [`apps.yaml`](demo/k8s/apps.yaml) has the three deployments and
  their CSI volume, [`spire-values.yaml`](demo/k8s/spire-values.yaml) the SPIRE chart's settings and the
  rule that gives each service account its SPIFFE ID, and [`up.sh`](demo/k8s/up.sh) the steps in order.

The app's whole SPIFFE setup is in [`application.yml`](src/main/resources/application.yml):

```yaml
server:
  ssl:
    bundle: spiffe                        # serve HTTPS with the workload's X.509 SVID
    client-auth: want
spiffe:
  mtls:
    server:
      allowed-ids: ${DEMO_ALLOWED_IDS:}   # who may call /hello
  jwt:
    resource-server:
      audiences: spiffe-demo
```

[`DemoController`](src/main/java/io/spiffe/springboot/demo/DemoController.java) reads the caller with `@SpiffePeer`
and calls peers with `RestClientSsl.fromBundle("spiffe")`.

## Build

```sh
./mvnw verify      # the starter snapshot comes from the Maven Central snapshot repository
```

CI builds and tests the app, then runs the demo and `demo/tour.sh --auto --rotation` on every push and nightly, with
Docker Compose and on Kubernetes.
