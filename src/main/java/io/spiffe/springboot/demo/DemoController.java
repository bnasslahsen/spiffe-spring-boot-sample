package io.spiffe.springboot.demo;

import io.spiffe.spiffeid.SpiffeId;
import io.spiffe.springboot.core.SpiffeIdentitySource;
import io.spiffe.springboot.core.X509Snapshot;
import io.spiffe.springboot.jwt.SpiffeJwtAudienceResolver;
import io.spiffe.springboot.jwt.SpiffeJwtClientHttpRequestInterceptor;
import io.spiffe.springboot.web.SpiffePeer;
import org.springframework.boot.restclient.autoconfigure.RestClientSsl;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.Authentication;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.client.RestClient;

import java.util.LinkedHashMap;
import java.util.Map;

/** The endpoints demo/tour.sh drives: who am I, who called me over mTLS or JWT-SVID, and call a peer either way. */
@RestController
class DemoController {

    private final SpiffeIdentitySource identity;

    private final RestClient mtls;

    DemoController(SpiffeIdentitySource identity, RestClient.Builder builder, RestClientSsl ssl,
            SpiffeJwtClientHttpRequestInterceptor jwtInterceptor) {
        this.identity = identity;
        this.mtls = builder.apply(ssl.fromBundle("spiffe")).requestInterceptor(jwtInterceptor).build();
    }

    @GetMapping("/whoami")
    Map<String, Object> whoami() {
        X509Snapshot snapshot = this.identity.snapshot();
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("spiffeId", snapshot.svid().getSpiffeId().toString());
        body.put("source", this.identity.sourceType());
        body.put("serial", snapshot.leaf().getSerialNumber().toString(16));
        body.put("notBefore", snapshot.issuedAt().toString());
        body.put("expiresAt", snapshot.expiresAt().toString());
        body.put("trustDomains", snapshot.bundles().getBundles().keySet().stream().map(Object::toString).sorted().toList());
        return body;
    }

    @GetMapping({ "/hello", "/admin" })
    Map<String, String> hello(@SpiffePeer SpiffeId caller) {
        return Map.of("caller", caller.toString(), "callee", this.identity.spiffeId().toString());
    }

    @GetMapping("/workload")
    Map<String, Object> workload(Authentication authentication) {
        return Map.of("name", authentication.getName(), "authorities",
                authentication.getAuthorities().stream().map(Object::toString).toList());
    }

    @GetMapping("/api/jwt-hello")
    Map<String, Object> jwtHello(@AuthenticationPrincipal Jwt jwt) {
        return Map.of("caller", jwt.getSubject(), "audience", jwt.getAudience(),
                "callee", this.identity.spiffeId().toString());
    }

    @GetMapping("/call/mtls")
    ResponseEntity<Map<String, Object>> callMtls(@RequestParam String target) {
        return call(target, null);
    }

    @GetMapping("/call/jwt")
    ResponseEntity<Map<String, Object>> callJwt(@RequestParam String target, @RequestParam String audience) {
        return call(target, audience);
    }

    private ResponseEntity<Map<String, Object>> call(String target, String audience) {
        Map<String, Object> result = new LinkedHashMap<>();
        result.put("target", target);
        try {
            RestClient.RequestHeadersSpec<?> request = this.mtls.get().uri(target);
            if (audience != null) {
                request = request.attribute(SpiffeJwtAudienceResolver.AUDIENCE_ATTRIBUTE, audience);
            }
            ResponseEntity<String> response = request.retrieve()
                    .onStatus(status -> true, (req, res) -> { })
                    .toEntity(String.class);
            result.put("status", response.getStatusCode().value());
            result.put("body", response.getBody());
            return ResponseEntity.ok(result);
        } catch (Exception ex) {
            result.put("status", 0);
            result.put("error", rootMessage(ex));
            return ResponseEntity.status(502).body(result);
        }
    }

    private static String rootMessage(Throwable ex) {
        Throwable root = ex;
        while (root.getCause() != null && root.getCause() != root) {
            root = root.getCause();
        }
        return root.getClass().getSimpleName() + ": " + root.getMessage();
    }
}
