import { PrismaPg } from "@prisma/adapter-pg";
import { PrismaClient } from "@prisma/client";

declare global {
  // eslint-disable-next-line no-var
  var __prisma: PrismaClient | undefined;
}

/**
 * pg treats sslmode=prefer/require like verify-full and rejects self-signed certificates
 * (common on a dev or managed Postgres). Map sslmode to an explicit `ssl` option instead:
 * disable = off, verify-ca/verify-full = verify the certificate, anything else = encrypt only.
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

function createClient(): PrismaClient {
  const databaseUrl = process.env.DATABASE_URL;
  if (!databaseUrl) throw new Error("DATABASE_URL is not set");
  return new PrismaClient({
    adapter: new PrismaPg(resolveConnection(databaseUrl)),
    log: process.env.NODE_ENV === "development" ? ["warn", "error"] : ["error"],
  });
}

export const prisma: PrismaClient = global.__prisma ?? createClient();

if (process.env.NODE_ENV !== "production") {
  global.__prisma = prisma;
}
