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

export const prisma: PrismaClient = global.__prisma ?? createClient();

if (process.env.NODE_ENV !== "production") {
  global.__prisma = prisma;
}
