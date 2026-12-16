import { sql } from "./db";
import { HttpError } from "./http";
import { isSubscribed, type User } from "./auth";

export type Board = {
  id: string;
  owner_id: string;
  name: string;
  head_seq: string;
  snapshot_seq: string;
  snapshot_parts: number;
  snapshot_bytes: string;
  updated_at: Date;
};

export const MAX_BODY = 4 * 1024 * 1024;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// A board you own or were invited to, while its owner has Sync
export async function boardFor(user: User, id: string): Promise<Board & { is_owner: boolean }> {
  if (!UUID.test(id)) throw new HttpError(404, "No such board");
  const rows = await sql<(Board & { owner_status: string | null; owner_end: Date | null; is_owner: boolean })[]>`
    select b.*, o.sub_status as owner_status, o.sub_period_end as owner_end, (b.owner_id = ${user.id}) as is_owner
    from boards b join users o on o.id = b.owner_id
    where b.id = ${id} and (b.owner_id = ${user.id} or exists (
      select 1 from board_members m where m.board_id = b.id and m.user_id = ${user.id}))`;
  const b = rows[0];
  if (!b) throw new HttpError(404, "No such board");
  if (!isSubscribed({ sub_status: b.owner_status, sub_period_end: b.owner_end }))
    throw new HttpError(402, b.is_owner ? "Sync needs a subscription" : "This board's owner no longer has Sync");
  return b;
}

export async function readBody(req: Request): Promise<Buffer> {
  const length = Number(req.headers.get("content-length") ?? "0");
  if (length > MAX_BODY) throw new HttpError(413, "Too big; send it in parts");
  const buf = Buffer.from(await req.arrayBuffer());
  if (buf.length > MAX_BODY) throw new HttpError(413, "Too big; send it in parts");
  return buf;
}

export function boardJson(b: Board & { is_owner?: boolean }) {
  return {
    id: b.id,
    name: b.name,
    owner: b.is_owner ?? undefined,
    headSeq: Number(b.head_seq),
    snapshotSeq: Number(b.snapshot_seq),
    snapshotParts: b.snapshot_parts,
    snapshotBytes: Number(b.snapshot_bytes),
    updatedAt: b.updated_at,
  };
}
