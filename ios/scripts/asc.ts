// App Store Connect API from the command line, with the team's API key
// (~/.appstoreconnect/private_keys, never in this repo).
//   bun ios/scripts/asc.ts GET /v1/apps?filter[bundleId]=dev.justin06lee.compartmentalize
//   bun ios/scripts/asc.ts POST /v1/bundleIds '{"data":{...}}'
import { createPrivateKey, sign } from "node:crypto";
import { readFileSync } from "node:fs";
import { homedir } from "node:os";

const keyId = process.env.ASC_KEY_ID ?? "Y688NH26RQ";
const issuer = process.env.ASC_ISSUER ?? "fd10fb1e-e9c4-4570-bda4-e93f2e10c8ff";
const keyPath = process.env.ASC_KEY ?? `${homedir()}/.appstoreconnect/private_keys/AuthKey_${keyId}.p8`;

export function token(): string {
  const b64 = (o: unknown) => Buffer.from(JSON.stringify(o)).toString("base64url");
  const now = Math.floor(Date.now() / 1000);
  const head = b64({ alg: "ES256", kid: keyId, typ: "JWT" });
  const body = b64({ iss: issuer, iat: now, exp: now + 1100, aud: "appstoreconnect-v1" });
  const key = createPrivateKey(readFileSync(keyPath));
  const sig = sign("sha256", Buffer.from(`${head}.${body}`), { key, dsaEncoding: "ieee-p1363" });
  return `${head}.${body}.${sig.toString("base64url")}`;
}

export async function asc(method: string, path: string, body?: unknown): Promise<any> {
  const res = await fetch(`https://api.appstoreconnect.apple.com${path}`, {
    method,
    headers: { Authorization: `Bearer ${token()}`, "Content-Type": "application/json" },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await res.text();
  const json = text ? JSON.parse(text) : {};
  if (!res.ok) throw new Error(`${method} ${path} → ${res.status}: ${text.slice(0, 800)}`);
  return json;
}

if (import.meta.main) {
  const [method = "GET", path = "/v1/apps", body] = process.argv.slice(2);
  const out = await asc(method, path, body ? JSON.parse(body) : undefined);
  console.log(JSON.stringify(out, null, 2));
}
