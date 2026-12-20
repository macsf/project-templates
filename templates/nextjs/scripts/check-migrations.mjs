// Checks prisma/migrations before they reach CI or production. Run by `pnpm typecheck` (and so by the
// pre-commit hook and CI). Create migrations with `pnpm db:migrate:new <name>`, never by hand.
//
// Fails on: a folder that is not `<YYYYMMDDHHMMSS>_<snake_case_name>`, an impossible or future
// timestamp, two migrations with the same timestamp, a missing or empty migration.sql, and a
// migration_lock.toml whose provider differs from prisma/schema.prisma.
/* global process, console */
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import path from "node:path";

const root = process.cwd();
const migrationsDir = path.join(root, "prisma", "migrations");
const schemaFile = path.join(root, "prisma", "schema.prisma");
const FOLDER = /^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})_[a-z0-9]+(?:_[a-z0-9]+)*$/;
const CLOCK_SKEW_MS = 60_000;

const errors = [];
const fail = (message) => errors.push(message);

function checkTimestamp(name, parts) {
  const [y, mo, d, h, mi, s] = parts.map(Number);
  const when = new Date(Date.UTC(y, mo - 1, d, h, mi, s));
  const real =
    when.getUTCFullYear() === y &&
    when.getUTCMonth() === mo - 1 &&
    when.getUTCDate() === d &&
    when.getUTCHours() === h &&
    when.getUTCMinutes() === mi &&
    when.getUTCSeconds() === s;
  if (!real) return fail(`${name}: the timestamp is not a real date`);
  if (when.getTime() > Date.now() + CLOCK_SKEW_MS) {
    fail(`${name}: the timestamp is in the future; a made-up date collides with real ones later`);
  }
}

function providerOf(file, pattern) {
  return readFileSync(file, "utf8").match(pattern)?.[1];
}

if (existsSync(migrationsDir)) {
  const seen = new Map();
  for (const entry of readdirSync(migrationsDir).sort()) {
    const full = path.join(migrationsDir, entry);
    if (entry === "migration_lock.toml") continue;
    if (!statSync(full).isDirectory()) {
      fail(`${entry}: only migration folders belong in prisma/migrations`);
      continue;
    }
    const match = FOLDER.exec(entry);
    if (!match) {
      fail(
        `${entry}: expected <YYYYMMDDHHMMSS>_<snake_case_name>; create migrations with pnpm db:migrate:new <name>`,
      );
      continue;
    }
    checkTimestamp(entry, match.slice(1, 7));
    const version = entry.slice(0, 14);
    if (seen.has(version)) fail(`${entry}: same timestamp as ${seen.get(version)}`);
    else seen.set(version, entry);
    const sql = path.join(full, "migration.sql");
    if (!existsSync(sql) || readFileSync(sql, "utf8").trim() === "") {
      fail(`${entry}: migration.sql is missing or empty`);
    }
  }

  const lock = path.join(migrationsDir, "migration_lock.toml");
  if (seen.size > 0 && !existsSync(lock)) fail("migration_lock.toml is missing");
  if (existsSync(lock) && existsSync(schemaFile)) {
    const lockProvider = providerOf(lock, /provider\s*=\s*"([^"]+)"/);
    const schemaProvider = providerOf(
      schemaFile,
      /datasource\s+\w+\s*\{[^}]*provider\s*=\s*"([^"]+)"/,
    );
    if (lockProvider !== schemaProvider) {
      fail(
        `migration_lock.toml provider "${lockProvider}" differs from schema.prisma provider "${schemaProvider}"`,
      );
    }
  }
}

if (errors.length > 0) {
  console.error(`db:check failed:\n${errors.map((e) => `  - ${e}`).join("\n")}`);
  process.exit(1);
}
