// Applies db/migrations to DATABASE_URL.
//   node scripts/db-migrate.mjs up              apply what is pending (default)
//   node scripts/db-migrate.mjs down [N|--all]  revert the newest N migrations (default 1)
//   node scripts/db-migrate.mjs status          list applied and pending migrations
// A second `up` finds nothing to apply. Anything that does not fit (a migration that sorts below
// the latest applied one, an applied migration without a file, a database behind a squash) throws.
/* global process, console */
import { readdirSync, readFileSync } from "node:fs";
import path from "node:path";
import pg from "pg";
import { parseFiles, planDown, planUp } from "./lib/migrations.mjs";

const dir = path.join(process.cwd(), "db", "migrations");
const LOCK_ID = 727274; // arbitrary, shared by every instance of this app

/** pg treats sslmode=prefer/require like verify-full. Map it to an explicit `ssl` option (same as server/src/lib/db.ts). */
function connectionOptions(databaseUrl) {
  const url = new URL(databaseUrl);
  const mode = (url.searchParams.get("sslmode") ?? "prefer").toLowerCase();
  url.searchParams.delete("sslmode");
  const ssl =
    mode === "disable"
      ? false
      : { rejectUnauthorized: mode === "verify-ca" || mode === "verify-full" };
  return { connectionString: url.toString(), ssl };
}

function readMigrations() {
  const names = readdirSync(dir).filter((f) => f.endsWith(".sql"));
  return parseFiles(names);
}

async function inTransaction(client, work) {
  await client.query("BEGIN");
  try {
    await work();
    await client.query("COMMIT");
  } catch (err) {
    await client.query("ROLLBACK");
    throw err;
  }
}

async function appliedRows(client) {
  const { rows } = await client.query(
    "SELECT version, name FROM schema_migrations ORDER BY version",
  );
  return rows;
}

async function up(client, migrations) {
  const actions = planUp({ migrations, applied: await appliedRows(client) });
  if (actions.length === 0) {
    console.log("Nothing to apply");
    return;
  }
  for (const action of actions) {
    if (action.type === "replace-with-baseline") {
      const { baseline } = action;
      await inTransaction(client, async () => {
        await client.query("DELETE FROM schema_migrations");
        await client.query("INSERT INTO schema_migrations (version, name) VALUES ($1, $2)", [
          baseline.version,
          baseline.name,
        ]);
      });
      console.log(`Replaced the old history with baseline ${baseline.version}`);
      continue;
    }
    const { migration } = action;
    const sql = readFileSync(path.join(dir, migration.up), "utf8");
    await inTransaction(client, async () => {
      await client.query(sql);
      await client.query("INSERT INTO schema_migrations (version, name) VALUES ($1, $2)", [
        migration.version,
        migration.name,
      ]);
    });
    console.log(`Applied ${migration.version}_${migration.name}`);
  }
}

async function down(client, migrations, args) {
  const all = args.includes("--all");
  const steps = Number(args.find((a) => /^\d+$/.test(a)) ?? 1);
  const toRevert = planDown({ migrations, applied: await appliedRows(client), steps, all });
  if (toRevert.length === 0) {
    console.log("Nothing to revert");
    return;
  }
  for (const migration of toRevert) {
    const sql = readFileSync(path.join(dir, migration.down), "utf8");
    await inTransaction(client, async () => {
      await client.query(sql);
      await client.query("DELETE FROM schema_migrations WHERE version = $1", [migration.version]);
    });
    console.log(`Reverted ${migration.version}_${migration.name}`);
  }
}

async function status(client, migrations) {
  const applied = new Set((await appliedRows(client)).map((r) => r.version));
  for (const m of migrations)
    console.log(`${applied.has(m.version) ? "applied " : "pending "} ${m.version}_${m.name}`);
}

async function main() {
  const [command = "up", ...args] = process.argv.slice(2);
  if (!["up", "down", "status"].includes(command)) {
    throw new Error(`Unknown command "${command}". Use up, down or status.`);
  }
  const databaseUrl = process.env.DATABASE_URL;
  if (!databaseUrl) throw new Error("DATABASE_URL is not set");
  const migrations = readMigrations();

  const client = new pg.Client(connectionOptions(databaseUrl));
  await client.connect();
  try {
    await client.query("SELECT pg_advisory_lock($1)", [LOCK_ID]);
    await client.query(
      `CREATE TABLE IF NOT EXISTS schema_migrations (
         version text PRIMARY KEY,
         name text NOT NULL,
         applied_at timestamptz NOT NULL DEFAULT now()
       )`,
    );
    if (command === "up") await up(client, migrations);
    else if (command === "down") await down(client, migrations, args);
    else await status(client, migrations);
  } finally {
    await client.query("SELECT pg_advisory_unlock($1)", [LOCK_ID]).catch(() => null);
    await client.end();
  }
}

main().catch((err) => {
  console.error(`db-migrate failed: ${err.message}`);
  process.exit(1);
});
