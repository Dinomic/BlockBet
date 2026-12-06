# syntax=docker/dockerfile:1

# ---- build ----------------------------------------------------------------------------------------------
# The JDK stage compiles the code and regenerates the OpenAPI sources (`package` runs the generator).
# Tests are skipped here on purpose: CI runs them before the image is built, so the image is not slowed down
# by them and a test cannot fail a release that is already built.
FROM eclipse-temurin:25-jdk AS build
WORKDIR /workspace

# Copied first so the Maven wrapper layer is cached until the build files change.
COPY .mvn .mvn
COPY mvnw pom.xml ./
RUN chmod +x mvnw

COPY src src
# The cache mount keeps ~/.m2 between builds without putting it in the image.
RUN --mount=type=cache,target=/root/.m2 ./mvnw -B -DskipTests package \
    && cp target/blockbet-*.jar /workspace/app.jar

# ---- runtime --------------------------------------------------------------------------------------------
# JRE only: no compiler, no Maven, much smaller than the build stage.
FROM eclipse-temurin:25-jre
WORKDIR /app

# Do not run as root: a bug in the app should not own the container.
RUN useradd --system --uid 10001 --no-create-home --shell /usr/sbin/nologin blockbet
COPY --from=build --chown=blockbet:blockbet /workspace/app.jar /app/app.jar
USER blockbet

# Size the heap from the container's memory limit instead of a fixed -Xmx, and die on OutOfMemoryError so the
# orchestrator restarts the instance instead of leaving a half-working JVM behind the load balancer.
ENV JAVA_OPTS="-XX:MaxRAMPercentage=75 -XX:+ExitOnOutOfMemoryError"

EXPOSE 8080

# `exec` makes the JVM PID 1, so `docker stop` (SIGTERM) reaches Spring and it can shut down cleanly.
ENTRYPOINT ["sh", "-c", "exec java $JAVA_OPTS -jar /app/app.jar"]
