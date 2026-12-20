import pg from "pg";

/**
 * pg treats sslmode=prefer/require like verify-full and rejects self-signed certificates
 * (common on a dev or managed Postgres). Map sslmode to an explicit `ssl` option instead:
 * disable = off, verify-ca/verify-full = verify the certificate, anything else = encrypt only.
 * scripts/db-migrate.mjs repeats this mapping; change both together.
 */
export function resolveConnection(databaseUrl: string): {
  connectionString: string;
  ssl: false | { rejectUnauthorized: boolean };
} {
  const url = new URL(databaseUrl);
  const mode = (url.searchParams.get("sslmode") ?? "prefer").toLowerCase();
  url.searchParams.delete("sslmode");
  const ssl =
    mode === "disable"
      ? false
      : { rejectUnauthorized: mode === "verify-ca" || mode === "verify-full" };
  return { connectionString: url.toString(), ssl };
}

declare global {
  var __pgPool: pg.Pool | undefined;
}

function createPool(): pg.Pool {
  const databaseUrl = process.env.DATABASE_URL;
  if (!databaseUrl) throw new Error("DATABASE_URL is not set");
  return new pg.Pool(resolveConnection(databaseUrl));
}

export const pool: pg.Pool = global.__pgPool ?? createPool();

if (process.env.NODE_ENV !== "production") {
  global.__pgPool = pool;
}

/** Run one parameterized statement and return its rows. Never build SQL from user input; pass values in `params`. */
export async function query<Row extends pg.QueryResultRow>(
  text: string,
  params: unknown[] = [],
): Promise<Row[]> {
  const result = await pool.query<Row>(text, params);
  return result.rows;
}

export async function queryOne<Row extends pg.QueryResultRow>(
  text: string,
  params: unknown[] = [],
): Promise<Row | null> {
  const rows = await query<Row>(text, params);
  return rows[0] ?? null;
}

export type UserRow = {
  id: string;
  google_id: string | null;
  email: string;
  name: string | null;
  picture: string | null;
};
