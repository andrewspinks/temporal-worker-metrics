# Build stage
FROM gradle:8.12-jdk21 AS builder
WORKDIR /app
# Cache dependencies separately from source
COPY build.gradle.kts settings.gradle.kts ./
RUN gradle dependencies --no-daemon -q
COPY src ./src
RUN gradle shadowJar --no-daemon -q

# Runtime stage
FROM eclipse-temurin:21-jre-alpine
WORKDIR /app
COPY --from=builder /app/build/libs/signal-aggregator.jar app.jar

# Default JVM options — override via JAVA_OPTS env var
ENV JAVA_OPTS="-Xms64m -Xmx256m -XX:+UseG1GC -XX:MaxGCPauseMillis=200"

ENTRYPOINT ["sh", "-c", "exec java $JAVA_OPTS -jar app.jar \"$@\"", "--"]
# Default mode is 'worker'; override with CMD ["starter"] or MODE=starter env var
CMD ["worker"]
