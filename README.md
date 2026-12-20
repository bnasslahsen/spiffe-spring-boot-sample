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
                                         in audit mode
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
git clone https://github.com/bnasslahsen/spiffe-spring-boot-sample && cd spiffe-spring-boot-sample
docker compose up -d --wait     # a few minutes the first time: it builds the app
./tour.sh                       # the guided tour; add --rotation to watch a live certificate rotation
docker compose down -v          # clean up
```

## Run it on Kubernetes

The same demo also runs on a local kind cluster, with SPIRE's Helm chart and the SPIFFE CSI driver: see
[`k8s`](k8s/README.md).

## What the tour shows

Each step prints a `curl` command, runs it and checks the answer:

| Step | Capability | Command |
|---|---|---|
| 1 | Each app gets its SPIFFE identity from the agent, with no configuration | `curl -sk https://localhost:8443/whoami` |
| 2 | mTLS is enforced: no client SVID, **401** | `curl -sk https://localhost:8443/hello` |
| 3 | App-to-app mTLS: alice calls bob, bob sees alice | `curl -sk 'https://localhost:8443/call/mtls?target=https://bob:8443/hello'` |
| 4 | Authorization by SPIFFE ID: carol is not on alice's list, **403** | `curl -sk 'https://localhost:10443/call/mtls?target=https://alice:8443/hello'` |
| 5 | JWT-SVIDs: alice calls bob's resource server; a wrong audience gets **401** | `curl -sk 'https://localhost:8443/call/jwt?target=https://bob:8443/api/jwt-hello&audience=spiffe-demo'` |
| 6 | Rules per path: alice's `/admin` accepts carol only, ahead of alice's list; bob gets **403** | `curl -sk 'https://localhost:10443/call/mtls?target=https://alice:8443/admin'` |
| 7 | Spring Security: `http.with(spiffe())` makes the SPIFFE ID the principal; `/workload` requires alice | `curl -sk 'https://localhost:8443/call/mtls?target=https://bob:8443/workload'` |
| 8 | Audit mode: carol lets alice through and logs that it would refuse her | `curl -sk 'https://localhost:8443/call/mtls?target=https://carol:8443/hello'` |
| 9 | Health and metrics through Actuator | `curl -s 'http://localhost:8081/actuator/metrics/spiffe.peer.denied?tag=mode:enforce'` |
| 10 | Rotation with no restart (`--rotation`) | alice's SVID serial changes, same container (or pod) |

alice is on `localhost:8443`, bob on `9443` and carol on `10443`. Every app serves:

| Endpoint | Shows |
|---|---|
| `GET /whoami` | The app's SPIFFE ID, SVID serial and validity |
| `GET /hello` | mTLS: the caller's SPIFFE ID via `@SpiffePeer`; **403** when the caller is not allowed |
| `GET /admin` | The same, under a rule per path that accepts carol only |
| `GET /workload` | Spring Security: the authenticated name and authorities; alice only |
| `GET /api/jwt-hello` | JWT-SVID: the token's subject, validated by the starter's `JwtDecoder` |
| `GET /call/mtls?target=URL` | Makes the app call `URL` over mTLS |
| `GET /call/jwt?target=URL&audience=AUD` | Makes the app call `URL` with a JWT-SVID for `AUD` |

## Where to look

- [`compose.yaml`](compose.yaml): the services, the setup step, each app's Unix user and allow-list, and the SPIRE
  server and agent configuration.
- [`Dockerfile`](Dockerfile): the app's image, built from source, so the demo needs nothing but Docker.
- [`tour.sh`](tour.sh): the tour's commands and checks.
- [`k8s`](k8s/README.md): the Kubernetes version.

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
      mode: ${DEMO_MODE:enforce}          # audit on carol: log instead of refusing
      rules:
        - paths: /admin                   # a list per path, tried before allowed-ids
          allowed-ids: spiffe://example.org/carol
  jwt:
    resource-server:
      audiences: spiffe-demo
```

[`DemoController`](src/main/java/io/spiffe/springboot/demo/DemoController.java) reads the caller with `@SpiffePeer`
and calls peers with `RestClientSsl.fromBundle("spiffe")`.
[`SecurityConfig`](src/main/java/io/spiffe/springboot/demo/SecurityConfig.java) adds `http.with(spiffe())` and
`hasSpiffeId(...)` to a filter chain that also validates JWT-SVIDs.

## Build

```sh
./mvnw verify      # the starter snapshot comes from the Maven Central snapshot repository
```

`verify` also runs `SpiffeDemoApplicationIT`, which starts the demo's SPIRE server, agent and alice with Testcontainers
and calls alice with SVIDs and JWT-SVIDs minted by the SPIRE server. It needs Docker, and is skipped without it.

CI builds and tests the app, then runs the demo and `./tour.sh --auto --rotation` on every push and nightly, with
Docker Compose and on Kubernetes.
