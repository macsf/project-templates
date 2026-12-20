# {{PROJECT_TITLE}} — AGENTS.md

## Stack

| Layer | Tech |
| --- | --- |
| Framework | Next.js App Router (RSC) |
| Styling | Tailwind CSS (HSL vars), shadcn/ui new-york |
| Auth | NextAuth 4 + Google Provider + PrismaAdapter |
| Database | Prisma ({{DB_PROVIDER}}) |
| Testing | Vitest, jsdom, Testing Library |
| Package Mgr | pnpm |

## Key files

| File | Purpose |
| --- | --- |
| `app/layout.tsx` | Root layout, providers |
| `app/page.tsx` | Home page |
| `app/providers.tsx` | SessionProvider wrapper |
| `app/api/auth/[...nextauth]/route.ts` | NextAuth handler |
| `app/api/health/route.ts` | Docker healthcheck |
| `app/auth/signin/page.tsx` | Custom sign-in page |
| `app/auth/error/page.tsx` | Auth error page |
| `lib/auth.ts` | NextAuth options + callbacks |
| `lib/prisma.ts` | Prisma singleton (driver adapter, lazy so `next build` needs no DATABASE_URL) |
| `prisma.config.ts` | Prisma 7 CLI config (datasource URL, migrations path) |
| `lib/utils.ts` | cn() utility |
| `prisma/schema.prisma` | DB schema (User, Account, Session) |
| `components/auth/SignInButton.tsx` | Google sign-in button |
| `components/theme-provider.tsx` | ThemeProvider (dark mode) |
| `next.config.ts` | Next.js config |
<!-- @if docker -->
| `docs/DOCKER.md` | Docker deploy notes ({{DEPLOY_SCHEME}}) |
<!-- @endif -->

## Commands

```bash
pnpm dev              # Start dev server
# @if tunnel
pnpm dev:tunnel       # Only the Cloudflare Access DB tunnel (also started by dev)
# @endif
pnpm build            # Production build (prisma generate + next build)
pnpm start            # Start production server
pnpm typecheck        # TypeScript check
pnpm lint             # ESLint
pnpm format           # Prettier
pnpm prisma:migrate   # Run migrations (dev)
pnpm prisma:push      # Push schema to DB (dev, no migration file)
pnpm prisma:generate  # Regenerate Prisma client
pnpm prisma:studio    # Prisma Studio GUI
pnpm env:merge        # Merge .env.vars + .env.secrets → .env.local and .env
```

## File conventions

| Type | Convention | Example |
| --- | --- | --- |
| Page components | `page.tsx` in route folder | `app/dashboard/page.tsx` |
| Layouts | `layout.tsx` in route folder | `app/dashboard/layout.tsx` |
| React components | PascalCase file + export | `components/UserCard.tsx` |
| shadcn/ui primitives | kebab-case | `components/ui/button.tsx` |
| Utility/lib files | kebab-case | `lib/format-date.ts` |
| Hooks | camelCase with `use` prefix | `hooks/useMediaQuery.ts` |
| DB columns | snake_case (via Prisma map) | `@map("created_at")` |

## Patterns

### Server vs client components

- Default: server component (no directive needed)
- Add `"use client"` only when using hooks, event handlers, or browser APIs
- Fetch data in server components; pass down as props

### Protecting a route

```tsx
// app/protected/page.tsx
import { getServerSession } from "next-auth";
import { redirect } from "next/navigation";
import { authOptions } from "@/lib/auth";

export default async function ProtectedPage() {
  const session = await getServerSession(authOptions);
  if (!session) redirect("/auth/signin");
  // ...
}
```

### Adding a new API route

```tsx
// app/api/example/route.ts
import { getServerSession } from "next-auth";
import { authOptions } from "@/lib/auth";
import { NextResponse } from "next/server";

export async function GET() {
  const session = await getServerSession(authOptions);
  if (!session) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  return NextResponse.json({ ok: true });
}
```

### Adding a new Prisma model

1. Edit `prisma/schema.prisma`
2. `pnpm db:migrate:new describe_change`, review the SQL, then `pnpm prisma:migrate`
3. `pnpm prisma:generate`

