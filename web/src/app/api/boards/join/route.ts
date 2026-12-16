import { sql } from "@/lib/db";
import { hash, isSubscribed, requireUser } from "@/lib/auth";
import { boardJson, type Board } from "@/lib/boards";
import { HttpError, handle, json, readJson } from "@/lib/http";

export const POST = handle(async (req: Request) => {
  const user = await requireUser(req);
  const { token } = await readJson<{ token?: string }>(req);
  if (typeof token !== "string" || token.length > 100) throw new HttpError(400, "That isn't an invite");
  const rows = await sql<(Board & { owner_status: string | null; owner_end: Date | null })[]>`
    select b.*, o.sub_status as owner_status, o.sub_period_end as owner_end
    from board_invites i join boards b on b.id = i.board_id join users o on o.id = b.owner_id
    where i.token_hash = ${hash(token)}`;
  const b = rows[0];
  if (!b) throw new HttpError(404, "That invite doesn't work any more");
  if (!isSubscribed({ sub_status: b.owner_status, sub_period_end: b.owner_end })) throw new HttpError(402, "This board's owner no longer has Sync");
  if (b.owner_id !== user.id)
    await sql`insert into board_members (board_id, user_id) values (${b.id}, ${user.id}) on conflict do nothing`;
  return json(boardJson({ ...b, is_owner: b.owner_id === user.id }));
});
