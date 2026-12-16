import { sql } from "@/lib/db";
import { clearedSessionCookie, currentUser } from "@/lib/auth";
import { handle, json } from "@/lib/http";

export const POST = handle(async (req: Request) => {
  const user = await currentUser(req);
  if (user) await sql`delete from sessions where token_hash = ${user.session_hash}`;
  return json({ ok: true }, 200, { "Set-Cookie": clearedSessionCookie() });
});
