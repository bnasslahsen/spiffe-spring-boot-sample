package io.spiffe.springboot.demo;

import io.spiffe.bundle.x509bundle.X509Bundle;
import io.spiffe.provider.SpiffeIdVerifier;
import io.spiffe.provider.SpiffeSslContextFactory;
import io.spiffe.provider.SpiffeSslContextFactory.SslContextOptions;
import io.spiffe.provider.SpiffeTrustManager;
import io.spiffe.spiffeid.SpiffeId;
import io.spiffe.spiffeid.TrustDomain;
import io.spiffe.svid.x509svid.X509Svid;
import io.spiffe.workloadapi.X509Source;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.testcontainers.containers.ComposeContainer;
import org.testcontainers.containers.Container.ExecResult;
import org.testcontainers.containers.ContainerState;
import org.testcontainers.containers.wait.strategy.Wait;
import org.testcontainers.junit.jupiter.Container;
import org.testcontainers.junit.jupiter.Testcontainers;

import javax.net.ssl.SSLContext;
import javax.net.ssl.TrustManager;
import java.io.File;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.time.Duration;

import static org.assertj.core.api.Assertions.assertThat;

/**
 * Tests the demo as it runs in Docker Compose: alice behind a real SPIRE server and agent.
 * <p>
 * The test never touches the agent's socket, so it also runs on Docker Desktop. Callers' SVIDs and JWT-SVIDs are
 * minted by the SPIRE server, which the agent and therefore alice trust.
 *
 * @author bnasslahsen
 */
@Testcontainers(disabledWithoutDocker = true)
class SpiffeDemoApplicationIT {

    private static final TrustDomain TRUST_DOMAIN = TrustDomain.parse("example.org");

    private static final SpiffeIdVerifier ALICE = SpiffeIdVerifier.acceptId(SpiffeId.parse("spiffe://example.org/alice"));

    @Container
    static final ComposeContainer DEMO = new ComposeContainer(new File("compose.yaml"),
            new File("src/test/resources/compose-it.yaml"))
            .withBuild(true)
            .withPull(false)
            .withServices("spire-server", "spire-setup", "spire-agent", "alice")
            .withExposedService("alice", 8443, Wait.forHealthcheck().withStartupTimeout(Duration.ofMinutes(10)))
            .withStartupTimeout(Duration.ofMinutes(10));

    private static X509Bundle bundle;

    @BeforeAll
    static void readTrustBundle() throws Exception {
        bundle = X509Bundle.parse(TRUST_DOMAIN, spireServer("spire-server", "bundle", "show"));
    }

    @Test
    @DisplayName("/whoami is open to any caller and answers with alice's SPIFFE ID, issued by the SPIRE agent")
    void whoamiNeedsNoClientCertificate() throws Exception {
        HttpResponse<String> response = get(client(null), "/whoami", null);

        assertThat(response.statusCode()).isEqualTo(200);
        assertThat(response.body()).contains("spiffe://example.org/alice");
    }

    @Test
    @DisplayName("/hello refuses a caller that presents no SVID, with 401")
    void mtlsRefusesAnonymousCaller() throws Exception {
        assertThat(get(client(null), "/hello", null).statusCode()).isEqualTo(401);
    }

    @Test
    @DisplayName("/hello lets bob through, the one ID on alice's list, and shows who called")
    void mtlsAcceptsTheAllowedCaller() throws Exception {
        HttpResponse<String> response = get(client("spiffe://example.org/bob"), "/hello", null);

        assertThat(response.statusCode()).isEqualTo(200);
        assertThat(response.body()).contains("spiffe://example.org/bob").contains("spiffe://example.org/alice");
    }

    @Test
    @DisplayName("/hello refuses carol, who is not on alice's list, with 403")
    void mtlsRefusesACallerOffTheList() throws Exception {
        assertThat(get(client("spiffe://example.org/carol"), "/hello", null).statusCode()).isEqualTo(403);
    }

