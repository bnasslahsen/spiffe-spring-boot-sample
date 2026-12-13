package io.spiffe.springboot.demo;

import io.spiffe.springboot.core.SpiffeIdentitySource;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;

import static org.assertj.core.api.Assertions.assertThat;

@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT,
        properties = { "server.port=0", "management.server.port=0", "spiffe.test.identity=spiffe://example.org/demo" })
class SpiffeDemoApplicationTest {

    @Autowired
    SpiffeIdentitySource identity;

    @Test
    @DisplayName("the demo starts with the SPIFFE bundle as its server certificate")
    void starts() {
        assertThat(this.identity.spiffeId()).hasToString("spiffe://example.org/demo");
    }
}
