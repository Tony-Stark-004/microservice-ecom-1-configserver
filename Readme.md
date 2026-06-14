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
# Replace <your-password> with a strong password — store it in .env as JKS_PASSWORD and JKS_SECRET
keytool -genkeypair -alias configserver -keyalg RSA -keysize 2048 \
  -storetype PKCS12 \
  -keystore src/main/resources/configserver.jks \
  -validity 3650 \
  -storepass <your-password> \
  -keypass <your-password> \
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

## Getting Started

### Workspace Layout

Clone **all repos into the same parent folder** — the deploy repo's `docker-compose.yml` and override file use relative paths between siblings.

```
ecom/                        ← create this folder, clone everything inside
├── ecom-deploy/             ← orchestration hub (docker-compose, Jenkins, observability)
├── configserver/            ← YOU ARE HERE  ✦
├── servicediscovery/
├── user/
├── product/
├── order/
├── notification/
└── apigateway/
```

### Step 1 — Clone all repos

```bash
mkdir ecom && cd ecom

git clone https://github.com/<you>/microservice-ecom-0-deploy.git     ecom-deploy
git clone https://github.com/<you>/microservice-ecom-1-configserver.git  configserver
git clone https://github.com/<you>/microservice-ecom-2-servicediscovery.git servicediscovery
git clone https://github.com/<you>/microservice-ecom-3-apigateway.git   apigateway
git clone https://github.com/<you>/microservice-ecom-4-user.git         user
git clone https://github.com/<you>/microservice-ecom-5-product.git      product
git clone https://github.com/<you>/microservice-ecom-6-order.git        order
git clone https://github.com/<you>/microservice-ecom-7-notification.git notification
```

### Step 2 — Run the full stack (recommended)

The easiest way is to run everything via Docker Compose from `ecom-deploy/`:

```bash
cd ecom-deploy
cp .env.example .env        # fill in all <REQUIRED> values
docker compose up --build   # builds all 7 service images from source
```

See `ecom-deploy/README.md` for the complete step-by-step guide including Keycloak setup.

---

### Run Config Server standalone (without Docker)

Use this when you want to develop or debug the config server in isolation.

#### Step 3 — Set up environment

```bash
cd configserver
cp .env.example .env
```

Edit `.env` and fill in:

| Variable | Value |
|---|---|
| `RABBITMQ_HOST` | `localhost` (or your RabbitMQ host) |
| `RABBITMQ_USERNAME` | `guest` |
| `RABBITMQ_PASSWORD` | `guest` |
| `JKS_PASSWORD` | Password used when `configserver.jks` was generated |
| `JKS_SECRET` | Same as `JKS_PASSWORD` for self-signed keystores |

#### Step 4 — Prerequisites

Config Server only needs **RabbitMQ** running (for Spring Cloud Bus).  
Start it with Docker:

```bash
docker run -d --name rabbitmq -p 5672:5672 -p 15672:15672 rabbitmq:3-management
```

#### Step 5 — Start Config Server

```bash
./mvnw spring-boot:run
```

#### Step 6 — Verify it's serving config

```bash
curl http://localhost:8079/user-service/default    | jq
curl http://localhost:8079/product-service/default | jq
curl http://localhost:8079/gateway-service/default | jq
curl http://localhost:8079/order-service/default   | jq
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