    @Test
    @DisplayName("/admin takes its own rule: bob is refused with 403, carol is let through")
    void pathRuleRefusesBobButNotCarol() throws Exception {
        assertThat(get(client("spiffe://example.org/bob"), "/admin", null).statusCode()).isEqualTo(403);
        assertThat(get(client("spiffe://example.org/carol"), "/admin", null).statusCode()).isEqualTo(200);
    }

    @Test
    @DisplayName("/api needs a JWT-SVID for the demo audience: none is 401, a wrong audience is 401, a good one is 200")
    void jwtSvidsAreValidatedForTheDemoAudience() throws Exception {
        String subject = "spiffe://example.org/bob";
        String good = jwt(subject, "spiffe-demo");
        String wrongAudience = jwt(subject, "someone-else");

        assertThat(get(client(null), "/api/jwt-hello", null).statusCode()).isEqualTo(401);
        assertThat(get(client(null), "/api/jwt-hello", wrongAudience).statusCode()).isEqualTo(401);

        HttpResponse<String> response = get(client(null), "/api/jwt-hello", good);
        assertThat(response.statusCode()).isEqualTo(200);
        assertThat(response.body()).contains(subject);
    }

    private static String jwt(String spiffeId, String audience) throws Exception {
        return new String(spireServer("spire-server", "jwt", "mint", "-spiffeID", spiffeId, "-audience", audience),
                StandardCharsets.UTF_8).trim();
    }

    // An X.509-SVID for the caller, minted by the SPIRE server.
    private static X509Svid svid(String spiffeId) throws Exception {
        String dir = "/tmp/" + spiffeId.substring(spiffeId.lastIndexOf('/') + 1);
        spireServer("mkdir", "-p", dir);
        spireServer("spire-server", "x509", "mint", "-spiffeID", spiffeId, "-write", dir);
        return X509Svid.parse(spireServer("cat", dir + "/svid.pem"), spireServer("cat", dir + "/key.pem"));
    }

    private static byte[] spireServer(String... command) throws Exception {
        ContainerState server = DEMO.getContainerByServiceName("spire-server").orElseThrow();
        ExecResult result = server.execInContainer(command);
        assertThat(result.getExitCode()).as(result.getStdout() + result.getStderr()).isZero();
        return result.getStdout().getBytes(StandardCharsets.UTF_8);
    }

    // A client that accepts only alice and, when given a SPIFFE ID, presents an SVID for it.
    private static HttpClient client(String caller) throws Exception {
        SSLContext ssl;
        if (caller == null) {
            ssl = SSLContext.getInstance("TLS");
            ssl.init(null, new TrustManager[] { new SpiffeTrustManager(td -> bundle, ALICE) }, null);
        } else {
            ssl = SpiffeSslContextFactory.getSslContext(SslContextOptions.builder()
                    .x509Source(new StaticX509Source(svid(caller))).spiffeIdVerifier(ALICE).build());
        }
        return HttpClient.newBuilder().sslContext(ssl).version(HttpClient.Version.HTTP_1_1).build();
    }

    private static HttpResponse<String> get(HttpClient client, String path, String bearer) throws Exception {
        URI uri = URI.create("https://" + DEMO.getServiceHost("alice", 8443) + ":" + DEMO.getServicePort("alice", 8443)
                + path);
        HttpRequest.Builder request = HttpRequest.newBuilder(uri);
        if (bearer != null) {
            request.header("Authorization", "Bearer " + bearer);
        }
        return client.send(request.GET().build(), HttpResponse.BodyHandlers.ofString());
    }

    private record StaticX509Source(X509Svid svid) implements X509Source {

        @Override
        public X509Svid getX509Svid() {
            return this.svid;
        }

        @Override
        public X509Bundle getBundleForTrustDomain(TrustDomain trustDomain) {
            return bundle;
        }

        @Override
        public void close() {
        }
    }
}
