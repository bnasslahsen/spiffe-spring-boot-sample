# The sample app's image, built from source so the demo needs no local JDK. The starter comes from the Maven Central
# snapshot repository (-U: always the latest one, even with a warm cache).
FROM eclipse-temurin:17-jdk AS build
WORKDIR /src
COPY .mvn .mvn
COPY mvnw pom.xml ./
COPY src src
# maven.test.skip: the tests are neither compiled nor run here. The retries ride out Maven Central's HTTP 429 answers.
RUN --mount=type=cache,target=/root/.m2 ./mvnw -B -ntp -U -Dmaven.test.skip=true \
        -Daether.connector.http.retryHandler.count=8 -Daether.connector.http.retryHandler.interval=10000 \
        package && cp target/spiffe-spring-boot-sample-*.jar /app.jar

FROM eclipse-temurin:17-jre
COPY --from=build /app.jar /app/app.jar
EXPOSE 8443 8081
ENTRYPOINT ["java", "-XX:MaxRAMPercentage=60", "-jar", "/app/app.jar"]
