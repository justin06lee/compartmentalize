import { createHash, randomBytes, randomInt, timingSafeEqual } from "node:crypto";
import { sql } from "./db";
import { HttpError } from "./http";

export const SESSION_COOKIE = "cmp_session";
const WEB_SESSION_DAYS = 60;

export type User = {
  id: string;
  email: string | null;
  name: string | null;
  apple_sub: string | null;
  stripe_customer_id: string | null;
  plan: string | null;
  sub_status: string | null;
  sub_period_end: Date | null;
};

export function hash(value: string): string {
  return createHash("sha256").update(value).digest("hex");
}

export function newToken(): string {
  return randomBytes(32).toString("base64url");
}

export function sameHash(a: string, b: string): boolean {
  const x = Buffer.from(a, "hex");
  const y = Buffer.from(b, "hex");
  return x.length === y.length && timingSafeEqual(x, y);
}

export function normalizeEmail(raw: unknown): string {
  if (typeof raw !== "string") throw new HttpError(400, "Enter your email");
  const email = raw.trim().toLowerCase();
  if (email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) throw new HttpError(400, "That doesn't look like an email address");
  return email;
}

export function sixDigits(): string {
  return randomInt(0, 1_000_000).toString().padStart(6, "0");
}

export async function createSession(userId: string, kind: "web" | "app", device?: string): Promise<string> {
  const token = newToken();
  await sql`insert into sessions (token_hash, user_id, kind, device) values (${hash(token)}, ${userId}, ${kind}, ${device ?? null})`;
  return token;
}

export function sessionCookie(token: string): string {
  const secure = process.env.NODE_ENV === "production" ? "; Secure" : "";
  return `${SESSION_COOKIE}=${token}; Path=/; HttpOnly; SameSite=Lax; Max-Age=${WEB_SESSION_DAYS * 86400}${secure}`;
}

export function clearedSessionCookie(): string {
  return `${SESSION_COOKIE}=; Path=/; HttpOnly; SameSite=Lax; Max-Age=0`;
}

function tokenFrom(req: Request): string | null {
  const auth = req.headers.get("authorization");
  if (auth?.startsWith("Bearer ")) return auth.slice(7).trim() || null;
  const cookie = req.headers.get("cookie") ?? "";
  for (const part of cookie.split(";")) {
    const [k, ...v] = part.trim().split("=");
    if (k === SESSION_COOKIE) return v.join("=") || null;
  }
  return null;
}

export async function currentUser(req: Request): Promise<(User & { session_hash: string }) | null> {
  const token = tokenFrom(req);
  if (!token || token.length > 100) return null;
  const h = hash(token);
  const rows = await sql<(User & { session_hash: string; kind: string; last_used_at: Date })[]>`
    select u.*, s.token_hash as session_hash, s.kind, s.last_used_at
    from sessions s join users u on u.id = s.user_id
    where s.token_hash = ${h}`;
  const row = rows[0];
  if (!row) return null;
  if (row.kind === "web" && Date.now() - row.last_used_at.getTime() > WEB_SESSION_DAYS * 86400_000) return null;
  if (Date.now() - row.last_used_at.getTime() > 3600_000)
    await sql`update sessions set last_used_at = now() where token_hash = ${h}`;
  return row;
}

export async function requireUser(req: Request) {
  const user = await currentUser(req);
  if (!user) throw new HttpError(401, "Sign in first");
  return user;
}

export function isSubscribed(user: Pick<User, "sub_status" | "sub_period_end">): boolean {
  if (user.sub_status !== "active" && user.sub_status !== "trialing" && user.sub_status !== "past_due") return false;
  return !user.sub_period_end || user.sub_period_end.getTime() > Date.now() - 3 * 86400_000;
}

// Finds or makes the account for an email (and/or Apple id)
export async function upsertUser(opts: { email?: string | null; appleSub?: string | null; name?: string | null }): Promise<string> {
  const { email, appleSub, name } = opts;
  if (appleSub) {
    const byApple = await sql<{ id: string }[]>`select id from users where apple_sub = ${appleSub}`;
    if (byApple[0]) return byApple[0].id;
  }
  if (email) {
    const byEmail = await sql<{ id: string }[]>`select id from users where email = ${email}`;
    if (byEmail[0]) {
      if (appleSub) await sql`update users set apple_sub = ${appleSub} where id = ${byEmail[0].id} and apple_sub is null`;
      return byEmail[0].id;
    }
  }
  const made = await sql<{ id: string }[]>`
    insert into users (email, apple_sub, name) values (${email ?? null}, ${appleSub ?? null}, ${name ?? null}) returning id`;
  return made[0].id;
}

// The Mac app's sign-in goes through the website; this one-time code carries it back
export async function createAppHandoff(userId: string): Promise<string> {
  const code = newToken();
  await sql`insert into app_handoffs (code_hash, user_id, expires_at) values (${hash(code)}, ${userId}, now() + interval '5 minutes')`;
  return code;
}

export function appCallback(code: string, state: string): string {
  return `compartment://auth?code=${encodeURIComponent(code)}&state=${encodeURIComponent(state)}`;
}

export function cleanState(raw: string | null | undefined): string | null {
  return raw && /^[A-Za-z0-9_-]{8,64}$/.test(raw) ? raw : null;
}
