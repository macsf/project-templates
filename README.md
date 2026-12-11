# project-templates

Opinionated project starters. Three templates, one scaffold script.

## Templates

| Template | Stack | Auth | DB |
|---|---|---|---|
| `vite` | React + Vite + Express + Tailwind + shadcn/ui | Google OAuth (session-based) | Prisma + PostgreSQL |
| `nextjs` | Next.js App Router + Tailwind + shadcn/ui | Google OAuth (NextAuth) | Prisma + SQLite or PostgreSQL |
| `cli` | TypeScript ESM CLI (`bin` → `dist/index.js`) | none | none |

Web templates ship with Docker unless you pick **none**. The CLI template is CI only (no Docker).

Shared:

- TypeScript strict mode
- ESLint flat config + Prettier
- Husky pre-commit (`lint-staged` + `pnpm typecheck`)
- GitHub Actions CI (+ Hostinger deploy when that scheme is chosen)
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
4. DB provider: SQLite or PostgreSQL (Next.js only)
5. Deploy scheme (web only): Hostinger, Dokploy/Coolify, or none
6. CI runner (when CI/CD is included): GitHub-hosted (default) or self-hosted (`--runner github|self-hosted`)
7. Bump dependencies to npm latest (default yes: `pnpm update --latest`)

Then it copies the template, substitutes all `{{VARS}}`, wires CI/CD, installs deps (`pnpm update --latest` or `pnpm install`), and runs `git init`.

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

Local container smoke (Docker schemes): `docker compose build && docker compose up -d` → http://127.0.0.1:8080

## Deploy schemes

| Scheme | What GitHub does | What the host does | Compose shape |
| --- | --- | --- | --- |
| **Hostinger** | CI, build/push GHCR, `hostinger/deploy-on-vps@v2` | Pulls `APP_IMAGE`, Traefik labels | no `build:`, ports on `127.0.0.1`, Traefik labels |
| **Dokploy / Coolify** | CI only | Builds `Dockerfile` from the repo | `build:` + `expose:`, no Traefik labels |
| **none** | CI only (`library` tier) | You run it (or publish the CLI) | Docker files stripped |

Push to `main` deploys on Hostinger unless every commit in it is `chore:` or any commit message contains `[skip deploy]`. `workflow_dispatch` always deploys.

**Version bumping:** versions live in `package.json` and are bumped by hand. Make one `release: vX.Y.Z` commit (version field only) on `main` after merging the feature branch and right before `git push`, so one push is one deploy. Use `release:`, never `chore:`. `feat` is minor, `fix` is patch, breaking is major.

Hostinger first deploy: [`docs/HOSTINGER.md`](docs/HOSTINGER.md). After scaffolding, the same steps live in `docs/DOCKER.md`.

Need: GitHub environment `deploy` (API key, VM ID, Traefik, app secrets), VPS SSH deploy key on the repo, `docker login ghcr.io` on the VPS, DNS, unique loopback `PORT`, committed Prisma migrations. Project name at least 3 characters.

## Template variables

| Variable | Description | Default |
|---|---|---|
| `{{PROJECT_NAME}}` | kebab-case name | required |
| `{{PROJECT_TITLE}}` | Title Case display name | derived from name |
| `{{PNPM_VERSION}}` | pnpm version | 10 |
| `{{NODE_VERSION}}` | Node.js version | 24 |
| `{{DB_PROVIDER}}` | `sqlite` or `postgresql` (nextjs) | `sqlite` |
| `{{DATABASE_URL}}` | Prisma connection string | per provider |
| `{{APP_PORT}}` | Frontend dev port | 5173 (vite), 3000 (next) |
| `{{API_PORT}}` | Backend API port (vite only) | 3001 |
| `{{DEPLOY_SCHEME}}` | `Hostinger`, `Dokploy / Coolify`, or `CI only` | chosen at scaffold |

## Structure

```
project-templates/
├── docs/HOSTINGER.md         # Hostinger first-deploy checklist
├── scaffold.sh               # Interactive scaffold script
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

The scaffold copies the matching tier (`docker-hostinger`, `docker-compose`, or `library`) into `.github/`.

### CI runner

- `github` (default): workflows keep `runs-on: ubuntu-latest`.
- `self-hosted`: `scaffold.sh` rewrites the copied workflows for a runner labelled `self-hosted, linux, x64, homelab`. It changes `runs-on`, turns the fixed Postgres service port `5432:5432` into a dynamic port (the host's own Postgres shares `localhost`), and drops `setup-buildx-action` plus the `type=gha` cache (layer cache persists on the runner).
- Register the runner for the new repo before the first push, or jobs queue. Use it for private repos you control only (the runner has Docker access, which is root-equivalent).
