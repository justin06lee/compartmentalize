import { sql } from "@/lib/db";
import { requireUser } from "@/lib/auth";
import { boardFor, readBody } from "@/lib/boards";
import { HttpError, handle, json } from "@/lib/http";

type Ctx = { params: Promise<{ id: string }> };
export const maxDuration = 60;

// Adds a batch of changes at the end of the board's order
export const POST = handle(async (req: Request, ctx: Ctx) => {
  const user = await requireUser(req);
  const board = await boardFor(user, (await ctx.params).id);
  const author = req.headers.get("x-author") ?? "";
  const batch = Number(req.headers.get("x-batch") ?? "-1");
  if (!/^[A-Za-z0-9_-]{4,64}$/.test(author) || !Number.isSafeInteger(batch) || batch < 0) throw new HttpError(400, "Bad author or batch");
  const data = await readBody(req);
  if (!data.length) throw new HttpError(400, "Empty batch");
  const seq = await sql.begin(async (tx) => {
    // The row lock makes every board's order one line, with no gaps
    const b = await tx<{ head_seq: string }[]>`update boards set head_seq = head_seq + 1, updated_at = now() where id = ${board.id} returning head_seq`;
    const s = b[0].head_seq;
    await tx`insert into ops (board_id, seq, author, batch, data) values (${board.id}, ${s}, ${author}, ${batch}, ${data})`;
    return Number(s);
  });
  return json({ seq });
});

// Everything after ?after=, waiting up to ?wait= seconds for something new.
// Frames: seq u64, batch u64, author length u8, author, data length u32, data (big-endian)
export const GET = handle(async (req: Request, ctx: Ctx) => {
  const user = await requireUser(req);
  const board = await boardFor(user, (await ctx.params).id);
  const q = new URL(req.url).searchParams;
  const after = Number(q.get("after") ?? "0");
  const wait = Math.min(25, Math.max(0, Number(q.get("wait") ?? "0")));
  if (!Number.isSafeInteger(after) || after < 0) throw new HttpError(400, "Bad after");

  const deadline = Date.now() + wait * 1000;
  let head = Number(board.head_seq);
  while (head <= after && Date.now() < deadline && !req.signal.aborted) {
    await new Promise((r) => setTimeout(r, 400));
    const b = await sql<{ head_seq: string }[]>`select head_seq from boards where id = ${board.id}`;
    head = Number(b[0]?.head_seq ?? 0);
  }
  if (head <= after) return new Response(new Uint8Array(0), { headers: { "Content-Type": "application/octet-stream", "X-Head-Seq": String(head) } });

  const first = await sql<{ seq: string }[]>`select min(seq) as seq from ops where board_id = ${board.id}`;
  if (first[0]?.seq && Number(first[0].seq) > after + 1)
    throw new HttpError(410, "Too far behind; load the snapshot");

  const rows = await sql<{ seq: string; batch: string; author: string; data: Buffer }[]>`
    select seq, batch, author, data from ops where board_id = ${board.id} and seq > ${after}
    order by seq limit 400`;
  const chunks: Buffer[] = [];
  let total = 0;
  for (const r of rows) {
    if (total > 3 * 1024 * 1024 && chunks.length) break;
    const a = Buffer.from(r.author);
    const h = Buffer.alloc(17);
    h.writeBigUInt64BE(BigInt(r.seq), 0);
    h.writeBigUInt64BE(BigInt(r.batch), 8);
    h.writeUInt8(a.length, 16);
    const len = Buffer.alloc(4);
    len.writeUInt32BE(r.data.length, 0);
    chunks.push(h, a, len, r.data);
    total += 21 + a.length + r.data.length;
  }
  return new Response(new Uint8Array(Buffer.concat(chunks)), { headers: { "Content-Type": "application/octet-stream", "X-Head-Seq": String(head) } });
});
