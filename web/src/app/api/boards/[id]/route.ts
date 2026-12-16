import { sql } from "@/lib/db";
import { requireUser } from "@/lib/auth";
import { boardFor, boardJson } from "@/lib/boards";
import { handle, json, readJson } from "@/lib/http";

type Ctx = { params: Promise<{ id: string }> };

export const GET = handle(async (req: Request, ctx: Ctx) => {
  const user = await requireUser(req);
  return json(boardJson(await boardFor(user, (await ctx.params).id)));
});

export const PATCH = handle(async (req: Request, ctx: Ctx) => {
  const user = await requireUser(req);
  const board = await boardFor(user, (await ctx.params).id);
  const { name } = await readJson<{ name?: string }>(req);
  const clean = (typeof name === "string" ? name.trim() : "").slice(0, 120);
  if (clean) await sql`update boards set name = ${clean}, updated_at = now() where id = ${board.id}`;
  return json({ ok: true });
});

// The owner deletes it for everyone; anyone else just leaves it
export const DELETE = handle(async (req: Request, ctx: Ctx) => {
  const user = await requireUser(req);
  const { id } = await ctx.params;
  const owned = await sql`delete from boards where id = ${id} and owner_id = ${user.id} returning id`;
  if (!owned.length) await sql`delete from board_members where board_id = ${id} and user_id = ${user.id}`;
  return json({ ok: true });
});
