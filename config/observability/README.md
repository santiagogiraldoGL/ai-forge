# Observability (W01-E)

Module: `infra/compose/compose.observability.yaml`. Services: `log-socket-proxy`, `loki`, `alloy`, `dozzle`, `grafana`. No ports are published; Dozzle and Grafana join `edge` so Traefik can route them in Wave 02 (labels are present with `traefik.enable=false` until Authelia protection is wired).

| Service | Image (pinned) | Network | Persistence |
|---|---|---|---|
| log-socket-proxy | `wollomatic/socket-proxy:1.14.0` | app | none |
| loki | `grafana/loki:3.7.11` | app | `loki` volume at `/loki` (7-day retention) |
| alloy | `grafana/alloy:v1.22.0` | app | tmpfs positions (see gaps) |
| dozzle | `amir20/dozzle:v11.6.0` | app, edge | none |
| grafana | `grafana/grafana:13.2.7` | app, edge | `grafana` volume at `/var/lib/grafana` |

## Container log visibility: least-privilege approach

Dozzle and Alloy never mount the Docker socket. Only `log-socket-proxy` does, as a read-only bind, running as `65534:${FORGE_DOCKER_GID:-0}` with `cap_drop: ALL`, `no-new-privileges`, a read-only root filesystem and a 64 MB memory cap. (A `:ro` socket bind does not stop API writes; the proxy allowlist does.)

- Clients: `-allowfrom=dozzle,alloy`. Any other container on `app` gets HTTP 403 (checked by `test-log-labels.sh`).
- Methods and paths: GET only on `_ping, version, info, events, containers/json, containers/<id>/{json,logs,stats}` plus HEAD `_ping`. Everything else, including every POST/DELETE (create, exec, start, stop), is denied by default.
- Dozzle: `DOZZLE_REMOTE_HOST=tcp://log-socket-proxy:2375`; container actions stay disabled.
- Alloy: `discovery.docker` and `loki.source.docker` use `tcp://log-socket-proxy:2375`, restricted to the `ai-forge` Compose project via a label filter.
- Residual risk: read access to container logs and metadata (including env vars via inspect) for every container on the host. Secrets must not be logged (security contract). Agent containers must not share a network with the proxy: it is on `app` only and `allowfrom` limits callers by name. The watchdog exits the proxy if the socket disappears.

## Log source labels

Alloy attaches these Loki labels to every line: `log_source="docker"`, `forge_stack="ai-forge"`, `service` (Compose service), `container`, `compose_project`, plus optional `forge_plane` and `forge_run_id` taken from container labels `ai-forge.plane` and `ai-forge.run-id`. Agent-run containers should set `ai-forge.run-id`. It is a per-run value, so keep it for runs, not long-lived services.

## Dashboards

`grafana/dashboards/forge-service-health.json` (uid `forge-service-health`) is provisioned read-only into folder "AI Forge" together with the Loki datasource (uid `loki`). Panels: services emitting logs, error counts, log volume by service, recent errors, run-correlated logs.

## Loki readiness

The `grafana/loki` image has no shell, `wget` or `curl`, and the `loki` binary has no health flag, so the `loki` service defines no Docker healthcheck and `docker ps` never shows it as `healthy`. `alloy` and `grafana` depend on it with `condition: service_started`. Loki readiness is verified externally by probing `http://loki:3100/ready` (expects `ready`) from a probe container on the `ai-forge-app` network; `tests/smoke/observability` does this through the pinned curl probe image. Alloy retries pushes until Loki is ready, so start order is not a correctness issue.

## Required environment variables

Not yet in `.env.example`; the lead reconciles.

| Variable | Default | Purpose |
|---|---|---|
| `GRAFANA_ADMIN_PASSWORD` | none, required (`:?set in .env`); `just workshop` writes `admin` | Grafana admin password (deliberately weak, 127.0.0.1 only). Grafana applies it only when its volume is created; `scripts/seed/grafana.sh` resets it with `grafana cli admin reset-admin-password` when the login fails |
| `GRAFANA_ADMIN_USER` | `admin` | Grafana admin user |
| `FORGE_DOCKER_GID` | `0` | Group ID owning `/var/run/docker.sock` inside the Docker VM/host (Linux: `stat -c %g /var/run/docker.sock`). Docker Desktop works with `0` |
| `FORGE_HTTP_PORT` | `8080` | Used only for Grafana `root_url` |

## Validation and smoke tests

```bash
GRAFANA_ADMIN_PASSWORD=x docker compose -f infra/compose/compose.yaml -f infra/compose/compose.observability.yaml config --quiet
set -a; . ./.env; set +a
tests/smoke/observability/run-all.sh   # needs the stack running
```

Smoke tests reach services through an ephemeral pinned curl container on `ai-forge-app` (`FORGE_SMOKE_CURL_IMAGE`, default `curlimages/curl:8.11.1`). Each exits non-zero if a container is missing/unhealthy, an endpoint is unreachable, labels or the dashboard are absent, or the proxy does not return 403 to an unlisted client.

## Known uncertainties

- Image tags come from registry/release listings; confirm they pull on the target host.
- Healthcheck tooling was verified by running the images: Grafana has BusyBox `wget`, Alloy has `bash`, `grep` and `head`, Dozzle ships `/dozzle healthcheck`, and the socket proxy ships `./healthcheck`. Loki is the exception (see below).
- Whether `-allowfrom` hostnames resolve when the proxy starts before Dozzle/Alloy exist is not confirmed in the docs read; if the proxy rejects them, switch to the `app` subnet CIDR.
- Dozzle `healthcheck` semantics with remote hosts only are inferred from docs.
