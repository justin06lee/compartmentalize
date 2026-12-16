import postgres from "postgres";

// One pool per server instance. Neon's pooled URL in production, a local
// Postgres in development; both are plain Postgres to this driver.
const globalForDb = globalThis as unknown as { sql?: postgres.Sql };

export const sql: postgres.Sql =
  globalForDb.sql ??
  postgres(process.env.DATABASE_URL ?? "postgres://localhost/compartmentalize", {
    max: 5,
    idle_timeout: 20,
    prepare: false,
  });

if (process.env.NODE_ENV !== "production") globalForDb.sql = sql;
