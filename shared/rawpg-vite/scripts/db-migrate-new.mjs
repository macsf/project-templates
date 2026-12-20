// Creates an empty migration pair with a Bangkok-time version: pnpm db:migrate:new <snake_case_name>
// Never pick a version by hand. The version is always newer than the newest existing one.
/* global process, console */
import { existsSync, mkdirSync, readdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { FILE, bangkokVersion } from "./lib/migrations.mjs";

const name = process.argv[2];
if (!name || !/^[a-z0-9]+(?:_[a-z0-9]+)*$/.test(name)) {
  console.error("Usage: pnpm db:migrate:new <snake_case_name>");
  process.exit(1);
}

const dir = path.join(process.cwd(), "db", "migrations");
mkdirSync(dir, { recursive: true });

const existing = existsSync(dir)
  ? readdirSync(dir)
      .map((f) => FILE.exec(f)?.[1])
      .filter(Boolean)
      .sort()
  : [];
const newest = existing[existing.length - 1];

let version = bangkokVersion(new Date());
if (newest && version <= newest) {
  console.error(
    `The newest migration is ${newest}, which is not in the past. Check the clock or the file names.`,
  );
  process.exit(1);
}

const base = path.join(dir, `${version}_${name}`);
writeFileSync(`${base}.up.sql`, `-- ${name}: apply\n`);
writeFileSync(`${base}.down.sql`, `-- ${name}: revert\n`);
console.log(`Created db/migrations/${version}_${name}.up.sql and .down.sql`);
