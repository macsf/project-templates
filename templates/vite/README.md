# {{PROJECT_TITLE}}

<!-- @if prisma -->
Fullstack TypeScript app — React (Vite) + Express + Prisma ({{DB_LABEL}}).
<!-- @endif -->
<!-- @if pg -->
Fullstack TypeScript app — React (Vite) + Express + pg ({{DB_LABEL}}).
<!-- @endif -->

## Stack

- **Frontend**: React, Vite, TypeScript, Tailwind CSS, shadcn/ui
- **Backend**: Express, TypeScript
<!-- @if prisma -->
- **Database**: {{DB_LABEL}} via Prisma
<!-- @endif -->
<!-- @if pg -->
- **Database**: {{DB_LABEL}} via pg, SQL migrations in `db/migrations`
<!-- @endif -->
- **Auth**: Google OAuth + HMAC-signed httpOnly session cookies
- **Package manager**: pnpm

## Setup

1. Copy the split env files, fill them in, and merge:

```bash
cp .env.vars.example .env.vars
cp .env.secrets.example .env.secrets
# fill in real values
pnpm env:merge   # writes .env (Vite, Express, Compose)
```

<!-- @if postgres -->
2. Create the PostgreSQL database (`createdb {{PROJECT_NAME}}`) and run migrations:
<!-- @endif -->
<!-- @if mysql -->
2. Create the MySQL database (`mysql -e "CREATE DATABASE {{PROJECT_NAME}}"`) and run migrations. The migrating user needs the CREATE privilege (Prisma uses a shadow database):
<!-- @endif -->

```bash
pnpm install
<!-- @if prisma -->
pnpm prisma:migrate  # runs prisma migrate dev
<!-- @endif -->
<!-- @if pg -->
pnpm db:migrate  # applies db/migrations
<!-- @endif -->
```

3. Start development servers:

```bash
pnpm dev:all
```

Frontend: http://localhost:{{APP_PORT}}
API: http://localhost:{{API_PORT}}

<!-- @if tunnel -->
## Local database over a Cloudflare Access tunnel

The development {{DB_LABEL}} server is not exposed publicly. `pnpm dev:tunnel` forwards a local port to it
through Cloudflare Access (needs the `cloudflared` binary on PATH).

1. Get a service token (ask your Cloudflare admin if you cannot): Cloudflare Zero Trust, Access, Service auth, Service Tokens, create one and copy the Client ID and Client Secret (the secret is shown once). The Access application that fronts the database needs a policy with action Service Auth that includes this token.

2. Set the tunnel in `.env.vars` and `.env.secrets`, then `pnpm env:merge`:

```
# .env.vars
DB_TUNNEL_HOSTNAME=<cloudflare-access-hostname>   # a hostname such as db.example.com, not an SSH alias
DB_TUNNEL_PORT={{DB_PORT}}                               # local port

# .env.secrets
CF_ACCESS_CLIENT_ID=<service-token-id>
CF_ACCESS_CLIENT_SECRET=<service-token-secret>
DATABASE_URL={{DB_URL_SCHEME}}://USER:PASSWORD@127.0.0.1:{{DB_PORT}}/{{PROJECT_NAME}}
```

3. `pnpm dev:all` starts the tunnel together with the web and API servers. `pnpm dev:tunnel` opens only the tunnel.

The script is `scripts/dev-tunnel.mjs`. It does nothing if the local port is already listening.

Rules:

<!-- @if prisma -->
- Use a separate dev database and role, never production, when running `prisma:migrate`.
- `prisma migrate dev` needs a role with `CREATEDB` (it creates a shadow database). Ask your DB admin.
<!-- @endif -->
<!-- @if pg -->
- Use a separate dev database and role, never production, when running `db:migrate`.
<!-- @endif -->
- The tunnel binds to `127.0.0.1` only. Never forward to `0.0.0.0`.
<!-- @if prisma -->
- Self-signed server certificate: keep the default `sslmode` handling in `lib/prisma.ts` (encrypt without verifying).
<!-- @endif -->
<!-- @if pg -->
- Self-signed server certificate: keep the default `sslmode` handling in `server/src/lib/db.ts` (encrypt without verifying).
<!-- @endif -->

<!-- @endif -->
## Commands

| Command                  | Description                        |
| ------------------------ | ---------------------------------- |
| `pnpm dev:all`           | Start Vite + Express concurrently  |
| `pnpm build`             | Production build                   |
| `pnpm start`             | Serve production build             |
| `pnpm typecheck`         | TypeScript check (frontend + server) |
| `pnpm lint`              | ESLint                             |
| `pnpm format`            | Prettier                           |
| `pnpm test`              | Run tests (Vitest)                 |
<!-- @if prisma -->
| `pnpm prisma:migrate`    | Apply migrations (dev)             |
| `pnpm prisma:generate`   | Regenerate Prisma client           |
<!-- @endif -->
<!-- @if pg -->
| `pnpm db:migrate`        | Apply pending migrations           |
| `pnpm db:migrate:down`   | Revert the newest migration        |
| `pnpm db:migrate:status` | List applied and pending migrations |
| `pnpm db:migrate:new <name>` | Create an empty migration pair |
<!-- @endif -->
| `pnpm env:merge`         | Merge `.env.vars` + `.env.secrets` into `.env` |

## Environment variables

GitHub import: `.env.vars.example` (`gh variable set -f`) and `.env.secrets.example` (`gh secret set -f`), environment `production` or `staging`. Local: fill `.env.vars` + `.env.secrets`, then `pnpm env:merge`.

<!-- @if docker -->
## Production

The Express server serves the built Vite frontend as static files when `NODE_ENV=production`.

Docker only ({{DEPLOY_SCHEME}}). See [`docs/DOCKER.md`](docs/DOCKER.md).

```bash
<!-- @if prisma -->
pnpm prisma:migrate    # commit migration files before the first deploy
<!-- @endif -->
<!-- @if pg -->
pnpm db:migrate        # commit db/migrations before the first deploy
<!-- @endif -->
docker compose build && docker compose up -d
curl -s http://127.0.0.1:8080/api/health
```

<!-- @endif -->
<!-- @if docker -->
## Deployment

Follow [the deployment guide](docs/DOCKER.md) for {{DEPLOY_SCHEME}}, including first-deploy setup, environment credentials and deployment verification.
<!-- @endif -->
