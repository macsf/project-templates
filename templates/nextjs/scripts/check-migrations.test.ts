import { spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, test } from "vitest";

const script = path.join(path.dirname(fileURLToPath(import.meta.url)), "check-migrations.mjs");

function project(provider = "{{DB_PROVIDER}}"): string {
  const dir = mkdtempSync(path.join(tmpdir(), "check-migrations-"));
  mkdirSync(path.join(dir, "prisma", "migrations"), { recursive: true });
  writeFileSync(
    path.join(dir, "prisma", "schema.prisma"),
    `datasource db {\n  provider = "${provider}"\n}\n`,
  );
  writeFileSync(
    path.join(dir, "prisma", "migrations", "migration_lock.toml"),
    `provider = "${provider}"\n`,
  );
  return dir;
}

function addMigration(dir: string, name: string, sql = "SELECT 1;\n"): void {
  const folder = path.join(dir, "prisma", "migrations", name);
  mkdirSync(folder);
  writeFileSync(path.join(folder, "migration.sql"), sql);
}

function check(dir: string): { status: number | null; output: string } {
  const result = spawnSync(process.execPath, [script], { cwd: dir, encoding: "utf8" });
  return { status: result.status, output: result.stderr };
}

describe("check-migrations", () => {
  test("accepts a project without a migrations folder", () => {
    const dir = mkdtempSync(path.join(tmpdir(), "check-migrations-"));
    expect(check(dir).status).toBe(0);
  });

  test("accepts well-formed migrations from the past", () => {
    const dir = project();
    addMigration(dir, "20260101000000_init");
    addMigration(dir, "20260102120000_add_sessions");
    expect(check(dir).status).toBe(0);
  });

  test("rejects a folder name that is not timestamp_snake_case", () => {
    const dir = project();
    addMigration(dir, "add-users");
    expect(check(dir).output).toContain("expected <YYYYMMDDHHMMSS>_<snake_case_name>");
  });

  test("rejects a timestamp that is not a real date", () => {
    const dir = project();
    addMigration(dir, "20261340000000_bad_month");
    expect(check(dir).output).toContain("not a real date");
  });

  test("rejects a timestamp in the future", () => {
    const dir = project();
    addMigration(dir, "29991212000001_made_up");
    expect(check(dir).output).toContain("in the future");
  });

  test("rejects two migrations with the same timestamp", () => {
    const dir = project();
    addMigration(dir, "20260101000000_first");
    addMigration(dir, "20260101000000_second");
    expect(check(dir).output).toContain("same timestamp as 20260101000000_first");
  });

  test("rejects an empty migration.sql", () => {
    const dir = project();
    addMigration(dir, "20260101000000_empty", "\n");
    expect(check(dir).output).toContain("migration.sql is missing or empty");
  });

  test("rejects a lock file for another provider", () => {
    const dir = project();
    writeFileSync(
      path.join(dir, "prisma", "migrations", "migration_lock.toml"),
      'provider = "other"\n',
    );
    addMigration(dir, "20260101000000_init");
    expect(check(dir).output).toContain(
      'provider "other" differs from schema.prisma provider "{{DB_PROVIDER}}"',
    );
  });
});
