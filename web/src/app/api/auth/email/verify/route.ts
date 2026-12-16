import { sql } from "@/lib/db";
import { appCallback, cleanState, createAppHandoff, createSession, hash, normalizeEmail, sameHash, sessionCookie, upsertUser } from "@/lib/auth";
import { HttpError, handle, json, readJson } from "@/lib/http";

// Checks the code; signs the browser in (and hands off to the Mac app if it asked)
export const POST = handle(async (req: Request) => {
  const body = await readJson<{ email?: string; code?: string; appState?: string }>(req);
  const email = normalizeEmail(body.email);
  const code = String(body.code ?? "").replace(/\D/g, "");
  const rows = await sql<{ code_hash: string; expires_at: Date; attempts: number }[]>`
    update email_codes set attempts = attempts + 1 where email = ${email}
    returning code_hash, expires_at, attempts`;
  const row = rows[0];
  if (!row || row.expires_at.getTime() < Date.now() || row.attempts > 5)
    throw new HttpError(400, "That code has expired. Send a new one.");
  if (code.length !== 6 || !sameHash(hash(code), row.code_hash)) throw new HttpError(400, "That code isn't right");
  await sql`delete from email_codes where email = ${email}`;

  const userId = await upsertUser({ email });
  const token = await createSession(userId, "web");
  const state = cleanState(body.appState);
  const next = state ? appCallback(await createAppHandoff(userId), state) : "/account";
  return json({ ok: true, next }, 200, { "Set-Cookie": sessionCookie(token) });
});
