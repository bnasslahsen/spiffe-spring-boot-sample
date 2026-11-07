package io.github.springbootspiffe.demo;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;

/** Demo workload: no SPIFFE code beyond the controllers below; identity comes entirely from the starter. */
@SpringBootApplication
public class SpiffeDemoApplication {

	public static void main(String[] args) {
		SpringApplication.run(SpiffeDemoApplication.class, args);
	}
}
