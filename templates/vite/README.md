# {{PROJECT_TITLE}}

Fullstack TypeScript app — React (Vite) + Express + Prisma (PostgreSQL).

## Stack

- **Frontend**: React, Vite, TypeScript, Tailwind CSS, shadcn/ui
- **Backend**: Express, TypeScript
- **Database**: PostgreSQL via Prisma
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

2. Create the PostgreSQL database (`createdb {{PROJECT_NAME}}`) and run migrations:

```bash
pnpm install
pnpm prisma:migrate  # runs prisma migrate dev
```

3. Start development servers:

```bash
pnpm dev:all
```

Frontend: http://localhost:{{APP_PORT}}
API: http://localhost:{{API_PORT}}

## Local database over an SSH tunnel

Production Postgres runs natively on the VPS and is not exposed publicly (port 5432 stays closed).
To use that server (or a dev copy of it) from your machine, forward a local port over SSH.

1. Add a host alias to your own `~/.ssh/config` (example values, use your VPS and a free local port):

```
Host postgres-dev
  HostName <vps-host-or-ip>
  User <ssh-user>
  IdentityFile ~/.ssh/<key>
  LocalForward 5433 127.0.0.1:5432
```

2. Open the tunnel (idempotent: it does nothing if the port is already listening):

```bash
pnpm dev:tunnel   # keep it running in its own terminal
```

3. Point `DATABASE_URL` in `.env.secrets` at the forwarded port, then `pnpm env:merge`:

```
DATABASE_URL=postgresql://USER:PASSWORD@127.0.0.1:5433/{{PROJECT_NAME}}?sslmode=disable
```

The script is `package.json` `dev:tunnel`. Start it before `pnpm dev:all`. It is not part of `dev:all`, so projects without a tunnel are unaffected.

Rules:

- Use a separate dev database and role, never the production one, when running `prisma:migrate`.
- Keep the tunnel bound to `127.0.0.1` (the default). Never forward to `0.0.0.0`.
- No VPS? Run a local Postgres instead (`createdb {{PROJECT_NAME}}`) and keep port 5432 in `DATABASE_URL`.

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
| `pnpm prisma:migrate`    | Apply migrations (dev)             |
| `pnpm prisma:generate`   | Regenerate Prisma client           |
| `pnpm env:merge`         | Merge `.env.vars` + `.env.secrets` into `.env` |

## Environment variables

GitHub import: `.env.vars.example` (`gh variable set -f`) and `.env.secrets.example` (`gh secret set -f`), environment `deploy`. Local: fill `.env.vars` + `.env.secrets`, then `pnpm env:merge`.

## Production

The Express server serves the built Vite frontend as static files when `NODE_ENV=production`.

Docker only. Two schemes: Hostinger (GHCR + Traefik) or Dokploy/Coolify (platform builds Compose). See [`docs/DOCKER.md`](docs/DOCKER.md).

```bash
pnpm prisma:migrate    # commit migration files before the first deploy
docker compose build && docker compose up -d
curl -s http://127.0.0.1:8080/api/health
```
