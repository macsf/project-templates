# {{PROJECT_TITLE}}

Fullstack TypeScript app: Next.js App Router + NextAuth + Prisma ({{DB_PROVIDER}}).

## Stack

- **Framework**: Next.js App Router, TypeScript
- **Styling**: Tailwind CSS, shadcn/ui
- **Auth**: NextAuth 4 with Google Provider
- **Database**: Prisma ({{DB_PROVIDER}})
- **Package manager**: pnpm

## Setup

1. Copy the split env files, fill them in, and merge:

```bash
cp .env.vars.example .env.vars
cp .env.secrets.example .env.secrets
# fill in real values
pnpm env:merge   # writes .env.local (Next) and .env (Compose)
```

2. Apply database schema:

```bash
pnpm install
pnpm prisma:migrate  # runs prisma migrate dev
```

3. Start the dev server:

```bash
pnpm dev
```

Frontend: http://localhost:{{APP_PORT}}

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

3. `pnpm dev` starts the tunnel together with Next.js. `pnpm dev:tunnel` opens only the tunnel.

The script is `scripts/dev-tunnel.mjs`. It does nothing if the local port is already listening.

Rules:

- Use a separate dev database and role, never production, when running `prisma:migrate`.
- `prisma migrate dev` needs a role with `CREATEDB` (it creates a shadow database). Ask your DB admin.
- The tunnel binds to `127.0.0.1` only. Never forward to `0.0.0.0`.
- Self-signed server certificate: keep the default `sslmode` handling in `lib/prisma.ts` (encrypt without verifying).

<!-- @endif -->
## Commands

| Command                    | Description                          |
| -------------------------- | ------------------------------------ |
| `pnpm dev`                 | Start dev server                     |
| `pnpm build`               | Production build                     |
| `pnpm start`               | Start production server              |
| `pnpm typecheck`           | TypeScript check                     |
| `pnpm lint`                | ESLint                               |
| `pnpm format`              | Prettier                             |
| `pnpm prisma:migrate`      | Apply migrations (dev)               |
| `pnpm prisma:push`         | Push schema to DB (dev only)         |
| `pnpm prisma:generate`     | Regenerate Prisma client             |
| `pnpm prisma:studio`       | Open Prisma Studio                   |
| `pnpm env:merge`           | Merge `.env.vars` + `.env.secrets` into `.env.local` and `.env` |

## Environment variables

GitHub import: `.env.vars.example` (`gh variable set -f`) and `.env.secrets.example` (`gh secret set -f`), environment `production` or `staging`. Local: fill `.env.vars` + `.env.secrets`, then `pnpm env:merge`.

Key variables:
- `DATABASE_URL`: database connection string
- `NEXTAUTH_SECRET`: generate with `openssl rand -base64 32`
- `GOOGLE_CLIENT_ID` / `GOOGLE_CLIENT_SECRET`: from Google Cloud Console
- `ALLOWED_GOOGLE_DOMAIN`: restrict to a Google Workspace domain (optional)
- `ALLOWED_USERS`: comma-separated list of allowed emails (optional)

## Google OAuth setup

1. Go to Google Cloud Console → APIs & Services → Credentials
2. Create an OAuth 2.0 Client ID (Web application)
3. Add `http://localhost:{{APP_PORT}}/api/auth/callback/google` to Authorized redirect URIs
4. Copy client ID to `.env.vars` and secret to `.env.secrets`, then `pnpm env:merge`

<!-- @if docker -->
## Production

Docker only ({{DEPLOY_SCHEME}}). See [`docs/DOCKER.md`](docs/DOCKER.md).

```bash
pnpm prisma:migrate    # commit migration files before the first deploy
docker compose build && docker compose up -d
curl -s http://127.0.0.1:8080/api/health
```

<!-- @endif -->
<!-- @if docker -->
## Deployment

Follow [the deployment guide](docs/DOCKER.md) for {{DEPLOY_SCHEME}}, including first-deploy setup, environment credentials and deployment verification.
<!-- @endif -->
