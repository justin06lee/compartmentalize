import { sql } from "@/lib/db";
import { hash, newToken, requireUser } from "@/lib/auth";
import { boardFor } from "@/lib/boards";
import { appUrl, handle, json } from "@/lib/http";

type Ctx = { params: Promise<{ id: string }> };

// A link friends open to join (they need a free account)
export const POST = handle(async (req: Request, ctx: Ctx) => {
  const user = await requireUser(req);
  const board = await boardFor(user, (await ctx.params).id);
  const token = newToken();
  await sql`insert into board_invites (token_hash, board_id) values (${hash(token)}, ${board.id})`;
  return json({ link: `${appUrl()}/join/${token}` });
});
