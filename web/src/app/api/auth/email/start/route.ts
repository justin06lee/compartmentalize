import { sql } from "@/lib/db";
import { hash, normalizeEmail, sixDigits } from "@/lib/auth";
import { sendCode } from "@/lib/email";
import { HttpError, handle, json, readJson } from "@/lib/http";

// Sends a 6-digit code (at most 5 per email in 15 minutes)
export const POST = handle(async (req: Request) => {
  const body = await readJson<{ email?: string }>(req);
  const email = normalizeEmail(body.email);
  const code = sixDigits();
  const rows = await sql<{ sent_count: number }[]>`
    insert into email_codes (email, code_hash, expires_at)
    values (${email}, ${hash(code)}, now() + interval '10 minutes')
    on conflict (email) do update set
      code_hash = excluded.code_hash, expires_at = excluded.expires_at, attempts = 0,
      sent_count = case when email_codes.window_start < now() - interval '15 minutes' then 1 else email_codes.sent_count + 1 end,
      window_start = case when email_codes.window_start < now() - interval '15 minutes' then now() else email_codes.window_start end
    returning sent_count`;
  if (rows[0].sent_count > 5) throw new HttpError(429, "Too many codes. Try again in a few minutes.");
  await sendCode(email, code);
  return json({ ok: true });
});
