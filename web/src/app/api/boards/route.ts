import { sql } from "@/lib/db";
import { isSubscribed, requireUser } from "@/lib/auth";
import { boardJson, type Board } from "@/lib/boards";
import { HttpError, handle, json, readJson } from "@/lib/http";

export const GET = handle(async (req: Request) => {
  const user = await requireUser(req);
  const rows = await sql<(Board & { is_owner: boolean })[]>`
    select b.*, (b.owner_id = ${user.id}) as is_owner from boards b
    where b.owner_id = ${user.id} or exists (select 1 from board_members m where m.board_id = b.id and m.user_id = ${user.id})
    order by b.updated_at desc limit 500`;
  return json({ subscribed: isSubscribed(user), boards: rows.map(boardJson) });
});

export const POST = handle(async (req: Request) => {
  const user = await requireUser(req);
  if (!isSubscribed(user)) throw new HttpError(402, "Sync needs a subscription");
  const { name } = await readJson<{ name?: string }>(req);
  const clean = (typeof name === "string" ? name.trim() : "").slice(0, 120) || "Untitled";
  const count = await sql<{ n: number }[]>`select count(*)::int as n from boards where owner_id = ${user.id}`;
  if (count[0].n >= 1000) throw new HttpError(400, "That's a lot of boards. Delete some first.");
  const rows = await sql<(Board & { is_owner: boolean })[]>`
    insert into boards (owner_id, name) values (${user.id}, ${clean}) returning *, true as is_owner`;
  return json(boardJson(rows[0]), 201);
});
