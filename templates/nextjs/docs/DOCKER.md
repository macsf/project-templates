# Docker

This project was scaffolded for **{{DEPLOY_SCHEME}}**.

Production uses `main` and `docker-compose.yml`. Create the staging branch before configuring its service. Staging uses `staging` and
`docker-compose.staging.yml` when configured. Keep credentials, databases, domains,
and persistent storage separate. Workflows use GitHub environments `production`
and `staging`; configure branch protection for each. If workflows were omitted at scaffold time, deploy manually. A deployment request succeeds
when the provider accepts it; check the provider logs for completion.
<!-- @if hostinger -->
The Hostinger Compose file carries Traefik labels. Do not add them to a platform that injects its own.
<!-- @endif -->

Local day-to-day work stays on the host (`pnpm dev`). Docker is for smoke tests
and production.

## Layout

| Path | Role |
| --- | --- |
| `Dockerfile` | Multi-stage Node {{NODE_VERSION}} build; migrate-then-serve |
<!-- @if hostinger -->
| Provider Compose file (see branch mapping above) | Hostinger + Traefik (GHCR pull, loopback ports, labels) |
<!-- @endif -->
<!-- @if dokploy -->
| Provider Compose file (see branch mapping above) | Dokploy / Coolify / generic (build, expose) |
| `docker-compose.override.yml` | Local ports (`127.0.0.1:8080`), included when the default Compose file builds locally |
<!-- @endif -->
| `docker/entrypoint.sh` | `HOST_UID`/`HOST_GID` drop, then `prisma migrate deploy` unless `RUN_MIGRATIONS=false` |
| `.dockerignore` | Keeps context small; never bakes `.env` |

Container port is always **8080**. The app image does not run a database.

<!-- @if postgres -->
With PostgreSQL, it stays **external** (installed on the VPS host). Never start a database
container in this stack. Containers reach it over TCP with scram auth through
`host.docker.internal` (`extra_hosts: host-gateway`). Do not use a unix socket:
peer auth fails.

On the VPS:

- `postgresql.conf`: `listen_addresses = 'localhost,172.17.0.1'` (the docker0 bridge IP)
- `pg_hba.conf`: `host  <db>  <user>  172.16.0.0/12  scram-sha-256`
- `DATABASE_URL=postgresql://USER:PASSWORD@host.docker.internal:5432/<db>?sslmode=disable`
  (URL-encode special characters in the password; never expose 5432 publicly)

<!-- @endif -->
<!-- @if mysql -->
With MySQL, it stays **external** (installed on the VPS host). Never start a database
container in this stack. Containers reach it over TCP through
`host.docker.internal` (`extra_hosts: host-gateway`).

On the VPS:

- `my.cnf`: make the server listen on the docker0 bridge IP, `bind-address = 127.0.0.1,172.17.0.1`
  (MySQL 8.0.13+; MariaDB takes one address, so use `0.0.0.0` and close the port in the firewall)
- Grant the app user from the Docker network: `CREATE USER 'app'@'172.16.%' IDENTIFIED BY '...'`
- `DATABASE_URL=mysql://USER:PASSWORD@host.docker.internal:3306/<db>`
  (URL-encode special characters in the password; never expose 3306 publicly)

<!-- @endif -->

<!-- @if hostinger -->
## Hostinger

GitHub Actions builds `ghcr.io/<owner>/<repo>:<sha>` and `:latest` for production (`staging-<sha>` and `staging-latest` for staging), then
`hostinger/deploy-on-vps@v2` deploys this compose file.

Three credentials, easy to mix up:

| What | Where | Why |
|---|---|---|
| Hostinger API key + VM ID | GitHub environment `production` or `staging` | The deploy action talks to Hostinger |
| VPS SSH deploy key | GitHub **Settings → Deploy keys** | Docker Manager clones the repo (compose file) |
| GHCR login on the VPS | `docker login ghcr.io` on the box | Pulls the private image (not the deploy key) |

### First deploy

1. Traefik on the VPS: host networking, Docker provider, cert resolver
   (`TRAEFIK_CERTRESOLVER`, usually `letsencrypt`). Shared across apps.
2. `docker login ghcr.io` on the VPS (`read:packages` PAT, or public package).
3. GitHub **Settings → Environments → New**: name it `production` or `staging`.
   Secrets go **here**, not at repo level.
4. **Settings → Deploy keys**: add the VPS SSH public key (read-only is enough).
5. DNS: `TRAEFIK_HOST` A record → the VPS. Unique loopback `PORT` per app on this box.
6. Google Cloud: authorized redirect `https://<TRAEFIK_HOST>/api/auth/callback/google`.
7. Commit Prisma migration files (entrypoint runs `prisma migrate deploy`).
8. Push to the configured branch (deployment gate checks commit subjects and `[skip deploy]`), or run
   the corresponding deployment workflow by hand. The manual trigger bypasses the commit-message gate. CI must pass first.

