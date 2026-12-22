# project-templates

Opinionated project starters. Three templates, one scaffold script.

## Templates

| Template | Stack | Auth | DB |
|---|---|---|---|
| `vite` | React + Vite + Express + Tailwind + shadcn/ui | Google OAuth (session-based) | Prisma + PostgreSQL or MySQL, or raw `pg` + PostgreSQL |
| `nextjs` | Next.js App Router + Tailwind + shadcn/ui | Google OAuth (NextAuth) | Prisma + SQLite, PostgreSQL or MySQL |
| `cli` | TypeScript ESM CLI (`bin` → `dist/index.js`) | none | none |

Web templates ship with Docker when either deployment environment is enabled. The CLI template is CI only (no Docker).

Shared:

- TypeScript strict mode (TypeScript 7 `tsc`; ESLint runs on the TS 6 API via an `npm:@typescript/typescript6` alias until typescript-eslint supports 7)
- Prisma 7 (`prisma.config.ts` + driver adapter: `@prisma/adapter-pg`, `@prisma/adapter-mariadb` for MySQL, or `@prisma/adapter-better-sqlite3` for Next.js + SQLite)
- Vite 8 (native `resolve.tsconfigPaths`, JSON import attributes) for the `vite` template
- ESLint flat config + Prettier
- Husky pre-commit (`lint-staged` + `pnpm typecheck`)
- GitHub Actions CI (+ provider-specific deployment workflows)
- Dependabot (monthly, security + routine groups, majors ignored)
- `AGENTS.md`

## Prerequisites

- Node 24+
- pnpm 10+
- Git (submodules are used; run `git submodule update --init` after cloning)

## Usage

