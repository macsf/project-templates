# Docker

This project was scaffolded for **{{DEPLOY_SCHEME}}**.

## Environment setup

Configure only the environments selected during scaffolding.

| Environment | Git branch | Compose path | GitHub environment | Workflow |
| --- | --- | --- | --- | --- |
| Production | `main` | `docker-compose.yml` | `production` | `deploy-production.yml` |
| Staging | `staging` | `docker-compose.staging.yml` | `staging` | `deploy-staging.yml` |

1. Push the repository to GitHub. If staging is enabled, create and push the `staging` branch.
2. In GitHub **Settings → Environments**, create each enabled environment and restrict it to its corresponding branch.
3. Prepare a separate domain, database, application secrets and storage for each environment.
4. Follow the provider setup below for each environment.
5. Commit the migration files before deploying. In GitHub **Actions**, select the corresponding deployment workflow, choose **Run workflow**, and select the matching branch.
6. Check the provider deployment logs and visit `https://<environment-domain>/api/health`. A successful GitHub deployment job confirms acceptance of the request by the provider.

Subsequent pushes to the configured branches trigger deployment after CI passes. The commit-message gate skips pushes containing `[skip deploy]` or consisting entirely of `chore`, `ci`, `docs`, `test` or `build` commits. Manual runs bypass the commit-message gate and still run CI. If CI/CD was omitted during scaffolding, deploy from the provider dashboard.

<!-- @if hostinger -->
The Hostinger Compose file carries Traefik labels. Do not add them to a platform that injects its own.
<!-- @endif -->

Local day-to-day work stays on the host (`pnpm dev:all`). Docker is for smoke
tests and production. Express serves the Vite `dist/` SPA and `/api/*`.

<!-- @if hostinger -->
<!-- @if postgres -->
PostgreSQL stays **external** (installed on the VPS host). Never start a database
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
MySQL stays **external** (installed on the VPS host). Never start a database
container in this stack. Containers reach it over TCP through
`host.docker.internal` (`extra_hosts: host-gateway`).

On the VPS:

- `my.cnf`: make the server listen on the docker0 bridge IP, `bind-address = 127.0.0.1,172.17.0.1`
  (MySQL 8.0.13+; MariaDB takes one address, so use `0.0.0.0` and close the port in the firewall)
- Grant the app user from the Docker network: `CREATE USER 'app'@'172.16.%' IDENTIFIED BY '...'`
- `DATABASE_URL=mysql://USER:PASSWORD@host.docker.internal:3306/<db>`
  (URL-encode special characters in the password; never expose 3306 publicly)
<!-- @endif -->

<!-- @endif -->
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
<!-- @if prisma -->
| `docker/entrypoint.sh` | `HOST_UID`/`HOST_GID` drop, then `prisma migrate deploy` unless `RUN_MIGRATIONS=false` |
<!-- @endif -->
<!-- @if pg -->
| `docker/entrypoint.sh` | `HOST_UID`/`HOST_GID` drop, then `node scripts/db-migrate.mjs up` unless `RUN_MIGRATIONS=false` |
<!-- @endif -->
| `.dockerignore` | Keeps context small; never bakes `.env` |

Container port is always **8080**. `VITE_*` values are Docker build-args (baked
into the SPA). Use `VITE_API_BASE_URL=/api` so the UI talks same-origin.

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
6. Google Cloud: authorized JavaScript origin `https://<TRAEFIK_HOST>` (GIS; no redirect URI).
<!-- @if prisma -->
7. Commit Prisma migration files (entrypoint runs `prisma migrate deploy`).
<!-- @endif -->
<!-- @if pg -->
7. Commit `db/migrations` (entrypoint runs `node scripts/db-migrate.mjs up`).
<!-- @endif -->
8. Push to the configured branch (deployment gate checks commit subjects and `[skip deploy]`), or run
   the corresponding deployment workflow by hand. The manual trigger bypasses the commit-message gate. CI must pass first.

Hostinger project names are `{{PROJECT_NAME}}` for production and `{{PROJECT_NAME}}-staging` for staging. Use distinct ports and Traefik router names.
Compose **pulls** `APP_IMAGE`. There is no `build:` key. Publish on `127.0.0.1` only.

