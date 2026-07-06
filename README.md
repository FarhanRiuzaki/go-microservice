# Go Microservices Platform

![Go](https://img.shields.io/badge/Go-1.25-00ADD8?logo=go&logoColor=white)
![Kong](https://img.shields.io/badge/Gateway-Kong-003459?logo=kong)
![NATS](https://img.shields.io/badge/Messaging-NATS-27AAE1)
![Prometheus](https://img.shields.io/badge/Monitoring-Prometheus%20%2B%20Grafana-E6522C?logo=prometheus)
![CI](https://img.shields.io/badge/CI-per--service%20pipelines-2088FF?logo=githubactions&logoColor=white)

Production-grade Go microservices behind a Kong API Gateway — with NATS
request/reply between services, database-per-service, gateway-level health
checks and circuit breaking, a full observability stack, and per-service CI/CD.

I use this repository as a working reference for how I think production
microservices should be built and operated: **small hardened images, no secrets
baked into artifacts, health checks at every layer, metrics before incidents,
and pipelines that only build what changed.**

## Engineering Highlights

Things I engineered on top of the base architecture (see [Credits](#credits)),
each verifiable in the commit history:

| Area | What I did | Result |
|---|---|---|
| **Container builds** | Multi-stage Dockerfiles (golang builder → alpine runtime), dependency-layer caching, fixed non-reproducible builds (`go.sum` was excluded from build context) | Image size **1.46 GB → ~90 MB (−94%)**; code-only rebuilds in seconds |
| **Supply-chain hygiene** | No secrets in images: `.env.example` baked as placeholder, real config injected at runtime; RSA keys mounted read-only, never copied into layers | Images are safe to push to a public registry |
| **Gateway resilience** | Kong upstreams with **active health checks** (probing each service's `/health`) and **passive circuit breakers** (consecutive 5xx/timeouts eject the target) | Dead services are removed from rotation in ~10s; clients fail fast instead of hanging |
| **Observability** | Prometheus scraping Kong (status listener) and NATS (exporter); Grafana auto-provisioned with an overview dashboard: upstream health, request rate, p95 latency, status codes, NATS msg rate | One dashboard answers "is anything degrading?" before users report it |
| **Gateway operations** | Kong Manager GUI enabled (read-only under DB-less declarative config); prometheus plugin with upstream-health metrics; CLI health checker (`.tools/kong-health.sh`) | Route/upstream state is inspectable, config stays version-controlled |
| **CI/CD** | Per-service GitHub Actions with **path filters** — a change in `blog_service/**` builds only blog. PRs run build+vet+test; merges to main also push images to ghcr tagged `sha` + `latest` | Monorepo with independent service lifecycles |

## Architecture

```
                        ┌──────────────────────────────────────────────┐
                        │                Docker network                │
                        │                                              │
 Client ──► Kong :8000 ─┼─► auth-service ──► PostgreSQL ── Redis       │
            │           │        ▲                                     │
            │ API-key   │        │ NATS request/reply                  │
            │ plugin    │        │ (authn / authz / profile)           │
            │ (Go)      │        ▼                                     │
            └───────────┼─► blog-service ──► MongoDB ───── Redis       │
                        │                                              │
                        │  NATS :4222 ◄── prometheus-nats-exporter     │
                        │  Prometheus :9090 ──► Grafana :3000          │
                        └──────────────────────────────────────────────┘
```

**Design decisions and their reasoning:**

- **Kong as the single entry point** — services expose no external ports.
  Cross-cutting concerns (API-key validation via a custom Go plugin, routing,
  health-based load balancing) live at the edge, not duplicated per service.
- **NATS request/reply for east-west traffic** — blog-service holds no user
  data; it asks auth-service over NATS (`auth.authentication`,
  `auth.authorization`) and waits synchronously. Right tool for
  "answer me now" calls; an event log (JetStream/Kafka) would be the tool for
  async pipelines.
- **Database per service** — auth owns PostgreSQL (relational identity data,
  ACID), blog owns MongoDB (document-shaped content). No service reads
  another's database; the API/message contract is the only integration point.
- **DB-less declarative Kong** — `kong/kong.yml` is the reviewable,
  version-controlled source of truth; no config drift between environments.

## Stack

| Component | Technology |
|---|---|
| Language | Go 1.25 |
| HTTP framework | [goserve v2](https://github.com/afteracademy/goserve) (on Gin) |
| API Gateway | Kong 3.9 + custom Go plugin (API-key verification) |
| Inter-service messaging | NATS (request/reply, service discovery) |
| Databases | PostgreSQL (auth) · MongoDB (blog) · Redis (cache, per service) |
| Observability | Prometheus · Grafana · Kong status metrics · NATS exporter |
| Auth | JWT (RSA) access/refresh tokens, role-based authorization |
| CI/CD | GitHub Actions (path-filtered per service) → ghcr.io |

## Quick Start

Prerequisites: Docker + Docker Compose.

```bash
git clone https://github.com/FarhanRiuzaki/go-microservice.git
cd go-microservice

# 1. Generate RSA keys for JWT signing (not committed by design)
go run .tools/rsa/keygen.go

# 2. Create env files from templates
go run .tools/copy/envs.go

# 3. Start everything
docker compose up -d --build
```

### Access points

| Endpoint | URL | Notes |
|---|---|---|
| **API (Kong Gateway)** | http://localhost:8000 | `/auth/*`, `/blog/*` |
| Kong Admin API | http://localhost:8001 | `curl :8001/upstreams/blog_upstream/health` |
| Kong Manager (GUI) | http://localhost:8002 | read-only (DB-less mode) |
| **Grafana** | http://localhost:3000 | dashboard: *GoMicro Overview* |
| Prometheus | http://localhost:9090 | targets: kong, nats |
| NATS monitoring | http://localhost:8222 | `/varz`, `/connz` |

### Verify the system

```bash
# service health through the gateway
curl http://localhost:8000/auth/health
curl http://localhost:8000/blog/health

# upstream health as Kong sees it
.tools/kong-health.sh

# live services registered on NATS
docker run --rm --network gomicro_gomicro-network natsio/nats-box \
  nats micro list -s nats://nats:4222
```

### Load-balanced variant

```bash
docker compose -f docker-compose-load-balanced.yml up --build
```

Two instances of each service behind Kong upstreams with health-checked
round-robin.

## Request Flows

**North-south (client → service):**

```
Client → Kong :8000 → API-key plugin (Go) → route by path → service → response
```

**East-west (service → service):** blog-service receives a request carrying a
JWT. It does not validate tokens itself — it sends the token over NATS to
auth-service and gets back the user (or an error). Authorization (role checks)
works the same way. Each service decides which of its endpoints are public,
authenticated, or role-restricted, while user management stays centralized.

**Failure behavior:** if a service dies, Kong's active probe marks the
upstream unhealthy within seconds and stops routing to it (fail fast).
The passive circuit breaker does the same based on real traffic
(consecutive 5xx/timeouts). Restart policy brings the container back;
when probes pass again the target re-enters rotation automatically.

## Project Structure

```
├── auth_service/            # identity: signup/signin, JWT, roles, API keys
│   ├── api/<feature>/       #   controller / service / dto / model per feature
│   ├── startup/             #   wiring: server, module (DI), migrations
│   ├── migrations/          #   PostgreSQL schema migrations
│   └── Dockerfile           #   multi-stage: builder → alpine (~90MB)
├── blog_service/            # content: blogs, authors, editorial workflow
│   ├── api/<feature>/
│   ├── startup/             #   + Mongo index bootstrap
│   └── Dockerfile
├── kong/
│   ├── kong.yml             # declarative config: routes, upstreams, health checks
│   └── apikey_auth_plugin/  # custom Kong plugin written in Go
├── monitoring/
│   ├── prometheus.yml       # scrape config (kong, nats-exporter)
│   └── grafana/             # auto-provisioned datasource + dashboard
├── .github/workflows/       # per-service CI with path filters
├── .tools/                  # keygen, env bootstrap, kong-health.sh
└── docker-compose.yml       # full stack: services, DBs, NATS, monitoring
```

Each service follows the same internal layout — `api/<feature>/{controller,service,dto,model}`
with dependencies wired explicitly in `startup/module.go` (constructor
injection, interfaces for testability).

## Code Tour

The pattern for a controller that serves both HTTP and NATS
(`auth_service/api/auth/controller.go`):

```go
// HTTP endpoints for clients (mounted under Kong route)
func (c *controller) MountRoutes(group *gin.RouterGroup) {
    group.POST("/signup/basic", c.signUpBasicHandler)
    group.POST("/signin/basic", c.signInBasicHandler)
}

// NATS endpoints other services can call
func (c *controller) MountNats(group micro.NatsGroup) {
    group.AddEndpoint("authentication", micro.NatsHandlerFunc(c.authenticationHandler))
    group.AddEndpoint("authorization", micro.NatsHandlerFunc(c.authorizationHandler))
}
```

And the consuming side — blog-service calling auth over NATS with a typed
request/reply (`blog_service/api/auth/service.go`):

```go
func (s *service) Authenticate(token string) (*message.User, error) {
    msg := message.NewText(token)
    return micro.RequestNats[message.Text, message.User](
        s.natsClient, "auth.authentication", msg)
}
```

The NATS topic is `<service-name>.<endpoint>` — service names come from env
(`NATS_SERVICE_NAME`), which also powers NATS service discovery
(`nats micro list`).

## CI/CD

Each service has its own workflow triggered **only by changes under its path**:

- Pull request → `go build` + `go vet` + `go test`
- Merge to `main` → additionally build the Docker image and push to
  `ghcr.io/<repo>/<service>` tagged with the commit SHA and `latest`

One repository, independent deploy lifecycles — a change to `blog_service/`
never rebuilds or redeploys auth.

## Credits

The base architecture (goserve framework usage, auth/blog domain split, Kong
API-key plugin concept) comes from
[afteracademy/gomicro](https://github.com/afteracademy/gomicro) by Janishar Ali
(Apache 2.0) — an excellent reference implementation. This repository is my
substantially modified fork: re-modularized import paths, hardened container
builds, gateway health checking and circuit breaking, the full monitoring
stack, per-service CI/CD, and operational tooling. See
[Engineering Highlights](#engineering-highlights) and the commit history for
the delta.

## License

Apache License 2.0 — see [LICENSE](LICENSE).
