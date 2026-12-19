import "dotenv/config";
import { defineConfig } from "prisma/config";

// Prisma 7 reads the connection URL here, not in schema.prisma.
// `prisma generate` runs without a database (postinstall, Docker build), so an unset URL is
// allowed here; migrate and studio fail with Prisma's own error when it is empty.
export default defineConfig({
  schema: "prisma/schema.prisma",
  migrations: { path: "prisma/migrations" },
  datasource: { url: process.env.DATABASE_URL ?? "" },
});
