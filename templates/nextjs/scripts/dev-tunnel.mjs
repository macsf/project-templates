// Dev database tunnel: forwards a local port to a {{DB_LABEL}} server behind Cloudflare Access.
// Config comes from env (.env.vars / .env.secrets after `pnpm env:merge`), nothing is hard-coded:
//   DB_TUNNEL_HOSTNAME      Cloudflare Access hostname of the database (e.g. db.example.com)
//   DB_TUNNEL_PORT          local port to listen on (default {{DB_PORT}})
//   CF_ACCESS_CLIENT_ID     Access service token id
//   CF_ACCESS_CLIENT_SECRET Access service token secret
// Requires the `cloudflared` binary on PATH.
import { spawn } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import net from "node:net";
import { join } from "node:path";
import { parse } from "dotenv";

const LOCAL_HOST = "127.0.0.1";

function loadLocalEnv(cwd, env) {
  for (const file of [".env.local", ".env", ".env.secrets", ".env.vars"]) {
    const path = join(cwd, file);
    if (!existsSync(path)) continue;
    for (const [key, value] of Object.entries(parse(readFileSync(path, "utf8")))) {
      if (env[key] === undefined || env[key] === "") env[key] = value;
    }
  }
  return env;
}

function isPortListening(host, port) {
  return new Promise((resolve) => {
    const socket = net.createConnection({ host, port });
    socket.once("connect", () => {
      socket.destroy();
      resolve(true);
    });
    socket.once("error", () => {
      socket.destroy();
      resolve(false);
    });
  });
}

function fail(message) {
  console.error(`dev:tunnel: ${message}`);
  process.exit(1);
}

async function main() {
  const env = loadLocalEnv(process.cwd(), { ...process.env });
  const hostname = env.DB_TUNNEL_HOSTNAME?.trim();
  const port = Number(env.DB_TUNNEL_PORT?.trim() || {{DB_PORT}});
  const clientId = env.CF_ACCESS_CLIENT_ID?.trim();
  const clientSecret = env.CF_ACCESS_CLIENT_SECRET?.trim();

  if (!hostname) fail("DB_TUNNEL_HOSTNAME is not set (see .env.vars.example).");
  if (!hostname.includes(".")) {
    fail(
      `DB_TUNNEL_HOSTNAME "${hostname}" is not a hostname. Use the Cloudflare Access hostname, not an SSH alias.`,
    );
  }
  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    fail(`DB_TUNNEL_PORT "${env.DB_TUNNEL_PORT}" is not a valid port.`);
  }
  const missing = [];
  if (!clientId) missing.push("CF_ACCESS_CLIENT_ID");
  if (!clientSecret) missing.push("CF_ACCESS_CLIENT_SECRET");
  if (missing.length > 0) fail(`${missing.join(" and ")} not set (see .env.secrets.example).`);

  if (await isPortListening(LOCAL_HOST, port)) {
    console.log(`dev:tunnel already listening on ${LOCAL_HOST}:${port}`);
    return;
  }

  const child = spawn(
    "cloudflared",
    [
      "access",
      "tcp",
      "--hostname",
      hostname,
      "--url",
      `${LOCAL_HOST}:${port}`,
      "--service-token-id",
      clientId,
      "--service-token-secret",
      clientSecret,
    ],
    { stdio: "inherit" },
  );

  for (const signal of ["SIGINT", "SIGTERM"]) {
    process.on(signal, () => child.kill(signal));
  }
  child.on("error", (err) => fail(`failed to start cloudflared: ${err.message}`));
  child.on("exit", (code, signal) => {
    if (signal) {
      process.kill(process.pid, signal);
      return;
    }
    process.exit(code ?? 0);
  });
}

main();
