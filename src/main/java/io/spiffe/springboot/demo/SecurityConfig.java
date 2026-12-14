package io.spiffe.springboot.demo;

import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.security.config.Customizer;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.config.http.SessionCreationPolicy;
import org.springframework.security.web.SecurityFilterChain;

import static io.spiffe.springboot.security.SpiffeAuthorizationManagers.hasSpiffeId;
import static io.spiffe.springboot.security.SpiffeHttpConfigurer.spiffe;

/** /api/** needs a JWT-SVID, /workload alice's X.509-SVID through Spring Security; /hello and /admin are guarded by the peer filter. */
@Configuration(proxyBeanMethods = false)
class SecurityConfig {

    @Bean
    SecurityFilterChain securityFilterChain(HttpSecurity http) throws Exception {
        return http.with(spiffe(), Customizer.withDefaults())
                .authorizeHttpRequests(a -> a.requestMatchers("/api/**").authenticated()
                        .requestMatchers("/workload").access(hasSpiffeId("spiffe://example.org/alice"))
                        .anyRequest().permitAll())
                .oauth2ResourceServer(o -> o.jwt(Customizer.withDefaults()))
                .csrf(c -> c.disable())
                .sessionManagement(s -> s.sessionCreationPolicy(SessionCreationPolicy.STATELESS))
                .build();
    }
}
