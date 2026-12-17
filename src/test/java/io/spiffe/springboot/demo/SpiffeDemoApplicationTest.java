package io.spiffe.springboot.demo;

import io.spiffe.springboot.core.SpiffeIdentitySource;
import io.spiffe.springboot.test.JwtMinter;
import io.spiffe.springboot.test.TestIdentitySource;
import io.spiffe.springboot.test.TestPki;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.web.server.LocalServerPort;

import javax.net.ssl.KeyManager;
import javax.net.ssl.SSLEngine;
import javax.net.ssl.KeyManagerFactory;
import javax.net.ssl.SSLContext;
import javax.net.ssl.TrustManager;
import javax.net.ssl.TrustManagerFactory;
import javax.net.ssl.X509ExtendedTrustManager;
import javax.net.ssl.X509TrustManager;
import java.net.Socket;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.security.KeyStore;
import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import java.time.Duration;
import java.util.List;

import static org.assertj.core.api.Assertions.assertThat;

@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT,
        properties = { "server.port=0", "management.server.port=0", "spiffe.test.identity=spiffe://example.org/demo" })
class SpiffeDemoApplicationTest {

    private static final char[] PASSWORD = "demo".toCharArray();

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

    private TestPki.Issued svid(String spiffeId) {
        return this.pki.issue(spiffeId);
    }

    /** A client that trusts the test CA and, when given one, presents {@code svid} as its client certificate. */
    private HttpClient client(TestPki.Issued svid) throws Exception {
        KeyStore trust = KeyStore.getInstance("PKCS12");
        trust.load(null, null);
        trust.setCertificateEntry("ca", this.pki.ca());
        TrustManagerFactory trustFactory = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
        trustFactory.init(trust);

        KeyManager[] keys = null;
        if (svid != null) {
            KeyStore identity = KeyStore.getInstance("PKCS12");
            identity.load(null, null);
            identity.setKeyEntry("svid", svid.key(), PASSWORD, svid.chain());
            KeyManagerFactory keyFactory = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
            keyFactory.init(identity, PASSWORD);
            keys = keyFactory.getKeyManagers();
        }

        SSLContext ssl = SSLContext.getInstance("TLS");
        ssl.init(keys, new TrustManager[] { chainOnly((X509TrustManager) trustFactory.getTrustManagers()[0]) }, null);
        return HttpClient.newBuilder().sslContext(ssl).version(HttpClient.Version.HTTP_1_1).build();
    }

    /**
     * Checks the chain against the test CA and nothing else: a SPIFFE server certificate names its workload in a URI
     * SAN, not in a DNS name, so the hostname check of the JDK client would refuse {@code localhost}.
     */
    private static X509TrustManager chainOnly(X509TrustManager delegate) {
        return new X509ExtendedTrustManager() {
            @Override
            public void checkServerTrusted(X509Certificate[] chain, String authType, Socket socket) throws CertificateException {
                delegate.checkServerTrusted(chain, authType);
            }

            @Override
            public void checkServerTrusted(X509Certificate[] chain, String authType, SSLEngine engine) throws CertificateException {
                delegate.checkServerTrusted(chain, authType);
            }

            @Override
            public void checkServerTrusted(X509Certificate[] chain, String authType) throws CertificateException {
                delegate.checkServerTrusted(chain, authType);
            }

            @Override
            public void checkClientTrusted(X509Certificate[] chain, String authType, Socket socket) throws CertificateException {
                delegate.checkClientTrusted(chain, authType);
            }

            @Override
            public void checkClientTrusted(X509Certificate[] chain, String authType, SSLEngine engine) throws CertificateException {
                delegate.checkClientTrusted(chain, authType);
            }

            @Override
            public void checkClientTrusted(X509Certificate[] chain, String authType) throws CertificateException {
                delegate.checkClientTrusted(chain, authType);
            }

            @Override
            public X509Certificate[] getAcceptedIssuers() {
                return delegate.getAcceptedIssuers();
            }
        };
    }

    private HttpResponse<String> get(HttpClient client, String path, String bearer) throws Exception {
        HttpRequest.Builder request = HttpRequest.newBuilder(URI.create("https://localhost:" + this.port + path));
        if (bearer != null) {
            request.header("Authorization", "Bearer " + bearer);
        }
        return client.send(request.GET().build(), HttpResponse.BodyHandlers.ofString());
    }
}
