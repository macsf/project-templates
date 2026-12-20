#!/usr/bin/env node
// Writes the build label shown in the app: "Build <n> - <YYMMDDhhmm>".
// n = first-parent commit count on main + 1 (the commit being made). Time = now in Asia/Bangkok.
// Run by the pre-commit hook. Never edit the output file by hand.
// Usage: node scripts/build-info.mjs <output.json>
/* global process, console */
import { execFileSync } from "node:child_process";
import { writeFileSync } from "node:fs";

const out = process.argv[2];
if (!out) {
  console.error("Usage: node scripts/build-info.mjs <output.json>");
  process.exit(1);
}

function commitCount() {
  for (const ref of ["main", "master", "HEAD"]) {
    try {
      const raw = execFileSync("git", ["rev-list", "--first-parent", "--count", ref], {
        encoding: "utf8",
        stdio: ["ignore", "pipe", "ignore"],
      });
      return Number(raw.trim());
    } catch {
      // ref missing (first commit): try the next one
    }
  }
  return 0;
}

const parts = Object.fromEntries(
  new Intl.DateTimeFormat("en-GB", {
    timeZone: "Asia/Bangkok",
    year: "2-digit",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    hourCycle: "h23",
  })
    .formatToParts(new Date())
    .map((p) => [p.type, p.value]),
);

const stamp = `${parts.year}${parts.month}${parts.day}${parts.hour}${parts.minute}`;
const n = commitCount() + 1;
const info = { n, stamp, label: `Build ${n} - ${stamp}` };

writeFileSync(out, `${JSON.stringify(info, null, 2)}\n`);
console.log(`build-info: ${info.label}`);
