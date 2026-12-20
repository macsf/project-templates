import { spawnSync } from "node:child_process";
import { mkdirSync, mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, test } from "vitest";
import { bangkokVersion } from "./lib/migrations.mjs";

const script = path.join(path.dirname(fileURLToPath(import.meta.url)), "check-migrations.mjs");

function project(): string {
  const dir = mkdtempSync(path.join(tmpdir(), "check-migrations-"));
  mkdirSync(path.join(dir, "db", "migrations"), { recursive: true });
  return dir;
}

function add(dir: string, file: string, sql: string): void {
  writeFileSync(path.join(dir, "db", "migrations", file), sql);
}

function addPair(dir: string, base: string, up = "SELECT 1;\n", down = "SELECT 2;\n"): void {
  add(dir, `${base}.up.sql`, up);
  add(dir, `${base}.down.sql`, down);
}

function check(dir: string): { status: number | null; output: string } {
  const result = spawnSync(process.execPath, [script], { cwd: dir, encoding: "utf8" });
  return { status: result.status, output: result.stderr };
}

describe("check-migrations (db/migrations)", () => {
  test("accepts a project without migrations", () => {
    expect(check(mkdtempSync(path.join(tmpdir(), "check-migrations-"))).status).toBe(0);
  });

  test("accepts well-formed pairs from the past", () => {
    const dir = project();
    addPair(dir, "20260101000000_init");
    expect(check(dir).status).toBe(0);
  });

  test("accepts a migration the generator would write right now", () => {
    const dir = project();
    addPair(dir, `${bangkokVersion(new Date())}_just_now`);
    expect(check(dir).status).toBe(0);
  });

  test("rejects a file that is not version_name.up.sql", () => {
    const dir = project();
    add(dir, "add-users.sql", "SELECT 1;");
    expect(check(dir).output).toContain("expected <YYYYMMDDHHMMSS>_<snake_case_name>");
  });

  test("rejects a version that is not a real date", () => {
    const dir = project();
    addPair(dir, "20261340000000_bad_month");
    expect(check(dir).output).toContain("not a real date");
  });

  test("rejects a version in the future", () => {
    const dir = project();
    addPair(dir, "29991212000001_made_up");
    expect(check(dir).output).toContain("in the future");
  });

  test("rejects two migrations that share a version", () => {
    const dir = project();
    addPair(dir, "20260101000000_first");
    addPair(dir, "20260101000000_second");
    expect(check(dir).output).toContain("same version as first");
  });

  test("rejects a migration without a down file", () => {
    const dir = project();
    add(dir, "20260101000000_lonely.up.sql", "SELECT 1;");
    expect(check(dir).output).toContain("the .down.sql file is missing");
  });

  test("rejects an up file that holds only a comment", () => {
    const dir = project();
    addPair(dir, "20260101000000_empty", "-- empty: apply\n");
    expect(check(dir).output).toContain("the up file has no SQL");
  });

  test("rejects a comment-only down file without an irreversible line", () => {
    const dir = project();
    addPair(dir, "20260101000000_nodown", "SELECT 1;", "-- revert\n");
    expect(check(dir).output).toContain("irreversible");
  });

  test("accepts a down file that says why it is irreversible", () => {
    const dir = project();
    addPair(
      dir,
      "20260101000000_drop_col",
      "SELECT 1;",
      "-- irreversible: the dropped data is gone\n",
    );
    expect(check(dir).status).toBe(0);
  });
});