Import the relevant Hostinger and application values from the split example files (fill in, drop blank lines, and use separate values for each environment). The following example imports production values. For staging, use `--env staging` on both commands.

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
| Secret | `DATABASE_URL` | {{DB_LABEL}} URL (`host.docker.internal` on the VPS) |
| Secret | `SESSION_SECRET` | HMAC session secret (min 32 chars) |
| Variable | `GOOGLE_CLIENT_ID` | Google OAuth client id |
| Secret | `GOOGLE_CLIENT_SECRET` | Google OAuth client secret |
| Secret | `ALLOWED_EMAILS` | Comma-separated allow list |
| Variable | `VITE_GOOGLE_CLIENT_ID` | Baked into the SPA at image build |

`DEV_BYPASS_AUTH` is forced `false` in Compose.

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
4. For Dokploy targets, disable **Auto Deploy** in the service settings so repository pushes do not bypass CI. Generate an API key in **Settings → Profile → API/CLI Keys**.
5. In GitHub **Settings → Environments**, select the corresponding `production` or `staging` environment and add these settings.

| Kind | Name | Value |
| --- | --- | --- |
| Variable | `DOKPLOY_URL` | Instance URL, e.g. `https://deploy.example.com` |
| Variable | `DOKPLOY_COMPOSE_ID` | ID of the Compose service for this environment |
| Secret | `DOKPLOY_API_KEY` | API key generated in Dokploy |

To find a Compose ID, call the read-only `GET /api/project.all` endpoint with the API key in the `x-api-key` header. Locate the project, environment and Compose service in the response and copy its `composeId`. Use the [Dokploy API guide](https://docs.dokploy.com/docs/api) for authentication and the [Compose API reference](https://docs.dokploy.com/docs/api/compose) for deployment.

The GitHub runner must be able to reach the instance URL. GitHub Actions calls `POST /api/compose.deploy` only after CI succeeds, using the environment-specific service ID. Dokploy builds the current tip of the service's configured branch. Keep application runtime settings in Dokploy's Environment tab and the API credentials in GitHub. Review the deployment logs in Dokploy after running the workflow.
<!-- @endif -->
### Application settings

In the service Environment tab, set `DATABASE_URL` to a database reachable from the container, `SESSION_SECRET`, `FRONTEND_URL=https://<environment-domain>`, Google OAuth credentials and the desired login allowlist. Set `VITE_GOOGLE_CLIENT_ID` and `VITE_API_BASE_URL=/api` before building. Add the corresponding HTTPS origin in Google Cloud OAuth settings.

<!-- @endif -->
## Local smoke

Use local application settings and a local or development database. Create and commit the initial migration before testing the container.

```bash
<!-- @if prisma -->
pnpm prisma:migrate
<!-- @endif -->
<!-- @if pg -->
pnpm db:migrate
<!-- @endif -->
```

The examples use the default Compose file. To test staging, replace `docker-compose.yml` with `docker-compose.staging.yml` if it exists.
<!-- @if dokploy -->

For a platform-built Compose file, run:

```bash
docker compose -f docker-compose.yml up -d --build
```
<!-- @endif -->
<!-- @if hostinger -->

For a Hostinger Compose file, build the image first:

```bash
docker build -t {{PROJECT_NAME}}:local --build-arg VITE_API_BASE_URL=/api --build-arg VITE_GOOGLE_CLIENT_ID="$VITE_GOOGLE_CLIENT_ID" .
APP_IMAGE={{PROJECT_NAME}}:local docker compose -f docker-compose.yml up -d
```
<!-- @endif -->

Check health from inside the web container (container port 8080):

```bash
docker compose -f docker-compose.yml exec web node -e 'fetch("http://127.0.0.1:8080/api/health").then(r => { console.log(r.status); if (!r.ok) process.exit(1) }).catch(() => process.exit(1))'
```

## Entrypoint

Starts as root, drops to `HOST_UID`:`HOST_GID` when those are non-zero, runs
<!-- @if prisma -->
`prisma migrate deploy`, then `node build/server/index.js`. Commit migration
files before the first deploy or the container will exit.
<!-- @endif -->
<!-- @if pg -->
`node scripts/db-migrate.mjs up`, then `node build/server/index.js`. Commit
`db/migrations` before the first deploy or the container will exit.
<!-- @endif -->

## Out of scope

- {{DB_LABEL}} inside Compose
- Docker required for local `pnpm` development
- pm2 inside the container
