# project-templates — Agent Guidelines

Scaffolding library. Starters: `templates/vite/`, `templates/nextjs/`, `templates/cli/`. Plus `scaffold.sh`. Not a runnable application; do not `pnpm dev` at the root.

## Commands

```bash
bash scaffold.sh /path/to/new-project
bash scaffold.sh /path/to/new-cli --template cli --name my-cli --yes
```

## Structure

```
docs/HOSTINGER.md     # First-deploy checklist (API key, VM ID, deploy key, GHCR, Traefik)
templates/vite/       # React + Vite + Express + Prisma + shadcn/ui
templates/nextjs/     # Next.js App Router + Prisma + NextAuth + shadcn/ui
templates/cli/        # TypeScript ESM CLI (adapted from new-cli-project)
scaffold.sh           # Copies template, substitutes vars, wires CI/CD
shared/               # Files copied into a project only for one option (build-info.mjs: build-number versioning; rawpg-vite/: raw pg layer for vite + PostgreSQL)
workflow-templates/   # Git submodule (macsf/workflow-templates)
```

## Template variable convention

- Format: `{{DOUBLE_BRACES}}`. No spaces inside braces.
- `scaffold.sh` substitutes with `sed`. Never use single braces `{VAR}` (conflicts with shell and JSX).
- Leave GitHub / Docker-metadata expressions alone (`${{ github.sha }}`, `{{is_default_branch}}`).

Key vars: `{{PROJECT_NAME}}`, `{{PROJECT_TITLE}}`, `{{PNPM_VERSION}}`, `{{NODE_VERSION}}`,
`{{DB_PROVIDER}}`, `{{DB_LABEL}}`, `{{DB_PORT}}`, `{{DB_URL_SCHEME}}`, `{{DB_BUILD_URL}}`, `{{DATABASE_URL}}`, `{{APP_PORT}}`, `{{API_PORT}}`, `{{DEPLOY_SCHEME}}`,
`{{DB_TUNNEL_HOSTNAME}}`, `{{DB_TUNNEL_PORT}}`, `{{BUILD_INFO}}`.

## Option blocks

Text that only applies to one option sits between `@if <feature>` / `@endif` marker lines (comment prefix `#`, `//`, or `<!-- -->`). `scaffold.sh` `strip_blocks` removes blocks for options not chosen. Features: `semver`, `build` (versioning; one is always on, also for `cli`), `hostinger`, `dokploy`, `dokploy-api`, `docker`, `tunnel`, `sqlite`, `postgres`, `mysql` (`!feature` inverts). After stripping, `check_leftovers` fails the scaffold if Hostinger, Dokploy, tunnel, SQLite, PostgreSQL or MySQL text remains for an option not chosen. New option-specific text needs a marker block or the gate fails. Do not add markers to JSON: use `edit_package_json`.

## File naming

- Template folder names: kebab-case (`vite`, `nextjs`).
- Template source files follow the conventions of their framework (PascalCase for React
  components, kebab-case for configs).

## Available templates

| Folder | Framework | Auth | DB | CI/CD tier |
|---|---|---|---|---|
| `vite` | React + Vite + Express | Google OAuth (session cookie) | Prisma + PostgreSQL or MySQL, or raw `pg` + PostgreSQL | `docker-hostinger`, `docker-compose`, or `library` |
| `nextjs` | Next.js App Router | Google OAuth (NextAuth) | Prisma + SQLite, PostgreSQL or MySQL | `docker-hostinger`, `docker-compose`, or `library` |
| `cli` | TypeScript ESM CLI | none | none | `library` |

## CI/CD source

