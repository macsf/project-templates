# {{PROJECT_TITLE}} — AGENTS.md

## Stack

| Layer | Tech |
| --- | --- |
| Frontend | React + Vite + TypeScript |
| Styling | Tailwind CSS (oklch), shadcn/ui new-york |
| Backend | Express + TypeScript (tsx, NodeNext) |
<!-- @if prisma -->
| Database | {{DB_LABEL}} via Prisma |
<!-- @endif -->
<!-- @if pg -->
| Database | {{DB_LABEL}} via `pg`, SQL migrations in `db/migrations` |
<!-- @endif -->
| Auth | Google OAuth + HMAC SHA-256 session cookies |
| Testing | Vitest + jsdom + Testing Library |
| Package Mgr | pnpm |

## Key files

| File | Purpose |
| --- | --- |
| `src/App.tsx` | Root component, routing, auth |
| `src/lib/theme.tsx` | ThemeProvider (dark mode) |
| `server/src/index.ts` | Express entry point |
| `server/src/config/env.ts` | Validated env vars (zod) |
| `server/src/auth/session.ts` | HMAC session cookies |
| `server/src/auth/google.ts` | Google ID token verification |
| `server/src/routes/auth.ts` | `/api/auth/*` routes |
| `server/src/middleware/require-auth.ts` | Auth guard middleware |
<!-- @if prisma -->
| `server/src/lib/prisma.ts` | Prisma singleton (driver adapter, sslmode mapping) |
| `prisma.config.ts` | Prisma 7 CLI config (datasource URL, migrations path) |
| `prisma/schema.prisma` | DB schema (User + Session) |
<!-- @endif -->
<!-- @if pg -->
| `server/src/lib/db.ts` | `pg` pool, `query` helpers, sslmode mapping |
| `db/migrations/` | Hand-written `<YYYYMMDDHHMMSS>_<name>.up.sql` and `.down.sql` pairs |
| `scripts/db-migrate.mjs` | Migration runner: `up`, `down`, `status` |
| `scripts/lib/migrations.mjs` | Migration planning rules (unit-tested) |
<!-- @endif -->
| `vite.config.ts` | Vite config (proxy, plugins) |
<!-- @if docker -->
| `docs/DOCKER.md` | Docker deploy notes ({{DEPLOY_SCHEME}}) |
<!-- @endif -->

## Commands

```bash
pnpm dev:all          # Start both Vite and Express (concurrently)
# @if tunnel
pnpm dev:tunnel       # Only the Cloudflare Access DB tunnel (also started by dev:all)
# @endif
pnpm dev:web          # Vite only
pnpm dev:server       # Express only
pnpm build            # Production build (web + server TypeScript)
pnpm typecheck        # Type-check frontend + server
pnpm lint             # ESLint
pnpm format           # Prettier
pnpm test             # Vitest
<!-- @if prisma -->
pnpm prisma:migrate   # Run migrations (dev)
pnpm prisma:generate  # Regenerate Prisma client
<!-- @endif -->
<!-- @if pg -->
pnpm db:migrate         # Apply pending migrations
pnpm db:migrate:down    # Revert the newest migration (--all for every one)
pnpm db:migrate:status  # List applied and pending migrations
<!-- @endif -->
pnpm env:merge        # Merge .env.vars + .env.secrets → .env
```

## File conventions

| Type | Convention | Example |
| --- | --- | --- |
| React components | PascalCase file + export | `UserCard.tsx` |
| shadcn/ui primitives | kebab-case | `components/ui/button.tsx` |
| Utility/lib files | kebab-case | `lib/format-date.ts` |
| Server routes | kebab-case | `server/src/routes/user.ts` |
| Hooks | camelCase with `use` prefix | `hooks/useMediaQuery.ts` |
<!-- @if prisma -->
| DB columns | snake_case (via Prisma map) | `@map("created_at")` |
<!-- @endif -->
<!-- @if pg -->
| DB columns | snake_case | `created_at` |
<!-- @endif -->

## Patterns

### Adding a new API route

1. Create `server/src/routes/<name>.ts` with an Express Router
2. Import and mount in `server/src/index.ts` as `/api/<name>`
3. Use `requireAuth` for protected endpoints

<!-- @if prisma -->
### Adding a new Prisma model

1. Edit `prisma/schema.prisma`
2. Run `pnpm db:migrate:new describe_change`, review the SQL, then `pnpm prisma:migrate`
3. Run `pnpm prisma:generate`
<!-- @endif -->
<!-- @if pg -->
### Adding a table or column

1. Run `pnpm db:migrate:new describe_change`. It writes an empty `.up.sql` and `.down.sql` pair
2. Write both files. The down file must undo the up file, or say `-- irreversible: <reason>`
3. Run `pnpm db:migrate`, then `pnpm db:migrate:down` and `pnpm db:migrate` again to prove both directions
4. Query with `query` or `queryOne` from `server/src/lib/db.ts`. Pass values as parameters (`$1`), never build SQL from input
<!-- @endif -->

### Adding a UI component

```bash
pnpm dlx shadcn@latest add <component>
```

