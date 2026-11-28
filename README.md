# Spring Boot SPIFFE Sample

[![CI](https://github.com/spiffe-spring-boot/spiffe-spring-boot-sample/actions/workflows/ci.yml/badge.svg)](https://github.com/spiffe-spring-boot/spiffe-spring-boot-sample/actions/workflows/ci.yml)

This is the demo workload for
[`spiffe-spring-boot`](https://github.com/spiffe-spring-boot/spiffe-spring-boot). Its
SPIFFE identity comes entirely from the starter. The only SPIFFE-aware code is the controllers, which
show what the starter exposes.

| Endpoint | Shows |
|---|---|
| `GET /whoami` | The workload's SPIFFE ID, backend, SVID serial and validity, and trusted trust domains |
| `GET /hello` | mTLS: the caller's SPIFFE ID via `@SpiffePeer`; refused when not in `DEMO_ALLOWED_IDS` |
| `GET /api/jwt-hello` | JWT-SVID: Spring Security's resource server with the starter's `SpiffeJwtDecoder` |
| `GET /call/mtls?target=` | Calls a peer with `RestClientSsl.fromBundle("spiffe")` |
| `GET /call/jwt?target=&audience=` | Calls a peer with a JWT-SVID for `audience` |

## Build

The starter isn't published yet, so install it first:

```sh
git clone https://github.com/spiffe-spring-boot/spiffe-spring-boot && (cd spiffe-spring-boot && ./mvnw install -DskipTests)
./mvnw verify
./mvnw jib:build          # pushes europe-west1-docker.pkg.dev/prod-e9p9iq/cna/spring-boot-spiffe-demo
```

CI does the same against the starter's `main`, on every push and nightly.

## End-to-end

See [`e2e/README.md`](e2e/README.md).
