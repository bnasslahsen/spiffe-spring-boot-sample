package io.spiffe.springboot.demo;

import io.spiffe.provider.SpiffeIdVerifier;
import io.spiffe.provider.SpiffeSslContextFactory;
import io.spiffe.provider.SpiffeSslContextFactory.SslContextOptions;
import io.spiffe.provider.SpiffeTrustManager;
import io.spiffe.spiffeid.SpiffeId;
import io.spiffe.springboot.core.SpiffeIdentitySource;
import io.spiffe.springboot.test.JwtMinter;
import io.spiffe.springboot.test.TestIdentitySource;
import io.spiffe.springboot.test.TestPki;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.web.server.LocalServerPort;

import javax.net.ssl.SSLContext;
import javax.net.ssl.TrustManager;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.List;

import static org.assertj.core.api.Assertions.assertThat;

@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT,
        properties = { "server.port=0", "management.server.port=0", "spiffe.test.identity=spiffe://example.org/demo" })
class SpiffeDemoApplicationTest {

    private static final SpiffeIdVerifier DEMO = SpiffeIdVerifier.acceptId(SpiffeId.parse("spiffe://example.org/demo"));

    @Autowired
    SpiffeIdentitySource identity;

    @Autowired
    TestPki pki;

    @Autowired
    TestIdentitySource testIdentity;

    @LocalServerPort
    int port;

    @Test
    @DisplayName("the demo starts with the SPIFFE bundle as its server certificate")
    void starts() {
        assertThat(this.identity.spiffeId()).hasToString("spiffe://example.org/demo");
    }

    @Test
    @DisplayName("/whoami is open to any caller, so it answers without a client certificate")
    void whoamiNeedsNoClientCertificate() throws Exception {
        HttpResponse<String> response = get(client(null), "/whoami", null);

        assertThat(response.statusCode()).isEqualTo(200);
        assertThat(response.body()).contains("spiffe://example.org/demo");
    }

    @Test
    @DisplayName("/hello refuses a caller that presents no SVID, with 401")
    void mtlsRefusesAnonymousCaller() throws Exception {
        HttpResponse<String> response = get(client(null), "/hello", null);

        assertThat(response.statusCode()).isEqualTo(401);
    }

    @Test
    @DisplayName("/hello accepts a workload of the same trust domain and shows who called")
    void mtlsAcceptsSameTrustDomain() throws Exception {
        HttpResponse<String> response = get(client(svid("spiffe://example.org/bob")), "/hello", null);

        assertThat(response.statusCode()).isEqualTo(200);
        assertThat(response.body()).contains("spiffe://example.org/bob").contains("spiffe://example.org/demo");
    }

    @Test
    @DisplayName("/admin takes its own rule: bob is refused with 403, carol is let through")
    void pathRuleRefusesBobButNotCarol() throws Exception {
        HttpResponse<String> bob = get(client(svid("spiffe://example.org/bob")), "/admin", null);
        HttpResponse<String> carol = get(client(svid("spiffe://example.org/carol")), "/admin", null);

        assertThat(bob.statusCode()).isEqualTo(403);
        assertThat(carol.statusCode()).isEqualTo(200);
    }

    @Test
    @DisplayName("/api needs a JWT-SVID for the demo audience: none is 401, a wrong audience is 401, a good one is 200")
    void jwtSvidsAreValidatedForTheDemoAudience() throws Exception {
        JwtMinter minter = this.testIdentity.minter();
        String subject = "spiffe://example.org/bob";
        String good = minter.mint(subject, List.of("spiffe-demo"), Duration.ofMinutes(5));
        String wrongAudience = minter.mint(subject, List.of("someone-else"), Duration.ofMinutes(5));

        assertThat(get(client(null), "/api/jwt-hello", null).statusCode()).isEqualTo(401);
        assertThat(get(client(null), "/api/jwt-hello", wrongAudience).statusCode()).isEqualTo(401);

        HttpResponse<String> response = get(client(null), "/api/jwt-hello", good);
        assertThat(response.statusCode()).isEqualTo(200);
        assertThat(response.body()).contains(subject);
    }

    private TestIdentitySource svid(String spiffeId) {
        return new TestIdentitySource(this.pki, spiffeId);
    }

    // A client that accepts only the demo's SPIFFE ID and, when given one, presents the caller's SVID.
    private HttpClient client(TestIdentitySource caller) throws Exception {
        SSLContext ssl;
        if (caller == null) {
            ssl = SSLContext.getInstance("TLS");
            ssl.init(null, new TrustManager[] { new SpiffeTrustManager(this.testIdentity, DEMO) }, null);
        } else {
            ssl = SpiffeSslContextFactory.getSslContext(
                    SslContextOptions.builder().x509Source(caller).spiffeIdVerifier(DEMO).build());
        }
        return HttpClient.newBuilder().sslContext(ssl).version(HttpClient.Version.HTTP_1_1).build();
    }

    private HttpResponse<String> get(HttpClient client, String path, String bearer) throws Exception {
        HttpRequest.Builder request = HttpRequest.newBuilder(URI.create("https://localhost:" + this.port + path));
        if (bearer != null) {
            request.header("Authorization", "Bearer " + bearer);
        }
        return client.send(request.GET().build(), HttpResponse.BodyHandlers.ofString());
    }
}
