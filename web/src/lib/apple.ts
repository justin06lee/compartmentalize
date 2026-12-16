import { SignJWT, createRemoteJWKSet, importPKCS8, jwtVerify } from "jose";
import { appUrl } from "./http";

const APPLE_ISSUER = "https://appleid.apple.com";
const jwks = createRemoteJWKSet(new URL("https://appleid.apple.com/auth/keys"));

export function appleConfigured(): boolean {
  return !!(process.env.APPLE_SERVICES_ID && process.env.APPLE_TEAM_ID && process.env.APPLE_KEY_ID && process.env.APPLE_PRIVATE_KEY);
}

export function appleRedirectUri(): string {
  return `${appUrl()}/api/auth/apple/callback`;
}

export function appleAuthorizeUrl(state: string, nonce: string): string {
  const u = new URL(`${APPLE_ISSUER}/auth/authorize`);
  u.searchParams.set("client_id", process.env.APPLE_SERVICES_ID!);
  u.searchParams.set("redirect_uri", appleRedirectUri());
  u.searchParams.set("response_type", "code");
  u.searchParams.set("response_mode", "form_post");
  u.searchParams.set("scope", "name email");
  u.searchParams.set("state", state);
  u.searchParams.set("nonce", nonce);
  return u.toString();
}

async function clientSecret(): Promise<string> {
  const key = await importPKCS8(process.env.APPLE_PRIVATE_KEY!.replace(/\\n/g, "\n"), "ES256");
  return new SignJWT({})
    .setProtectedHeader({ alg: "ES256", kid: process.env.APPLE_KEY_ID! })
    .setIssuer(process.env.APPLE_TEAM_ID!)
    .setIssuedAt()
    .setExpirationTime("5m")
    .setAudience(APPLE_ISSUER)
    .setSubject(process.env.APPLE_SERVICES_ID!)
    .sign(key);
}

// Trades the authorization code for Apple's id token and checks it
export async function appleIdentity(code: string, nonce: string): Promise<{ sub: string; email: string | null }> {
  const res = await fetch(`${APPLE_ISSUER}/auth/token`, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      client_id: process.env.APPLE_SERVICES_ID!,
      client_secret: await clientSecret(),
      code,
      grant_type: "authorization_code",
      redirect_uri: appleRedirectUri(),
    }),
  });
  if (!res.ok) throw new Error(`Apple token ${res.status}: ${await res.text()}`);
  const { id_token } = (await res.json()) as { id_token: string };
  const { payload } = await jwtVerify(id_token, jwks, { issuer: APPLE_ISSUER, audience: process.env.APPLE_SERVICES_ID! });
  if (payload.nonce !== nonce) throw new Error("Apple nonce mismatch");
  const email = typeof payload.email === "string" ? payload.email.toLowerCase() : null;
  return { sub: String(payload.sub), email };
}
