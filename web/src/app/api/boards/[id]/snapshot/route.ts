import { sql } from "@/lib/db";
import { requireUser } from "@/lib/auth";
import { boardFor, readBody } from "@/lib/boards";
import { HttpError, handle, json } from "@/lib/http";

type Ctx = { params: Promise<{ id: string }> };
const LIVE = "live";

// One part of the board as of snapshot_seq
export const GET = handle(async (req: Request, ctx: Ctx) => {
  const user = await requireUser(req);
  const board = await boardFor(user, (await ctx.params).id);
  const part = Number(new URL(req.url).searchParams.get("part") ?? "0");
  const rows = await sql<{ data: Buffer }[]>`
    select data from snapshot_parts where board_id = ${board.id} and upload_id = ${LIVE} and part = ${part}`;
  if (!rows[0]) throw new HttpError(404, "No such part");
  return new Response(new Uint8Array(rows[0].data), {
    headers: { "Content-Type": "application/octet-stream", "X-Snapshot-Seq": board.snapshot_seq, "X-Snapshot-Parts": String(board.snapshot_parts) },
  });
});

// ?upload=<id>&part=<n> stages a part; ?upload=<id>&commit=<parts>&seq=<seq> swaps the staged snapshot in
export const POST = handle(async (req: Request, ctx: Ctx) => {
  const user = await requireUser(req);
  const board = await boardFor(user, (await ctx.params).id);
  const q = new URL(req.url).searchParams;
  const upload = q.get("upload") ?? "";
  if (!/^[A-Za-z0-9_-]{8,40}$/.test(upload) || upload === LIVE) throw new HttpError(400, "Bad upload id");

  if (q.has("commit")) {
    const parts = Number(q.get("commit"));
    const seq = Number(q.get("seq"));
    if (!Number.isInteger(parts) || parts < 1 || parts > 512 || !Number.isInteger(seq) || seq < 0) throw new HttpError(400, "Bad commit");
    const done = await sql.begin(async (tx) => {
      const b = await tx<{ snapshot_seq: string; snapshot_parts: number; head_seq: string }[]>`select snapshot_seq, snapshot_parts, head_seq from boards where id = ${board.id} for update`;
      if (seq > Number(b[0].head_seq)) throw new HttpError(400, "Snapshot is ahead of the board");
      // Someone sent a newer one (a new board's first snapshot is at 0)
      if (seq < Number(b[0].snapshot_seq) || (seq === Number(b[0].snapshot_seq) && b[0].snapshot_parts > 0)) return false;
      const staged = await tx<{ n: number; bytes: string }[]>`
        select count(*)::int as n, coalesce(sum(length(data)), 0)::bigint as bytes
        from snapshot_parts where board_id = ${board.id} and upload_id = ${upload}`;
      if (staged[0].n !== parts) throw new HttpError(400, "Missing parts");
      await tx`delete from snapshot_parts where board_id = ${board.id} and upload_id = ${LIVE}`;
      await tx`update snapshot_parts set upload_id = ${LIVE} where board_id = ${board.id} and upload_id = ${upload}`;
      await tx`update boards set snapshot_seq = ${seq}, snapshot_parts = ${parts}, snapshot_bytes = ${staged[0].bytes}, updated_at = now() where id = ${board.id}`;
      // Ops the snapshot already holds aren't needed once nobody can still be
      // catching up on them (a Mac asleep with the board open, for a week)
      await tx`delete from ops where board_id = ${board.id} and seq <= ${seq} and created_at < now() - interval '7 days'`;
      return true;
    });
    return json({ ok: true, used: done });
  }

  const part = Number(q.get("part"));
  if (!Number.isInteger(part) || part < 0 || part >= 512) throw new HttpError(400, "Bad part");
  const data = await readBody(req);
  await sql`delete from snapshot_parts where board_id = ${board.id} and upload_id <> ${LIVE} and upload_id <> ${upload}
            and not exists (select 1 from snapshot_parts p where p.board_id = ${board.id} and p.upload_id = ${upload})`;
  await sql`insert into snapshot_parts (board_id, upload_id, part, data) values (${board.id}, ${upload}, ${part}, ${data})
            on conflict (board_id, upload_id, part) do update set data = excluded.data`;
  return json({ ok: true });
});