### Adding a UI component

```bash
pnpm dlx shadcn@latest add <component>
```

Components land in `components/ui/`.

## TypeScript

- All new code is strictly typed. No `any`.
- Import types with `import type { ... }` when the import is type-only.
- Use `zod` for runtime validation at API boundaries.

## Auth flow

1. User visits `/auth/signin` and clicks Continue with Google
2. NextAuth handles the OAuth redirect
3. On success, `signIn` callback checks `ALLOWED_USERS` / `ALLOWED_GOOGLE_DOMAIN`
4. JWT strategy: session is stored in a cookie (no DB session table)
5. Server components: `getServerSession(authOptions)`
6. Client components: `useSession()` from `next-auth/react`

Access control (see `lib/auth.ts`):

- `ALLOWED_GOOGLE_DOMAIN=example.com` restricts to one domain
- `ALLOWED_USERS=a@x.com,b@x.com` restricts to specific emails
- Leave both empty to allow any authenticated Google user

## Critical rules

- pnpm only. No npm, no yarn. Run all commands from repo root.
- Never commit `.env`, `.env.local`, `.env.vars`, or `.env.secrets`.
- Add routes under `app/` following App Router conventions.
- Server components fetch data directly; client components use SWR/React Query.
- Protect routes with `getServerSession(authOptions)`.
- Tests: DB integration tests read `TEST_DATABASE_URL` and skip when it is unset. A local run that skips them must say so in the report. Pin planner-dependent `EXPLAIN` tests with `ANALYZE` or enough rows, and delete tests that pin layout tuning numbers.
<!-- @if postgres -->
  CI sets `TEST_DATABASE_URL` from its throwaway database.
<!-- @endif -->
<!-- @if !postgres -->
  CI does not set `TEST_DATABASE_URL` for this database yet, so those tests skip there too.
<!-- @endif -->
- Docs: update `docs/` in the same change as any non-trivial feature, API change, workflow or architecture shift (skip trivial fixes and UI tweaks). Keep public API docs (`docs/API.md`, `openapi.yaml`) to the public routes; app-only routes stay out of them. Record the host and other setup choices only in the "Setup decisions" section below, so docs never name a host this project does not use.
- Migrations: create them only with `pnpm db:migrate:new <snake_case_name>` (writes the SQL without applying it), review the SQL, then apply with `pnpm prisma:migrate`. Never create, rename or hand-date a migration folder. `pnpm db:check` runs inside `pnpm typecheck` (pre-commit and CI) and rejects malformed, future-dated and duplicate versions. Migrations run on container start, so a bad one blocks the app. Commit the migration files before the first deploy.

## Database notes (Prisma 7)

- Keep `prisma` and `@prisma/client` on the same 7.x. `prisma@latest` can be a pre-release major without `generate`; never let `pnpm update --latest` move one ahead of the other.
- The connection URL lives in `prisma.config.ts`, and the client needs a driver adapter.
<!-- @if docker -->
- The runtime image must contain `prisma.config.ts` or `migrate deploy` fails on start (the Dockerfile copies it).
<!-- @endif -->
- `prisma generate` loads the config, so CI and the build set a placeholder `DATABASE_URL`. The dev scripts run `prisma generate` first, so a schema change never meets a stale client.
- The app role needs read and write on `_prisma_migrations`.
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
- No `CREATEDB` grant means no shadow database, and `prisma migrate dev` fails. Generate the SQL instead: `pnpm exec prisma migrate diff --from-empty --to-schema prisma/schema.prisma --script`, put it in a folder made by `pnpm db:migrate:new`, then apply with `pnpm prisma:migrate:deploy`.
- "The server does not support SSL connections" means `sslmode=require` against a private-network server: use `sslmode=disable` there. `pg` treats `prefer` and `require` as `verify-full`, so `prisma.ts` maps `sslmode` to an explicit `ssl` option (only `verify-ca` and `verify-full` check the certificate).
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
- Local container: `docker compose build && docker compose up -d` (http://127.0.0.1:8080).
<!-- @endif -->