**Other machine** (no local clone). Needs git, pnpm, Node 24+. Do not `curl | bash`; prompts need a TTY.

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/macsf/project-templates/main/install.sh)
# or with a target dir:
bash <(curl -fsSL https://raw.githubusercontent.com/macsf/project-templates/main/install.sh) ~/projects/new-app
```

Shallow-clones into a temp dir, runs the scaffold, then deletes the clone. Lives on pushed `main`.

**This machine** (local clone already at `~/Developer/personal/project-templates`):

```bash
bash ~/Developer/personal/project-templates/scaffold.sh ~/projects/new-app
```

Flags skip prompts. `--yes` takes defaults for anything not passed:

```bash
bash ~/Developer/personal/project-templates/scaffold.sh ~/projects/my-cli \
  --template cli --name my-cli --yes
```

`new-cli-project <name>` in toolbox is a wrapper around that CLI path.

Interactive prompts (when flags are omitted):

1. Project name (kebab-case, min 3 chars)
2. Template: `vite`, `nextjs`, or `cli`
3. pnpm/Node version (defaults: 10 / 24)
4. Database: PostgreSQL or MySQL (SQLite too on Next.js only), `--db postgres|mysql|sqlite`. CI does not yet apply migrations against MySQL. Vite with PostgreSQL also asks for the layer, Prisma (default) or raw `pg` with hand-written `.up.sql`/`.down.sql` migrations (`--db-layer prisma|pg`)
5. Dev database tunnel (PostgreSQL or MySQL): Cloudflare Access hostname and local port (`--tunnel`, `--tunnel-hostname`, `--tunnel-port`). Nothing is hard-coded: the hostname lands in `.env.vars`
6. Production and staging providers (web only): Hostinger, Dokploy, or none
   Versioning (`--versioning semver|build`): semver (default, `package.json` version) or build number `Build n - YYMMDDhhmm`, written by a pre-commit hook (`scripts/build-info.mjs` and `src/build-info.json`, or `lib/build-info.json` on Next.js). The choice is recorded in the project's `AGENTS.md`
7. CI runner (when CI/CD is included): GitHub-hosted (default) or self-hosted (`--runner github|self-hosted`)
8. Bump dependencies to npm latest (default yes: `pnpm update --latest`; `prisma` is re-pinned to the `@prisma/client` version because its npm `latest` tag can be a pre-release major)

Then it copies the template, substitutes all `{{VARS}}`, removes everything the chosen options do not use (unused deployment providers, tunnel, other DB provider), wires CI/CD, generates `SESSION_SECRET` / `NEXTAUTH_SECRET` in the local `.env.secrets`, installs deps (`pnpm update --latest` or `pnpm install`), and runs `git init`.

Every prompt has a flag, so `--yes` runs fully non-interactive (see `bash scaffold.sh --help`). The last output line is `scaffold-result: {json}` with the chosen options, for agents and scripts. The generated `AGENTS.md`, README, and `docs/DOCKER.md` describe only the options chosen. If an unchosen option leaves a reference behind (Hostinger, Dokploy, tunnel, SQLite, PostgreSQL, an unrendered `{{VAR}}`), scaffold stops with a `[leftover]` report.

Do not put `"next": "latest"` in the template `package.json`. Packages have a `latest` dist-tag, not an LTS tag (that is a Node thing). Scaffold-time `pnpm update --latest` rewrites pins and writes the lockfile. It can jump majors. After that, Dependabot keeps minors/patches.

## After scaffolding

```bash
cd /path/to/new-project
pnpm install
# fill .env.vars and .env.secrets, then:
pnpm env:merge                 # vite: .env; nextjs: .env.local + .env
pnpm prisma:migrate            # web; commit migration files before the first Docker deploy
pnpm dev:all    # vite
pnpm dev        # nextjs or cli
```

For local container smoke tests, follow the generated `docs/DOCKER.md` for the chosen provider.

## Deploy schemes

| Scheme | What GitHub does | What the host does | Compose shape |
| --- | --- | --- | --- |
| **Hostinger** | CI, build/push GHCR, `hostinger/deploy-on-vps@v2` | Pulls `APP_IMAGE`, Traefik labels | no `build:`, ports on `127.0.0.1`, Traefik labels |
| **Dokploy** | CI, then Compose deployment API | Builds `Dockerfile` from the repo | `build:` + `expose:`, no Traefik labels |
| **none** | CI only (`library` tier) | You run it (or publish the CLI) | Docker files stripped when both environments are disabled |

Push to `main` deploys production and push to `staging` deploys staging when configured, unless every commit in it is `chore:`, `ci:`, `docs:`, `test:` or `build:`, or any commit message contains `[skip deploy]`. `workflow_dispatch` always deploys.

**Version bumping:** versions live in `package.json` and are bumped by hand, once per branch, in the branch's last commit (never a separate commit). `feat` is minor, `fix` is patch, breaking is major. Deploys skip pushes made only of `chore`, `ci`, `docs`, `test` or `build` commits.

Hostinger first deploy: [`docs/HOSTINGER.md`](docs/HOSTINGER.md). After scaffolding, the same steps live in `docs/DOCKER.md`.

Hostinger uses the GitHub environment `production` or `staging` with its API key, VM ID, routing variables and app secrets. Dokploy uses the matching GitHub environment with `DOKPLOY_URL`, `DOKPLOY_COMPOSE_ID` and secret `DOKPLOY_API_KEY`. Disable Dokploy Auto Deploy. The generated `docs/DOCKER.md` walks users through both providers, including creating the service and retrieving its ID.

## Template variables

| Variable | Description | Default |
|---|---|---|
| `{{PROJECT_NAME}}` | kebab-case name | required |
| `{{PROJECT_TITLE}}` | Title Case display name | derived from name |
| `{{PNPM_VERSION}}` | pnpm version | 10 |
| `{{NODE_VERSION}}` | Node.js version | 24 |
| `{{DB_PROVIDER}}` | `sqlite`, `postgresql` or `mysql` | `postgresql` |
| `{{DB_LABEL}}`, `{{DB_PORT}}`, `{{DB_URL_SCHEME}}`, `{{DB_BUILD_URL}}` | display name, default port, URL scheme and a build-time placeholder URL of the chosen database | `PostgreSQL`, `5432`, `postgresql` |
| `{{DATABASE_URL}}` | Prisma connection string | per provider |
| `{{APP_PORT}}` | Frontend dev port | 5173 (vite), 3000 (next) |
| `{{API_PORT}}` | Backend API port (vite only) | 3001 |
| `{{DEPLOY_SCHEME}}` | Production and staging provider labels | chosen at scaffold |
| `{{DB_TUNNEL_HOSTNAME}}` | Cloudflare Access hostname of the dev DB (tunnel only) | asked at scaffold |
| `{{DB_TUNNEL_PORT}}` | Local tunnel port (tunnel only) | 5432 |

## Optional blocks

Option-specific text is wrapped in marker lines that `scaffold.sh` strips for options not chosen: `# @if feature` ... `# @endif` (yml, sh, env, Dockerfile), `<!-- @if feature -->` ... `<!-- @endif -->` (md). Features: `hostinger`, `dokploy`, `docker` (any scheme but none), `tunnel`, `sqlite`, `postgres`. `!feature` inverts. JSON (`package.json`) cannot hold markers: `scaffold.sh` edits it with `edit_package_json`. Next.js + SQLite swaps `lib/prisma.sqlite.ts` over `lib/prisma.ts`.

## Structure

```
project-templates/
├── docs/HOSTINGER.md         # Hostinger first-deploy checklist
├── scaffold.sh               # Interactive scaffold script
├── shared/build-info.mjs     # Copied into projects that choose build-number versioning
├── shared/rawpg-vite/        # Raw pg layer (SQL migrations, runner) for vite + PostgreSQL
├── templates/
│   ├── vite/                 # Vite + Express + Prisma template
│   ├── nextjs/               # Next.js App Router + Prisma template
│   └── cli/                  # TypeScript CLI (from new-cli-project)
├── workflow-templates/       # Git submodule (macsf/workflow-templates)
├── README.md
└── AGENTS.md
```

## CI/CD

Workflows source: [macsf/workflow-templates](https://github.com/macsf/workflow-templates), included as a git submodule at `workflow-templates/`.

The scaffold copies the matching CI tier (`docker-hostinger`, `docker-compose`, or `library`) into `.github/`.

### CI runner

- `github` (default): workflows keep `runs-on: ubuntu-latest`.
- `self-hosted`: `scaffold.sh` rewrites the copied workflows for a runner labelled `self-hosted, linux, x64, homelab`. It changes `runs-on`, turns the fixed Postgres service port `5432:5432` into a dynamic port (the host's own Postgres shares `localhost`), drops `setup-buildx-action` plus the `type=gha` cache (layer cache persists on the runner), and replaces `cache: pnpm` with a fixed `~/.pnpm-store` on the runner (the store persists, so no GitHub cache download).
- Register the runner for the new repo before the first push, or jobs queue. Use it for private repos you control only (the runner has Docker access, which is root-equivalent).

### Mixed deployments

Use `--deploy hostinger --staging docker-compose` for Hostinger production and Dokploy staging, or `--deploy docker-compose --staging docker-compose` for both on Dokploy. Use `--staging none` to omit staging. Each environment has its own Compose file and CI-gated deployment workflow. Disable Dokploy Auto Deploy and configure its API credentials in the corresponding GitHub environment.

The legacy `coolify` provider flag retains CI with platform-managed Compose deployment.