Hostinger project names are `{{PROJECT_NAME}}` for production and `{{PROJECT_NAME}}-staging` for staging. Use distinct ports and Traefik router names.
Compose **pulls** `APP_IMAGE`. There is no `build:` key. Publish on `127.0.0.1` only.

<!-- @if sqlite -->
SQLite bind-mount `./data` lands at `/docker/{{PROJECT_NAME}}/data/` on the VPS.

<!-- @endif -->
Import from the split env files (fill in, drop blank lines):

```bash
cp .env.vars.example /tmp/{{PROJECT_NAME}}.vars
cp .env.secrets.example /tmp/{{PROJECT_NAME}}.secrets
gh variable set -f /tmp/{{PROJECT_NAME}}.vars --env production --repo <owner>/{{PROJECT_NAME}}
gh secret set -f /tmp/{{PROJECT_NAME}}.secrets --env production --repo <owner>/{{PROJECT_NAME}}
rm /tmp/{{PROJECT_NAME}}.vars /tmp/{{PROJECT_NAME}}.secrets
```

### GitHub environment `production` or `staging`

| Kind | Name | Purpose |
| --- | --- | --- |
| Secret | `HOSTINGER_API_KEY` | Hostinger API |
| Variable | `HOSTINGER_VM_ID` | Target VPS |
| Variable | `TRAEFIK_HOST` | Public hostname |
| Variable | `TRAEFIK_ROUTER` / `TRAEFIK_ENTRYPOINT` / `TRAEFIK_CERTRESOLVER` | Traefik labels |
| Variable | `PORT` | Host loopback port (default 8080) |
| Variable | `HOST_UID` / `HOST_GID` | Container user (default 0) |
| Secret | `DATABASE_URL` | Prisma connection string |
| Secret | `NEXTAUTH_SECRET` | NextAuth JWT secret |
| Variable | `GOOGLE_CLIENT_ID` | Google OAuth client id |
| Secret | `GOOGLE_CLIENT_SECRET` | Google OAuth client secret |
| Variable | `ALLOWED_GOOGLE_DOMAIN` | Optional login domain restriction |
| Secret | `ALLOWED_USERS` | Optional email allow list |

<!-- @endif -->
<!-- @if dokploy -->
## Compose platform

The platform clones the configured branch and builds `Dockerfile`.
<!-- @if dokploy-api -->
For a Dokploy target, GitHub Actions validates the selected branch and requests a deployment through the API.
<!-- @endif -->
For a manually configured Compose target, configure deployment in the platform.

1. Create a separate Compose service for each selected environment. Production uses branch `main` and path `docker-compose.yml`. Staging uses branch `staging` and path `docker-compose.staging.yml`.
2. Set secrets and variables in the Environment tab (same names as `.env.secrets.example` / `.env.vars.example`).
3. Domains tab: service `web`, container port `8080`, HTTPS on.
<!-- @if dokploy-api -->
4. For Dokploy targets, disable Auto Deploy in Dokploy. In GitHub Settings → Environments, create the corresponding `production` or `staging` environment. Set variables `DOKPLOY_URL` (instance origin) and `DOKPLOY_COMPOSE_ID` (service ID), and secret `DOKPLOY_API_KEY`. GitHub Actions calls `/api/compose.deploy` after CI passes. Check deployment logs in Dokploy for completion. The API deploys the current tip of the configured branch.
<!-- @endif -->
<!-- @if sqlite -->
5. SQLite must use the environment-specific named volume (production `{{PROJECT_NAME}}-data`, staging `{{PROJECT_NAME}}-staging-data`). Do not bind-mount
   `./data` on Dokploy (it recreates the compose directory every deploy).
<!-- @endif -->
6. Local: `DATA_DIR=./data docker compose up -d` (override publishes 8080).

<!-- @endif -->
## Local smoke

```bash
# Create and commit an initial Prisma migration first:
pnpm prisma:migrate

docker compose build
docker compose up -d
curl -s http://127.0.0.1:8080/api/health
```

<!-- @if hostinger -->
Hostinger compose locally:

```bash
docker build -t {{PROJECT_NAME}}:local .
APP_IMAGE={{PROJECT_NAME}}:local docker compose up
```

<!-- @endif -->
## Entrypoint

Starts as root, drops to `HOST_UID`:`HOST_GID` when those are non-zero, chowns
`/data`, runs `prisma migrate deploy` (skipped when `RUN_MIGRATIONS=false`), then `next start`. Commit migration files
before the first deploy or the container will exit.

## Out of scope

<!-- @if postgres -->
- PostgreSQL inside Compose
<!-- @endif -->
<!-- @if mysql -->
- MySQL inside Compose
<!-- @endif -->
- Docker required for local `pnpm` development
- pm2 inside the container