Components land in `src/components/ui/`.

### TypeScript

- All new code is strictly typed. No `any`.
- Import types with `import type { ... }` when the import is type-only.
- Use `zod` for runtime validation at API boundaries.
- Prefer `type` over `interface` for local shape definitions.

## Auth flow

1. Frontend renders the Google Identity Services button (or the dev bypass button if `VITE_GOOGLE_CLIENT_ID` is unset)
2. On success, POST `/api/auth/google` with `credential` (JWT from Google)
3. Server verifies JWT, upserts user, sets HMAC-signed httpOnly session cookie
4. Subsequent requests carry the cookie; `loadSession` middleware resolves `req.user`
5. Protected routes use `requireAuth` after `loadSession`
6. `req.user` is typed as `SessionUser` when authenticated
7. Session cookie is httpOnly, HMAC-signed, 7-day expiry

When `DEV_BYPASS_AUTH=true`, every request is authenticated as `DEV_USER_EMAIL`. The frontend falls back to a plain Continue (dev) button when `VITE_GOOGLE_CLIENT_ID` is unset. Dev bypass is local only. Never production.

## Testing

- Tests live alongside source: `src/foo.test.ts` or `src/__tests__/foo.test.ts`
- Vitest + jsdom for component tests; no browser needed
- Mock only at system boundaries (network, filesystem, clock)
- Run: `pnpm test`
- DB integration tests read `TEST_DATABASE_URL` and skip when it is unset. A local run that skips them must say so in the report. Pin planner-dependent `EXPLAIN` tests with `ANALYZE` or enough rows, and delete tests that pin layout tuning numbers.
<!-- @if postgres -->
  CI sets `TEST_DATABASE_URL` from its throwaway database.
<!-- @endif -->
<!-- @if !postgres -->
  CI does not set `TEST_DATABASE_URL` for this database yet, so those tests skip there too.
<!-- @endif -->

## Critical rules

- pnpm only. No npm, no yarn. Run all commands from repo root.
- Never commit `.env`, `.env.vars`, or `.env.secrets`.
- `DEV_BYPASS_AUTH=true` is for local dev only.
- Add routes in `server/src/routes/`, protect with `requireAuth`.
- Docs: update `docs/` in the same change as any non-trivial feature, API change, workflow or architecture shift (skip trivial fixes and UI tweaks). Keep public API docs (`docs/API.md`, `openapi.yaml`) to the public routes; app-only routes stay out of them. Record the host and other setup choices only in the "Setup decisions" section below, so docs never name a host this project does not use.
- Database: {{DB_LABEL}} only. Use migrations (not `db push`) for schema changes.
<!-- @if prisma -->
- Migrations: create them only with `pnpm db:migrate:new <snake_case_name>` (writes the SQL without applying it), review the SQL, then apply with `pnpm prisma:migrate`. Never create, rename or hand-date a migration folder. `pnpm db:check` runs inside `pnpm typecheck` (pre-commit and CI) and rejects malformed, future-dated and duplicate versions. Migrations run on container start, so a bad one blocks the app. Commit the migration files before the first deploy.
<!-- @endif -->
<!-- @if pg -->
- Migrations: create them only with `pnpm db:migrate:new <snake_case_name>` (writes an empty pair, versioned in Asia/Bangkok time), write both SQL files, then apply with `pnpm db:migrate`. Never edit a migration that has run anywhere: add a new one. Put indexes in their own migration. Never create, rename or hand-date a migration file. `pnpm db:check` runs inside `pnpm typecheck` (pre-commit and CI) and rejects malformed, future-dated and duplicate versions and empty files. Migrations run on container start, so a bad one blocks the app. The runner throws on a migration that sorts below the latest applied one, and on an applied migration with no file. Each file runs in one transaction, so it cannot contain `CREATE INDEX CONCURRENTLY` or its own `COMMIT`.
<!-- @endif -->

<!-- @if prisma -->
## Database notes (Prisma 7)

- Keep `prisma` and `@prisma/client` on the same 7.x. `prisma@latest` can be a pre-release major without `generate`; never let `pnpm update --latest` move one ahead of the other.
- The connection URL lives in `prisma.config.ts`, and the client needs a driver adapter.
<!-- @if docker -->
- The runtime image must contain `prisma.config.ts` or `migrate deploy` fails on start (the Dockerfile copies it).
<!-- @endif -->
- `prisma generate` loads the config, so CI and the build set a placeholder `DATABASE_URL`. The dev scripts run `prisma generate` first, so a schema change never meets a stale client.
- The app role needs read and write on `_prisma_migrations`.
<!-- @endif -->
<!-- @if pg -->
## Database notes (raw pg)

