// Pure planning for db/migrations. No database access here, so the rules are unit-tested.
// File layout: db/migrations/<YYYYMMDDHHMMSS>_<snake_case_name>.up.sql and .down.sql.
// Versions are Asia/Bangkok wall-clock time (UTC+7), written by `pnpm db:migrate:new`.
// A squashed history is one migration named `baseline`; its version is the latest version it replaces.

export const FILE = /^(\d{14})_([a-z0-9]+(?:_[a-z0-9]+)*)\.(up|down)\.sql$/;
export const BASELINE_NAME = "baseline";

/** Group file names into migrations sorted by version. Throws on a bad name, a missing half or a duplicate version. */
export function parseFiles(fileNames) {
  const byVersion = new Map();
  for (const file of fileNames) {
    const match = FILE.exec(file);
    if (!match) {
      throw new Error(
        `${file}: expected <YYYYMMDDHHMMSS>_<snake_case_name>.up.sql or .down.sql; create migrations with pnpm db:migrate:new <name>`,
      );
    }
    const [, version, name, direction] = match;
    const entry = byVersion.get(version) ?? { version, name, up: null, down: null };
    if (entry.name !== name) {
      throw new Error(`version ${version} is used by two migrations: ${entry.name} and ${name}`);
    }
    entry[direction] = file;
    byVersion.set(version, entry);
  }
  const migrations = [...byVersion.values()].sort((a, b) => a.version.localeCompare(b.version));
  for (const m of migrations) {
    if (!m.up) throw new Error(`${m.version}_${m.name}: the .up.sql file is missing`);
    if (!m.down) throw new Error(`${m.version}_${m.name}: the .down.sql file is missing`);
    m.baseline = m.name === BASELINE_NAME;
  }
  return migrations;
}

/** Bangkok wall-clock version for a Date, as YYYYMMDDHHMMSS. */
export function bangkokVersion(date) {
  const shifted = new Date(date.getTime() + 7 * 60 * 60 * 1000);
  const pad = (n, w = 2) => String(n).padStart(w, "0");
  return (
    pad(shifted.getUTCFullYear(), 4) +
    pad(shifted.getUTCMonth() + 1) +
    pad(shifted.getUTCDate()) +
    pad(shifted.getUTCHours()) +
    pad(shifted.getUTCMinutes()) +
    pad(shifted.getUTCSeconds())
  );
}

/** The instant a Bangkok-time version stands for, or null when it is not a real date. */
export function versionToDate(version) {
  const [y, mo, d, h, mi, s] = [0, 4, 6, 8, 10, 12].map((i, n) =>
    Number(version.slice(i, i + (n === 0 ? 4 : 2))),
  );
  const utc = Date.UTC(y, mo - 1, d, h, mi, s) - 7 * 60 * 60 * 1000;
  const date = new Date(utc);
  return bangkokVersion(date) === version ? date : null;
}

/**
 * What `up` must do. `applied` is the rows of schema_migrations: [{ version, name }].
 * Returns actions in order: optional { type: "replace-with-baseline" }, then { type: "apply", migration }.
 * Throws instead of skipping anything that does not fit.
 */
export function planUp({ migrations, applied }) {
  const baselines = migrations.filter((m) => m.baseline);
  if (baselines.length > 1) throw new Error("only one baseline migration is allowed");
  const baseline = baselines[0];
  if (baseline) {
    const below = migrations.find((m) => !m.baseline && m.version < baseline.version);
    if (below) {
      throw new Error(
        `${below.version}_${below.name} sorts below the baseline ${baseline.version}; delete it or move it after the baseline`,
      );
    }
  }

  const actions = [];
  let current = applied.map((row) => row.version).sort();
  const hasBaselineRow = baseline
    ? applied.some((row) => row.version === baseline.version && row.name === BASELINE_NAME)
    : false;

  if (baseline && current.length > 0 && !hasBaselineRow) {
    const latest = current[current.length - 1];
    if (latest < baseline.version) {
      throw new Error(
        `the database is behind the squash point (latest applied ${latest}, baseline ${baseline.version}); migrate it with the old migrations first`,
      );
    }
    if (latest > baseline.version) {
      throw new Error(
        `the database has ${latest}, newer than the baseline ${baseline.version}, but no baseline row`,
      );
    }
    actions.push({ type: "replace-with-baseline", baseline });
    current = [baseline.version];
  }

  const known = new Set(migrations.map((m) => m.version));
  const unknown = current.find((v) => !known.has(v));
  if (unknown) throw new Error(`applied migration ${unknown} has no file in db/migrations`);

  const done = new Set(current);
  const pending = migrations.filter((m) => !done.has(m.version));
  const latestApplied = current[current.length - 1];
  const late = pending.find((m) => latestApplied !== undefined && m.version < latestApplied);
  if (late) {
    throw new Error(
      `${late.version}_${late.name} sorts below the latest applied ${latestApplied}; it would be skipped. Give it a newer version`,
    );
  }
  for (const migration of pending) actions.push({ type: "apply", migration });
  return actions;
}

/** Which applied migrations `down` reverts, newest first. `applied` is [{ version, name }] as for planUp. */
export function planDown({ migrations, applied, steps = 1, all = false }) {
  const byVersion = new Map(migrations.map((m) => [m.version, m]));
  const newestFirst = applied
    .map((row) => row.version)
    .sort()
    .reverse();
  const unknown = newestFirst.find((v) => !byVersion.has(v));
  if (unknown) throw new Error(`applied migration ${unknown} has no file in db/migrations`);
  const take = all ? newestFirst : newestFirst.slice(0, steps);
  return take.map((v) => byVersion.get(v));
}
