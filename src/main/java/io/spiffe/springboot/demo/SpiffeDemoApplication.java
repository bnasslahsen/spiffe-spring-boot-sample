package io.spiffe.springboot.demo;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;

/** Demo workload: no SPIFFE code beyond the controllers below; identity comes entirely from the starter. */
@SpringBootApplication
public class SpiffeDemoApplication {

    /**
     * Starts the demo workload.
     *
     * @param args the command-line arguments, passed through to Spring Boot
     */
    public static void main(String[] args) {
        SpringApplication.run(SpiffeDemoApplication.class, args);
    }
}
