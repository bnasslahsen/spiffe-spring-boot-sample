# SPIFFE Spring Boot Sample

[![CI](https://github.com/bnasslahsen/spiffe-spring-boot-sample/actions/workflows/ci.yml/badge.svg)](https://github.com/bnasslahsen/spiffe-spring-boot-sample/actions/workflows/ci.yml)

A hands-on demo of [SPIFFE Spring Boot](https://github.com/bnasslahsen/spiffe-spring-boot). In about ten minutes you
build a small zero-trust setup on one Ubuntu VM, then walk through what the starter does, checking every result with
`curl`:

- **k3s** runs a **SPIRE** server, a SPIRE agent and the SPIFFE CSI driver.
- A second **SPIRE agent runs directly on the VM**, outside Kubernetes, and joins the same SPIRE server.
- The same Spring Boot app runs three times: **alice** as a plain JVM process on the VM, **bob** and **carol** in
  pods. None of them has a line of SPIFFE configuration or code for its identity: the starter does it all.

```
 ┌──────────────────────────── Ubuntu VM ────────────────────────────┐
 │                                                                   │
 │   alice (java -jar, systemd)            you (curl)                │
 │     spiffe://example.org/vm/alice         spiffe://example.org/vm/operator
 │          │ Workload API                       │                   │
 │   SPIRE agent (join token) ──────────┐  ──────┘                   │
 │                                      │ node attestation           │
 │  ┌─────────────────────── k3s ───────┼─────────────────────────┐  │
 │  │  SPIRE server ◄───────────────────┘                         │  │
 │  │  SPIRE agent + CSI driver                                    │  │
 │  │     ├── bob    spiffe://example.org/ns/spiffe-demo/sa/bob    │  │
 │  │     └── carol  spiffe://example.org/ns/spiffe-demo/sa/carol  │  │
 │  └──────────────────────────────────────────────────────────────┘  │
 └───────────────────────────────────────────────────────────────────┘
```

## What the tour shows

| Step | Capability | Check |
|---|---|---|
| 1 | Every app gets its SPIFFE identity from the nearest agent, with no configuration | `curl -sk https://localhost:8443/whoami` |
| 2 | mTLS is enforced on the server: no SVID, no access | a plain `curl` to `/hello` gets **401** |
| 3 | You fetch your own SVID from the agent and call the apps with it | `curl --cert svid.0.pem --key svid.0.key …/hello` |
| 4 | App-to-app mTLS, from the VM into Kubernetes and back | alice → bob, bob → alice |
| 5 | Authorization by SPIFFE ID (`spiffe.mtls.server.allowed-ids`) | carol → alice and alice → carol get **403** |
| 6 | JWT-SVIDs for HTTP APIs (Spring Security resource server) | alice → bob with a JWT-SVID; your own token with `curl`; a wrong audience gets **401** |
| 7 | Health and info through Actuator | `/actuator/health/spiffe`, `/actuator/info` |
| 8 | Certificates rotate with no restart (`--rotation`) | alice's SVID serial changes, same process |

## Walkthrough

### 1. Get an Ubuntu VM

You need Ubuntu 24.04 (amd64 or arm64) with 4 CPUs, 8 GB of memory, 20 GB of disk, sudo and internet access. Any
cloud or local VM works. On a laptop, pick **one** of these:

- **macOS, with [Lima](https://lima-vm.io)** (`brew install lima`):

  ```sh
  limactl start --name=spiffe-demo --cpus=4 --memory=8 --disk=30 template:ubuntu-24.04
  limactl shell spiffe-demo
  ```

- **macOS, Windows or Linux, with [Multipass](https://canonical.com/multipass)**:

  ```sh
  multipass launch 24.04 --name spiffe-demo --cpus 4 --memory 8G --disk 30G
  multipass shell spiffe-demo
  ```

The `shell` command opens a terminal inside the VM, where every following command runs.

### 2. Set everything up

Inside the VM, from your home directory (Lima opens the shell in your Mac's current folder, mounted read-only):

```sh
cd ~
git clone https://github.com/bnasslahsen/spiffe-spring-boot-sample && cd spiffe-spring-boot-sample
demo/up.sh
```

`demo/up.sh` takes 5 to 10 minutes and can be run again safely. It:

1. installs Java 17, `curl` and `jq`;
2. installs **k3s**;
3. installs **SPIRE** in k3s with the [hardened Helm charts](https://github.com/spiffe/helm-charts-hardened): server,
   agent and CSI driver, trust domain `example.org` ([`demo/k8s/spire-values.yaml`](demo/k8s/spire-values.yaml));
4. installs a **SPIRE agent on the VM**, attested with a one-time join token, serving the Workload API on
   `/run/spire/sockets/agent.sock` ([`demo/vm/agent.conf`](demo/vm/agent.conf)), and registers two workloads by Unix
   user: alice's service user and you;
5. builds the app, imports its image into k3s and starts **bob** and **carol**
   ([`demo/k8s/workloads.yaml`](demo/k8s/workloads.yaml));
6. starts **alice** on the VM as a systemd service running `java -jar` ([`demo/vm/alice.service`](demo/vm/alice.service)).

### 3. Take the tour

```sh
demo/tour.sh              # pauses after each step; add --rotation to also watch a live certificate rotation
```

Each step explains what it shows, prints the exact command, runs it and checks the answer. For example:

```
━━ 4. App to app over mTLS, from the VM to Kubernetes and back
   $ curl -sk 'https://localhost:8443/call/mtls' -G --data-urlencode 'target=https://192.168.5.15:30443/hello'
   {
     "target": "https://192.168.5.15:30443/hello",
     "status": 200,
     "body": {
       "caller": "spiffe://example.org/vm/alice",
       "callee": "spiffe://example.org/ns/spiffe-demo/sa/bob"
     }
   }
   ✔ alice (VM) -> bob (pod): bob sees alice
```

`demo/tour.sh --auto` runs every step without pausing and exits non-zero if a check fails, which is how CI runs it.

### 4. Explore on your own

| App | URL from the VM | mTLS allow-list |
|---|---|---|
| alice | `https://localhost:8443`, Actuator on `http://localhost:8081` | bob, you |
| bob | `https://<node IP>:30443` | alice, you |
| carol | `https://<node IP>:31443` | nobody |

Get the node IP with `hostname -I | awk '{print $1}'`. Every app serves:

| Endpoint | Shows |
|---|---|
| `GET /whoami` | The app's SPIFFE ID, SVID serial and validity, and trusted trust domains |
| `GET /hello` | mTLS: the caller's SPIFFE ID via `@SpiffePeer`; **403** when the caller is not on the allow-list |
| `GET /api/jwt-hello` | JWT-SVID: the token's subject, validated by the starter's `JwtDecoder` |
| `GET /call/mtls?target=URL` | Makes the app call `URL` over mTLS with `RestClientSsl.fromBundle("spiffe")` |
| `GET /call/jwt?target=URL&audience=AUD` | Makes the app call `URL` with a JWT-SVID for `AUD` |

Your own credentials come from the VM's agent:

```sh
/opt/spire/bin/spire-agent api fetch x509 -socketPath /run/spire/sockets/agent.sock -write /tmp/svid
curl -sk --cert /tmp/svid/svid.0.pem --key /tmp/svid/svid.0.key https://localhost:8443/hello

TOKEN=$(/opt/spire/bin/spire-agent api fetch jwt -socketPath /run/spire/sockets/agent.sock -audience spiffe-demo -output json | jq -r '.[0].svids[0].svid')
curl -sk -H "Authorization: Bearer $TOKEN" "https://$(hostname -I | awk '{print $1}'):30443/api/jwt-hello"
```

Logs: `journalctl -u alice -f`, `journalctl -u spire-agent -f`, `kubectl -n spiffe-demo logs deploy/bob`. The SPIRE
registrations: `kubectl -n spire-server exec spire-server-0 -c spire-server -- /opt/spire/bin/spire-server entry show`.

### Troubleshooting

- **A pod stays in `Init:ImagePullBackOff` or the apps fail with `SSL bundle name 'spiffe' cannot be found`**: the
  in-cluster SPIRE agent is not running, so the pods have no Workload API socket. Check
  `kubectl -n spire-server get pods`. Networks that intercept TLS can break image pulls; point the chart at a mirror
  with `SPIRE_HELM_ARGS="--set …" demo/up.sh`.
- **`demo/up.sh` stopped half-way**: fix the cause and run it again; every step is safe to repeat.
- **A tour check fails**: the diagnostics are `journalctl -u alice`, `journalctl -u spire-agent` and
  `kubectl -n spiffe-demo logs deploy/bob`.

### 5. Clean up

```sh
demo/down.sh              # removes the demo and SPIRE; add --k3s to uninstall k3s as well
```

Or delete the VM: `limactl delete -f spiffe-demo` or `multipass delete --purge spiffe-demo`.

## How the app uses the starter

The app is an ordinary Spring Boot web app with the starter as a dependency
([`pom.xml`](pom.xml)); its whole SPIFFE setup is in [`application.yml`](src/main/resources/application.yml):

```yaml
server:
  ssl:
    bundle: spiffe            # serve HTTPS with the workload's X.509 SVID
    client-auth: want
spiffe:
  mtls:
    server:
      allowed-ids: ${DEMO_ALLOWED_IDS:}   # who may call /hello
      exclude-paths: /whoami,/call/**,/api/**,/actuator/**,/error
  jwt:
    resource-server:
      audiences: spiffe-demo
```

[`DemoController`](src/main/java/io/spiffe/springboot/demo/DemoController.java) reads the caller with `@SpiffePeer`
and calls peers with `RestClientSsl.fromBundle("spiffe")`; [`SecurityConfig`](src/main/java/io/spiffe/springboot/demo/SecurityConfig.java)
turns `/api/**` into a JWT resource server. Nothing in the app knows where the agent is, how certificates are
fetched or when they rotate.

## Building without the demo

```sh
./mvnw verify             # the starter snapshot comes from the Maven Central snapshot repository
```

CI builds and tests the app, then runs `demo/up.sh` and `demo/tour.sh --auto --rotation` on a fresh Ubuntu runner.
