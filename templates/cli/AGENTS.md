# {{PROJECT_TITLE}} — AGENTS.md

TypeScript CLI. No web UI, no Docker. GitHub Actions is the `library` tier (typecheck, lint, test, build).

## Stack

| Layer | Tech |
| --- | --- |
| Runtime | Node {{NODE_VERSION}}+ (ESM) |
| Language | TypeScript |
| Package Mgr | pnpm |
| Testing | Vitest (node) |

## Commands

```bash
pnpm dev          # tsx src/index.ts
pnpm build        # tsc → dist/
pnpm start        # node dist/index.js
pnpm typecheck
pnpm lint
pnpm test
```

Install the bin locally: `pnpm link --global` after `pnpm build`, or `pnpm exec {{PROJECT_NAME}}`.

## Layout

| Path | Role |
| --- | --- |
| `src/index.ts` | CLI entry (`bin` → `dist/index.js`) and exported helpers |
| `src/index.test.ts` | Vitest |

## Rules

- pnpm only. Run commands from repo root.
- Docs: update `README.md` (and `docs/` if the tool grows one) in the same change as any new command, flag or behavior change. Skip trivial fixes.
- Keep the public surface in `src/index.ts` (or split files under `src/` as the tool grows).
- `bin` points at `./dist/index.js`. Keep the shebang on the entry file.
- Pre-commit: `lint-staged` then `pnpm typecheck`.
- Conventional commits. Branch off `main`. No co-author lines (`.husky/commit-msg` strips them).
<!-- @if semver -->
- Version bump: by hand in `package.json`, once per branch, in the branch's last commit (never a separate commit). `feat` is minor, `fix` is patch, breaking is major. No bump for `chore`, `ci`, `docs`, `test` or `build`.
<!-- @endif -->
<!-- @if build -->
- Versioning: build number, no semver. The label `Build n - YYMMDDhhmm` (`n` = first-parent commit count on `main` + 1, time in Asia/Bangkok) is written to `{{BUILD_INFO}}` by `scripts/build-info.mjs` from the pre-commit hook. Never hand-edit it, never bump `package.json`, never make a version commit. On a merge or rebase conflict in that file, take either side: the hook rewrites it on the next commit. Print `label` where the tool reports its version. It says when a build was made, not what changed.
<!-- @endif -->
