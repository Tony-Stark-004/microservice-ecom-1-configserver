# Config Server

> Central configuration hub for the e-commerce microservices platform.  
> Every service fetches its configuration from here on startup — and can reload it live without a restart.

---

## Why This Service Exists

In a microservices system, every service needs configuration: database URLs, RabbitMQ credentials, Eureka addresses, Zipkin endpoints, logging paths.  
Without a config server, you'd have to update each service's `application.yaml` individually and redeploy every time something changes.

**Config Server solves this by being the single source of truth for all configuration.**  
Change one file here → all services pick it up via live refresh. No redeployment needed.

---

## Role in the System

```
┌──────────────────────────────────────────────────────────┐
│                  CONFIG SERVER  :8079                    │
│                                                          │
│  src/main/resources/config/  (bundled in JAR)            │
│    ├── gateway-service.yml                               │
│    ├── user-service.yml                                  │
│    ├── product-service.yml                               │
│    └── order-service.yml                                 │
└──────────────┬───────────────────────────────────────────┘
               │  serves config on startup (HTTP pull)
    ┌──────────┼───────────┬────────────┐
    ▼          ▼           ▼            ▼
 Gateway   User Svc   Product Svc   Order Svc

               │  live refresh broadcast
               ▼
         RabbitMQ  (Spring Cloud Bus)
    ┌──────────┬───────────┬────────────┐
    ▼          ▼           ▼            ▼
 Gateway   User Svc   Product Svc   Order Svc
          (all hot-reload without restart)
```

**On startup:** each service calls `GET http://configserver:8079/{service-name}/default` and merges the response into its own environment.

**Live refresh:** POST to any service's `/actuator/busrefresh` → Config Server broadcasts a refresh event over RabbitMQ → **all services hot-reload config without restarting**.

---

## Tech Stack

| Package | Purpose | Why This Choice |
|---|---|---|
| `spring-cloud-config-server` | Serves config files to all client services over HTTP | Industry-standard Spring Cloud pattern; supports Git, JDBC, and classpath backends |
| `spring-cloud-starter-bus-amqp` | Broadcasts config-refresh events over RabbitMQ | Allows live config reload across all services with a single API call |
| `spring-boot-starter-actuator` | `/actuator/health`, `/actuator/prometheus` | Required for Docker healthchecks and Prometheus metrics scraping |
| `spring-boot-starter-jdbc` + `postgresql` | Optional JDBC backend (config stored in DB) | Kept for future extensibility; currently using `native` (classpath) profile |
| `micrometer-tracing-bridge-brave` + `zipkin-reporter-brave` | Distributed tracing | Config fetch requests appear in Zipkin traces alongside downstream service calls |

---

## Config Files Served

Each file lives in `src/main/resources/config/` and is packaged into the JAR (`classpath:/config`).

| File | Consumed By | Key Config It Provides |
|---|---|---|
| `gateway-service.yml` | API Gateway | Keycloak issuer-uri, Eureka URL, Zipkin endpoint, Resilience4j circuit breaker settings |
| `user-service.yml` | User Service | MongoDB URI, RabbitMQ, Eureka, Zipkin, Keycloak admin URL |
| `product-service.yml` | Product Service | PostgreSQL datasource (via env vars), RabbitMQ, Eureka, log path |
| `order-service.yml` | Order Service | PostgreSQL datasource, RabbitMQ, Spring Cloud Stream bindings, Resilience4j config |

### Why `classpath:/config` and not Git?

Config files are bundled inside the JAR so:
- No external Git dependency at runtime (no SSH keys / tokens needed in the container)
- Simpler Docker setup
- Tradeoff: config changes require a rebuild (acceptable for this project)

In production you would switch to a Git backend so config changes don't require an image rebuild.

---

## Encryption

This service ships a JKS keystore (`configserver.jks`) for encrypting sensitive config values.  
Any value prefixed with `{cipher}` is decrypted **before** being served to the client service.

```yaml
# Stored in user-service.yml:
spring.datasource.password: '{cipher}AQBx...'

# Client receives it already decrypted — it never sees the ciphertext
```

**To encrypt a value:**
```bash
curl -X POST http://localhost:8079/encrypt -d 'my-secret-password'
```

**Regenerate the keystore:**
```bash
keytool -genkeypair -alias configserver -keyalg RSA -keysize 2048 \
  -storetype PKCS12 \
  -keystore src/main/resources/configserver.jks \
  -validity 3650 \
  -storepass ConfigServer2026Secure \
  -keypass ConfigServer2026Secure \
  -dname "CN=YourName, OU=YourOrg, O=YourOrg, L=City, ST=State, C=IN"
```

---

## Live Config Refresh Flow

```
1.  Edit a config file (e.g. product-service.yml)
2.  Rebuild + push configserver image (since config is bundled in JAR)
3.  Restart configserver container

OR — for values controlled by env vars (no rebuild needed):

1.  Update the env var value on the deploy server
2.  POST http://<any-service>:port/actuator/busrefresh
3.  Config Server broadcasts refresh event over RabbitMQ
4.  All subscribed services reload @RefreshScope beans instantly
```

---

## Environment Variables

| Variable | Default | Description |
|---|---|---|
| `RABBITMQ_HOST` | `localhost` | RabbitMQ host for Spring Cloud Bus |
| `RABBITMQ_PORT` | `5672` | RabbitMQ AMQP port |
| `RABBITMQ_USERNAME` | `guest` | RabbitMQ username |
| `RABBITMQ_PASSWORD` | `guest` | RabbitMQ password |
| `RABBITMQ_VHOST` | `/` | RabbitMQ virtual host |
| `SPRING_AUTOCONFIGURE_EXCLUDE` | _(not set)_ | Set to `org.springframework.boot.autoconfigure.jdbc.DataSourceAutoConfiguration` when JDBC backend is not needed (Docker) |

---

## Running Locally

```bash
cd configserver
cp .env.example .env
./mvnw spring-boot:run
```

Verify it's serving config:
```bash
curl http://localhost:8079/user-service/default    | jq
curl http://localhost:8079/product-service/default | jq
curl http://localhost:8079/gateway-service/default | jq
```

| Endpoint | Description |
|---|---|
| `GET /{service-name}/default` | Fetch config for a service |
| `POST /actuator/busrefresh` | Trigger live refresh across all services |
| `POST /encrypt` | Encrypt a plain-text value |
| `POST /decrypt` | Decrypt a `{cipher}` value |
| `GET /actuator/health` | Health check |

---

## Port

| Port | Purpose |
|---|---|
| `8079` | HTTP — config serving + actuator |

---

## Portfolio Notes

This service demonstrates:
- **Centralised configuration management** — Spring Cloud Config Server pattern
- **Live config propagation** — Spring Cloud Bus over RabbitMQ (no service restarts)
- **Encryption at rest** — JKS keystore, `{cipher}` prefix pattern
- **12-Factor App** — configuration fully separated from application code
- **Docker-first design** — `classpath:/config` works identically locally and in containers
