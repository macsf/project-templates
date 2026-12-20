import type { Request, Response, NextFunction } from "express";
import crypto from "crypto";
import { env } from "../config/env.js";
import { query, queryOne, type UserRow } from "../lib/db.js";

const SESSION_COOKIE_NAME = "{{PROJECT_NAME}}_session";
const SESSION_MAX_AGE_MS = 7 * 24 * 60 * 60 * 1000; // 7 days

// ── HMAC helpers ───────────────────────────────────────────────────────────────

function sign(token: string): string {
  return crypto.createHmac("sha256", env.SESSION_SECRET).update(token).digest("base64url");
}

function createSigned(token: string): string {
  return `${token}.${sign(token)}`;
}

function verify(signed: string): string | null {
  const dotIndex = signed.lastIndexOf(".");
  if (dotIndex === -1) return null;
  const token = signed.slice(0, dotIndex);
  const sig = signed.slice(dotIndex + 1);
  const expected = sign(token);
  const given = Buffer.from(sig);
  const wanted = Buffer.from(expected);
  if (given.length !== wanted.length || !crypto.timingSafeEqual(given, wanted)) return null;
  return token;
}

// ── Session token ──────────────────────────────────────────────────────────────

function generateToken(): string {
  return crypto.randomBytes(32).toString("hex");
}

// ── Cookie helpers ─────────────────────────────────────────────────────────────

export function setSessionCookie(res: Response, signedToken: string) {
  res.cookie(SESSION_COOKIE_NAME, signedToken, {
    httpOnly: true,
    secure: env.NODE_ENV === "production",
    sameSite: "lax",
    maxAge: SESSION_MAX_AGE_MS,
    path: "/",
  });
}

export function clearSessionCookie(res: Response) {
  res.clearCookie(SESSION_COOKIE_NAME, { path: "/" });
}

// ── Session creation / deletion ────────────────────────────────────────────────

export async function createSession(res: Response, userId: string): Promise<void> {
  const token = generateToken();
  const expiresAt = new Date(Date.now() + SESSION_MAX_AGE_MS);

  // Expired sessions are only deleted when their own token comes back, so purge them here.
  await query("DELETE FROM sessions WHERE expires_at < now()");
  await query("INSERT INTO sessions (user_id, token, expires_at) VALUES ($1, $2, $3)", [
    userId,
    token,
    expiresAt,
  ]);

  setSessionCookie(res, createSigned(token));
}

export async function deleteSession(req: Request, res: Response): Promise<void> {
  const signedToken = req.cookies?.[SESSION_COOKIE_NAME] as string | undefined;
  if (signedToken) {
    const token = verify(signedToken);
    if (token) {
      await query("DELETE FROM sessions WHERE token = $1", [token]).catch(() => null);
    }
  }
  clearSessionCookie(res);
}

// ── Session validation middleware ──────────────────────────────────────────────

export type SessionUser = {
  id: string;
  email: string;
  name: string | null;
  picture: string | null;
};

declare global {
  // eslint-disable-next-line @typescript-eslint/no-namespace
  namespace Express {
    interface Request {
      user?: SessionUser;
    }
  }
}

export async function findOrCreateDevUser(): Promise<UserRow> {
  const email = env.DEV_USER_EMAIL ?? "dev@local.test";
  // One statement, so parallel first requests cannot collide on the unique email.
  const created = await queryOne<UserRow>(
    `INSERT INTO users (email, name) VALUES ($1, $2)
     ON CONFLICT (email) DO UPDATE SET email = EXCLUDED.email
     RETURNING *`,
    [email, env.DEV_USER_NAME ?? "Dev User"],
  );
  if (!created) throw new Error("could not create the dev user");
  return created;
}

export async function loadSession(req: Request, _res: Response, next: NextFunction): Promise<void> {
  // Dev bypass
  if (env.DEV_BYPASS_AUTH) {
    const devUser = await findOrCreateDevUser();
    req.user = {
      id: devUser.id,
      email: devUser.email,
      name: devUser.name,
      picture: devUser.picture,
    };
    return next();
  }

  const signedToken = req.cookies?.[SESSION_COOKIE_NAME] as string | undefined;
  if (!signedToken) return next();

  const token = verify(signedToken);
  if (!token) return next();

  const row = await queryOne<UserRow & { expires_at: Date }>(
    `SELECT u.id, u.google_id, u.email, u.name, u.picture, s.expires_at
       FROM sessions s JOIN users u ON u.id = s.user_id
      WHERE s.token = $1`,
    [token],
  );

  if (!row || row.expires_at < new Date()) {
    if (row) await query("DELETE FROM sessions WHERE token = $1", [token]).catch(() => null);
    return next();
  }

  req.user = { id: row.id, email: row.email, name: row.name, picture: row.picture };

  next();
}