- `pg` is the only database layer. There is no ORM, so every query is SQL with `$1` parameters. Map rows to types by hand.
- The app role needs read and write on `schema_migrations`, and the migration role needs DDL rights.
- Squashing history: write the whole schema as one migration named `baseline` with the version of the newest migration it replaces, delete the older files, and keep later migrations above it. On a database that already has history, the runner replaces the old `schema_migrations` rows with the baseline row without running its SQL. It refuses a database that is behind the squash point: migrate that one with the old files first.
- Extensions such as `pgvector` go in a migration (`CREATE EXTENSION IF NOT EXISTS vector;`), and the dev and production databases need the extension installed.
<!-- @endif -->
- Seed data: default rows the app needs to work (default folders, roles, settings) ship as a seed migration, so every environment has them. Seed scripts or code constants only appear where they run, and production can miss them. List these defaults in `docs/`. Code must never ship without the rows it expects.
- One-time backfills run automatically on first boot, never as a manual step. Guard them with a marker row, so they run once, and a lock, so two instances do not run them together.
<!-- @if postgres -->
  Use `pg_advisory_lock` for the lock.
<!-- @endif -->
<!-- @if mysql -->
  Use `GET_LOCK` for the lock.
<!-- @endif -->
<!-- @if sqlite -->
  SQLite means one app instance, so the marker row alone is enough.
<!-- @endif -->
- Dev data: dev data is often too thin to test a change. Provide a realistic dev dataset, or list "verify in production" steps for the release in its notes.
<!-- @if postgres -->
<!-- @if prisma -->
- No `CREATEDB` grant means no shadow database, and `prisma migrate dev` fails. Generate the SQL instead: `pnpm exec prisma migrate diff --from-empty --to-schema prisma/schema.prisma --script`, put it in a folder made by `pnpm db:migrate:new`, then apply with `pnpm prisma:migrate:deploy`.
- "The server does not support SSL connections" means `sslmode=require` against a private-network server: use `sslmode=disable` there. `pg` treats `prefer` and `require` as `verify-full`, so `prisma.ts` maps `sslmode` to an explicit `ssl` option (only `verify-ca` and `verify-full` check the certificate).
<!-- @endif -->
<!-- @if pg -->
- "The server does not support SSL connections" means `sslmode=require` against a private-network server: use `sslmode=disable` there. `pg` treats `prefer` and `require` as `verify-full`, so `server/src/lib/db.ts` and `scripts/db-migrate.mjs` map `sslmode` to an explicit `ssl` option (only `verify-ca` and `verify-full` check the certificate).
<!-- @endif -->
- Node `pg` does not read `~/.pgpass`. Pass the password to scripts through `PGPASSWORD` without printing it. Never touch `.env*` files.
<!-- @endif -->
<!-- @if mysql -->
- `prisma migrate dev` needs a shadow database, so the migrating user needs the CREATE privilege. Without it, use `pnpm exec prisma migrate diff --from-empty --to-schema prisma/schema.prisma --script`, then `pnpm prisma:migrate:deploy`.
- The mariadb driver only parses `mariadb://` URLs. Keep `mysql://` in env files; `prisma.ts` converts it. TLS and pool options go in the URL query string (`?ssl=true&connectionLimit=5`).
- Pass the password to scripts through the environment without printing it. Never touch `.env*` files.
<!-- @endif -->

## Git & deploy workflow

- Package manager is pnpm.
- Branch off `main` (`feat/...`, `fix/...`, `chore/...`). Do not commit to `main` directly.
<!-- @if semver -->
- Conventional commits (`feat:`, `fix:`, `chore:`, `style:`). No co-author lines.
<!-- @endif -->
<!-- @if build -->
- Conventional commits (`feat:`, `fix:`, `chore:`, `style:`). No co-author lines.
<!-- @endif -->
- Pre-commit (`.husky/pre-commit`) runs `lint-staged` then `pnpm typecheck`. Keep both clean.
<!-- @if docker -->
- Deploy with Docker ({{DEPLOY_SCHEME}}). See `docs/DOCKER.md`. No pm2.
<!-- @endif -->
<!-- @if docker -->
- A push to a configured deployment branch (`main` or `staging`) deploys unless every commit in it is `chore`, `ci`, `docs`, `test` or `build`, or any commit says `[skip deploy]`. `workflow_dispatch` runs the selected branch deployment after CI passes.
<!-- @endif -->
<!-- @if semver -->
- Version bump: versions live in `package.json`, bumped by hand. Put one bump in the last commit of the branch, never in a separate commit. `feat` is minor, `fix` is patch, breaking is major. No bump for `chore`, `ci`, `docs`, `test` or `build`, or for a follow-up to a feature just released. The last commit of the branch is a `feat` or `fix`, so the push deploys.
<!-- @endif -->
<!-- @if build -->
- Versioning: build number, no semver. The label `Build n - YYMMDDhhmm` (`n` = first-parent commit count on `main` + 1, time in Asia/Bangkok) is written to `{{BUILD_INFO}}` by `scripts/build-info.mjs` from the pre-commit hook. Never hand-edit it, never bump `package.json`, never make a version commit. On a merge or rebase conflict in that file, take either side: the hook rewrites it on the next commit. The app footer (`AppFooter`) shows `label`. It says when a build was made, not what changed.
<!-- @endif -->
- `.husky/commit-msg` strips `Co-authored-by` lines.
<!-- @if docker -->
- Local container: `docker compose build && docker compose up -d` (http://127.0.0.1:8080). Production Express serves `dist/`.
<!-- @endif -->
