import { sql } from "@/lib/db";
import { createSession, hash } from "@/lib/auth";
import { HttpError, handle, json, readJson } from "@/lib/http";

// The Mac app trades the one-time code for its own long-lived token
export const POST = handle(async (req: Request) => {
  const body = await readJson<{ code?: string; device?: string }>(req);
  if (typeof body.code !== "string" || body.code.length > 100) throw new HttpError(400, "Missing code");
  const rows = await sql<{ user_id: string }[]>`
    delete from app_handoffs where code_hash = ${hash(body.code)} and expires_at > now() returning user_id`;
  if (!rows[0]) throw new HttpError(400, "That sign-in expired. Try again.");
  const device = typeof body.device === "string" ? body.device.slice(0, 80) : "Mac";
  const token = await createSession(rows[0].user_id, "app", device);
  return json({ token });
});
