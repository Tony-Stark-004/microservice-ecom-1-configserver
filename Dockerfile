# syntax=docker/dockerfile:1.7

##
## Build stage
##
FROM maven:3.9.9-eclipse-temurin-21 AS build
WORKDIR /workspace

COPY pom.xml ./
RUN --mount=type=cache,target=/root/.m2 \
    mvn -B -ntp dependency:go-offline

COPY src ./src

RUN --mount=type=cache,target=/root/.m2 \
    mvn -B -ntp clean package -DskipTests

##
## Runtime stage
##
FROM eclipse-temurin:21-jre-jammy
WORKDIR /app

RUN apt-get update \
  && apt-get install -y --no-install-recommends curl ca-certificates \
  && groupadd --system spring \
  && useradd --system --gid spring spring \
  && rm -rf /var/lib/apt/lists/*

COPY --from=build /workspace/target/configserver-*.jar /app/app.jar

EXPOSE 8079

ENV JAVA_OPTS="-XX:MaxRAMPercentage=75.0 -XX:InitialRAMPercentage=25.0"

HEALTHCHECK --interval=15s --timeout=5s --start-period=40s --retries=5 \
  CMD curl -fsS http://localhost:8079/actuator/health | grep '"status":"UP"' || exit 1

RUN mkdir -p /var/log/services && chown spring:spring /var/log/services

USER spring:spring

ENTRYPOINT ["sh","-c","exec java $JAVA_OPTS -jar /app/app.jar"]
