-- Compartmentalize accounts and cloud sync. Idempotent: safe to run again.

create table if not exists users (
  id            uuid primary key default gen_random_uuid(),
  email         text unique,
  apple_sub     text unique,
  name          text,
  stripe_customer_id text unique,
  plan          text,                 -- 'monthly' | 'yearly'
  sub_status    text,                 -- Stripe's subscription status
  sub_period_end timestamptz,
  created_at    timestamptz not null default now()
);

-- Signed-in browsers and Macs. Only a hash of the token is kept.
create table if not exists sessions (
  token_hash    text primary key,
  user_id       uuid not null references users(id) on delete cascade,
  kind          text not null,        -- 'web' | 'app'
  device        text,
  created_at    timestamptz not null default now(),
  last_used_at  timestamptz not null default now()
);
create index if not exists sessions_user on sessions(user_id);

-- 6-digit codes sent by email
create table if not exists email_codes (
  email         text primary key,
  code_hash     text not null,
  expires_at    timestamptz not null,
  attempts      int not null default 0,
  sent_count    int not null default 1,
  window_start  timestamptz not null default now()
);

-- One-time codes that hand a browser sign-in to the Mac app
create table if not exists app_handoffs (
  code_hash     text primary key,
  user_id       uuid not null references users(id) on delete cascade,
  expires_at    timestamptz not null
);

create table if not exists boards (
  id            uuid primary key default gen_random_uuid(),
  owner_id      uuid not null references users(id) on delete cascade,
  name          text not null,
  head_seq      bigint not null default 0,   -- last op in the board's order
  snapshot_seq  bigint not null default -1,  -- the snapshot is the board as of this op
  snapshot_parts int not null default 0,
  snapshot_bytes bigint not null default 0,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create index if not exists boards_owner on boards(owner_id);

create table if not exists board_members (
  board_id      uuid not null references boards(id) on delete cascade,
  user_id       uuid not null references users(id) on delete cascade,
  joined_at     timestamptz not null default now(),
  primary key (board_id, user_id)
);
create index if not exists board_members_user on board_members(user_id);

create table if not exists board_invites (
  token_hash    text primary key,
  board_id      uuid not null references boards(id) on delete cascade,
  created_at    timestamptz not null default now()
);

-- A snapshot in parts (request bodies are capped at a few MB), staged by
-- upload id until complete, then swapped in
create table if not exists snapshot_parts (
  board_id      uuid not null references boards(id) on delete cascade,
  upload_id     text not null,
  part          int not null,
  data          bytea not null,
  primary key (board_id, upload_id, part)
);

-- Everyone's changes, in the board's order. Opaque to the server.
create table if not exists ops (
  board_id      uuid not null references boards(id) on delete cascade,
  seq           bigint not null,
  author        text not null,               -- the sending session's id for this board
  batch         bigint not null,             -- the sender's own batch number
  data          bytea not null,
  created_at    timestamptz not null default now(),
  primary key (board_id, seq)
);