`scaffold.sh` reads workflows from `workflow-templates/templates/<tier>/` (git submodule at https://github.com/macsf/workflow-templates).

Docker schemes:

- **Hostinger:** GHCR image, `hostinger/deploy-on-vps@v2`, Traefik labels, loopback ports. Compose has no `build:` key.
- **Dokploy:** CI-gated API deploy via `shared/deploy-dokploy.yml`. Platform builds Compose (`build:` + `expose:`, no Traefik labels). SQLite uses a named volume.
- **none:** CI only (`library` tier). Docker files are not copied (CLI) or stripped (web).

Production and staging are chosen independently with `--deploy` and `--staging`. GitHub environments are `production` and `staging`, branches are `main` and `staging`.

Runner choice (`--runner github|self-hosted`, prompted when CI is included): `self-hosted` post-processes the copied workflows in `convert_to_self_hosted` (`scaffold.sh`). If a workflow-templates change alters `runs-on`, the Postgres service port, buildx, or `type=gha` lines, update the sed rules there.

Do not add a PM2 / DigitalOcean tarball deploy. That path is retired.

## When editing templates

- Edit files in `templates/vite/`, `templates/nextjs/`, or `templates/cli/`. Those are the sources.
- Keep `{{VARS}}` as-is. `scaffold.sh` substitutes them at project creation time.
- After editing, copy the template to a scratch dir, run `pnpm install` and `pnpm typecheck`.

## Adding a template

1. Copy an existing template folder as a starting point.
2. Replace all project-specific strings with `{{VARS}}`.
3. Add a case in `scaffold.sh`.
4. Update `README.md` and this file.

## Template content rules

- Every template must include: `AGENTS.md`, `README.md`, `.husky/pre-commit`.
- Web templates: `.env.vars.example`, `.env.secrets.example`, pointer `.env.example` (Next.js also `.env.local.example`), `Dockerfile`,
  `docker-compose.hostinger.yml`, `docker-compose.dokploy.yml`, `docs/DOCKER.md`.
- Web templates also ship `docs/CLOUDFLARE-SEO.md` (identical in `vite` and `nextjs`). It names no host or tunnel, so it passes the leftover gate for every option.
- CLI template: no Docker, no env file. `bin` → `./dist/index.js`.
- Every template must have all four package.json scripts: `typecheck`, `lint`, `build`,
  and a dev start script.
- Raw pg layer (`--db-layer pg`, vite with PostgreSQL only): `scaffold.sh` deletes `prisma/`, `prisma.config.ts` and the Prisma client files, then copies `shared/rawpg-vite/` over the project (pg pool, session and auth routes in SQL, `db/migrations`, runner `scripts/db-migrate.mjs`, generator `db-migrate-new.mjs`, planner `scripts/lib/migrations.mjs`, and its own `check-migrations.mjs`). The overlay files replace template files of the same path: change both when you change session or auth logic. Text that differs sits between `@if prisma` / `@if pg` markers, and `check_leftovers` fails when Prisma text remains in a pg project or pg text in a Prisma one. Migration versions are Asia/Bangkok time (UTC+7) in the generator and the check. The CI workflow applies `db/migrations` twice and then runs `down --all` and `up`. NextAuth's Prisma adapter keeps `nextjs` on Prisma.
- Prisma templates: always include `prisma:migrate` (or `prisma:push`) script.
  Entrypoint runs `prisma migrate deploy`; commit migration files before first deploy.
- Never commit secrets or `.env` files.
- Husky pre-commit: `lint-staged` then `pnpm typecheck`.
- Conventional commits. Hostinger deploys on any push to `main` unless every commit is `chore`, `ci`, `docs`, `test` or `build`, or says `[skip deploy]`.
- Prisma 7: `prisma.config.ts` holds the datasource URL (no `url` in `schema.prisma`), `PrismaClient` needs a driver adapter. `pg` treats `sslmode=prefer|require` like verify-full, so `resolveConnection` in `prisma.ts` maps sslmode to an explicit `ssl` option. Never let `pnpm update --latest` move `prisma` ahead of `@prisma/client` (its npm `latest` tag can be a pre-release major); `scaffold.sh` re-pins it.
- TypeScript 7: `typescript` is an alias of `@typescript/typescript6` (typescript-eslint and Next load the TS API), `typescript7` provides the `tsc` binary. TS 6+ no longer auto-includes `@types/*`: list `types` in tsconfig when a template needs them.
- Dev DB tunnel: `scripts/dev-tunnel.mjs` reads `DB_TUNNEL_HOSTNAME` / `DB_TUNNEL_PORT` / `CF_ACCESS_*` from env. Never hard-code a hostname.
- Version bump: by hand in `package.json`, once per branch, in the branch's last commit. The last commit is a `feat` or `fix`, which the deploy gate does not skip.
- Web templates ship `pnpm db:migrate:new <name>` (`prisma migrate dev --create-only --name`) and `scripts/check-migrations.mjs` (`pnpm db:check`, chained into `pnpm typecheck` so pre-commit and CI run it). The script and its test are identical in `vite` and `nextjs`: edit both. Test files must not name a database; use `{{DB_PROVIDER}}` or the leftover gate fails.
- Every template ships `.husky/commit-msg` (strips `Co-authored-by`).

## scaffold.sh conventions

- Bash with `set -euo pipefail`.
- Use `sed` substitution for vars (same pattern as `workflow-templates/scaffold.sh`).
- Reads `workflow-templates/templates/docker-hostinger/` or `docker-compose/` for CI/CD.
- Copies the production provider Compose file to `docker-compose.yml` and the staging provider file to `docker-compose.staging.yml`, with a staging-specific project name.
- Runs `git init` + initial commit in the new project dir.
- Prompts: name, template, pnpm/Node version, DB provider, deploy scheme, bump deps to npm latest.
- Flags skip prompts (`--template`, `--name`, `--yes`, `--no-bump`, …). `--yes` requires a target dir and `--template`.
- After copy, `pnpm update --latest` (bump) or `pnpm install` (pins). Both need network. Do not store `"latest"` as a version in template package.json.
- Every question calls `explain` before it prompts (one sentence on what it decides, each option and its cost, the default with its reason, what changes if switched later). `explain` is silent with `--yes` or a flag.
- Every answer calls `record_decision` (answer-specific text only, no other option's name). `write_decisions` appends them to the project's `AGENTS.md` under "Setup decisions" after `check_leftovers`. A new question needs both calls.
- Print each written file with `echo "  wrote <path>"`.
- End with printed next-steps.
- Project name minimum 3 characters (Hostinger API).
