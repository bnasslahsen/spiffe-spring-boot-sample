# Spring Boot SPIFFE Sample

This is the demo workload for
[`spring-boot-spiffe-starter`](https://github.com/spring-boot-spiffe/spring-boot-spiffe-starter). Its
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
git clone https://github.com/spring-boot-spiffe/spring-boot-spiffe-starter && (cd spring-boot-spiffe-starter && ./mvnw install -DskipTests)
./mvnw verify
./mvnw jib:build          # pushes europe-west1-docker.pkg.dev/prod-e9p9iq/cna/spring-boot-spiffe-demo
```

CI does the same. It needs a `STARTER_READ_TOKEN` secret that can read the private starter repository.

## End-to-end

See [`e2e/README.md`](e2e/README.md).
