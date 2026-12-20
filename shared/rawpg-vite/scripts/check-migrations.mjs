// Checks db/migrations before they reach CI or production. Run by `pnpm typecheck` (and so by the
// pre-commit hook and CI). Create migrations with `pnpm db:migrate:new <name>`, never by hand.
//
// Fails on: a file that is not <YYYYMMDDHHMMSS>_<snake_case_name>.up.sql or .down.sql, a missing half
// of a pair, an impossible or future Bangkok timestamp, two migrations that share a version, an up file
// without SQL, and a down file without SQL or an `-- irreversible: <reason>` line.
/* global process, console */
import { existsSync, readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import { FILE, versionToDate } from "./lib/migrations.mjs";

const dir = path.join(process.cwd(), "db", "migrations");
const CLOCK_SKEW_MS = 60_000;
const errors = [];
const fail = (message) => errors.push(message);

const hasSql = (text) =>
  text.split("\n").some((line) => line.trim() !== "" && !line.trim().startsWith("--"));

if (existsSync(dir)) {
  const versions = new Map();
  for (const file of readdirSync(dir).sort()) {
    const match = FILE.exec(file);
    if (!match) {
      fail(
        `${file}: expected <YYYYMMDDHHMMSS>_<snake_case_name>.up.sql or .down.sql; create migrations with pnpm db:migrate:new <name>`,
      );
      continue;
    }
    const [, version, name, direction] = match;
    const when = versionToDate(version);
    if (!when) fail(`${file}: the version is not a real date`);
    else if (when.getTime() > Date.now() + CLOCK_SKEW_MS) {
      fail(
        `${file}: the version is in the future (versions are Asia/Bangkok time); a made-up date collides with real ones later`,
      );
    }
    const seen = versions.get(version);
    if (seen && seen.name !== name) fail(`${file}: same version as ${seen.name}`);
    const entry = seen ?? { name, up: false, down: false };
    entry[direction] = true;
    versions.set(version, entry);

    const text = readFileSync(path.join(dir, file), "utf8");
    if (direction === "up" && !hasSql(text)) fail(`${file}: the up file has no SQL`);
    if (direction === "down" && !hasSql(text) && !/^--\s*irreversible:\s*\S/m.test(text)) {
      fail(
        `${file}: the down file has no SQL; write it, or add a line "-- irreversible: <reason>"`,
      );
    }
  }
  for (const [version, entry] of versions) {
    if (!entry.up) fail(`${version}_${entry.name}: the .up.sql file is missing`);
    if (!entry.down) fail(`${version}_${entry.name}: the .down.sql file is missing`);
  }
}

if (errors.length > 0) {
  console.error(`db:check failed:\n${errors.map((e) => `  - ${e}`).join("\n")}`);
  process.exit(1);
}
