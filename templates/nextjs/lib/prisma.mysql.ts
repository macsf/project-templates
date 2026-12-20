import { PrismaMariaDb } from "@prisma/adapter-mariadb";
import { PrismaClient } from "@prisma/client";

declare global {
  // eslint-disable-next-line no-var
  var __prisma: PrismaClient | undefined;
}

/**
 * The mariadb driver only parses mariadb:// URLs, while Prisma migrate and the env files use mysql://.
 * TLS and pool options go in the query string, e.g. ?ssl=true&connectionLimit=5.
 */
export function toDriverUrl(databaseUrl: string): string {
  return databaseUrl.replace(/^mysql:/, "mariadb:");
}

function createClient(): PrismaClient {
  const databaseUrl = process.env.DATABASE_URL;
  if (!databaseUrl) throw new Error("DATABASE_URL is not set");
  return new PrismaClient({
    adapter: new PrismaMariaDb(toDriverUrl(databaseUrl)),
    log: process.env.NODE_ENV === "development" ? ["warn", "error"] : ["error"],
  });
}

function getClient(): PrismaClient {
  global.__prisma ??= createClient();
  return global.__prisma;
}

// Lazy: `next build` imports route modules without DATABASE_URL, so the client is created on first use.
export const prisma: PrismaClient = new Proxy({} as PrismaClient, {
  get(_target, prop) {
    const client = getClient();
    const value = Reflect.get(client, prop);
    return typeof value === "function" ? value.bind(client) : value;
  },
});
