package io.spiffe.springboot.demo;

import io.spiffe.springboot.core.SpiffeIdentitySource;
import io.spiffe.springboot.test.TestIdentitySource;
import io.spiffe.springboot.test.TestPki;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.context.TestConfiguration;
import org.springframework.context.annotation.Bean;

import static org.assertj.core.api.Assertions.assertThat;

@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT,
        properties = { "server.port=0", "management.server.port=0" })
class SpiffeDemoApplicationTest {

    @Autowired
    SpiffeIdentitySource identity;

    @Test
    @DisplayName("the demo starts with the SPIFFE bundle as its server certificate")
    void starts() {
        assertThat(this.identity.spiffeId()).hasToString("spiffe://example.org/demo");
    }

    @TestConfiguration
    static class Identity {

        @Bean(destroyMethod = "close")
        TestIdentitySource spiffeIdentitySource() {
            return new TestIdentitySource(TestPki.forTrustDomain("example.org"), "spiffe://example.org/demo");
        }
    }
}
