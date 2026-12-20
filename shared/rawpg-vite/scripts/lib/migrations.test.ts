import { describe, expect, test } from "vitest";
import { bangkokVersion, parseFiles, planDown, planUp, versionToDate } from "./migrations.mjs";

type Migration = { version: string; name: string; up: string; down: string; baseline: boolean };
type Row = { version: string; name: string };
type Action = { type: string; migration?: Migration };

function files(...versions: string[]): string[] {
  return versions.flatMap((v) => [`${v}_x.up.sql`, `${v}_x.down.sql`]);
}

function migrations(...versions: string[]): Migration[] {
  return parseFiles(files(...versions)) as Migration[];
}

function rows(...versions: string[]): Row[] {
  return versions.map((version) => ({ version, name: "x" }));
}

const BASELINE_FILES = [
  "20260201000000_baseline.up.sql",
  "20260201000000_baseline.down.sql",
  "20260301000000_add_x.up.sql",
  "20260301000000_add_x.down.sql",
];

describe("parseFiles", () => {
  test("sorts migrations by version", () => {
    const list = migrations("20260301000000", "20260101000000");
    expect(list.map((m) => m.version)).toEqual(["20260101000000", "20260301000000"]);
  });

  test("rejects a name that is not timestamp_snake_case", () => {
    expect(() => parseFiles(["add-users.up.sql"])).toThrow("expected <YYYYMMDDHHMMSS>");
  });

  test("rejects a migration without a down file", () => {
    expect(() => parseFiles(["20260101000000_x.up.sql"])).toThrow(".down.sql file is missing");
  });

  test("rejects two migrations that share a version", () => {
    expect(() =>
      parseFiles([
        "20260101000000_a.up.sql",
        "20260101000000_a.down.sql",
        "20260101000000_b.up.sql",
      ]),
    ).toThrow("is used by two migrations");
  });

  test("marks the migration named baseline", () => {
    const list = parseFiles(["20260101000000_baseline.up.sql", "20260101000000_baseline.down.sql"]);
    expect((list[0] as Migration).baseline).toBe(true);
  });
});

describe("planUp", () => {
  test("applies everything to an empty database in version order", () => {
    const plan = planUp({
      migrations: migrations("20260101000000", "20260201000000"),
      applied: [],
    });
    expect(plan.map((a: Action) => a.migration?.version)).toEqual([
      "20260101000000",
      "20260201000000",
    ]);
  });

  test("finds nothing to apply on a second run", () => {
    const list = migrations("20260101000000", "20260201000000");
    expect(planUp({ migrations: list, applied: rows("20260101000000", "20260201000000") })).toEqual(
      [],
    );
  });

  test("applies only the migrations newer than the applied ones", () => {
    const list = migrations("20260101000000", "20260201000000");
    expect(planUp({ migrations: list, applied: rows("20260101000000") })).toHaveLength(1);
  });

  test("throws on a migration that sorts below the latest applied", () => {
    const list = migrations("20260101000000", "20260201000000", "20260301000000");
    expect(() =>
      planUp({ migrations: list, applied: rows("20260101000000", "20260301000000") }),
    ).toThrow("would be skipped");
  });

  test("throws when an applied migration has no file", () => {
    expect(() =>
      planUp({ migrations: migrations("20260101000000"), applied: rows("20250101000000") }),
    ).toThrow("has no file");
  });
});

describe("planUp with a baseline", () => {
  const list = parseFiles(BASELINE_FILES);

  test("runs the baseline and the rest on a fresh database", () => {
    expect(planUp({ migrations: list, applied: [] })).toHaveLength(2);
  });

  test("replaces old history with the baseline row and does not run the baseline SQL", () => {
    const plan = planUp({ migrations: list, applied: rows("20260101000000", "20260201000000") });
    expect(plan.map((a: Action) => a.type)).toEqual(["replace-with-baseline", "apply"]);
  });

  test("finds only the new migration once the baseline row exists", () => {
    const applied = [{ version: "20260201000000", name: "baseline" }];
    expect(planUp({ migrations: list, applied }).map((a: Action) => a.migration?.version)).toEqual([
      "20260301000000",
    ]);
  });

  test("refuses a database behind the squash point", () => {
    expect(() => planUp({ migrations: list, applied: rows("20260101000000") })).toThrow(
      "behind the squash point",
    );
  });

  test("throws on a migration that sorts below the baseline", () => {
    const bad = parseFiles([
      "20260101000000_old.up.sql",
      "20260101000000_old.down.sql",
      ...BASELINE_FILES,
    ]);
    expect(() => planUp({ migrations: bad, applied: [] })).toThrow("sorts below the baseline");
  });
});

describe("planDown", () => {
  const list = migrations("20260101000000", "20260201000000", "20260301000000");
  const applied = rows("20260101000000", "20260201000000", "20260301000000");

  test("reverts the newest migration by default", () => {
    expect(planDown({ migrations: list, applied }).map((m: Migration) => m.version)).toEqual([
      "20260301000000",
    ]);
  });

  test("reverts everything newest first with all", () => {
    expect(
      planDown({ migrations: list, applied, all: true }).map((m: Migration) => m.version),
    ).toEqual(["20260301000000", "20260201000000", "20260101000000"]);
  });
});

describe("bangkok versions", () => {
  test("writes the Bangkok wall clock, seven hours ahead of UTC", () => {
    expect(bangkokVersion(new Date("2026-12-20T20:30:15Z"))).toBe("20261221033015");
  });

  test("reads a version back to the same instant", () => {
    expect(versionToDate("20261221033015")?.toISOString()).toBe("2026-12-20T20:30:15.000Z");
  });

  test("returns null for a date that does not exist", () => {
    expect(versionToDate("20261340000000")).toBeNull();
  });
});
