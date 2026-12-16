import { randomBytes } from "node:crypto";
import { appleAuthorizeUrl, appleConfigured } from "@/lib/apple";
import { cleanState } from "@/lib/auth";

// Off to Apple; the state remembers whether the Mac app is waiting
export async function GET(req: Request) {
  if (!appleConfigured()) return new Response("Sign in with Apple isn't set up yet", { status: 503 });
  const appState = cleanState(new URL(req.url).searchParams.get("app")) ?? "";
  const nonce = randomBytes(16).toString("hex");
  const csrf = randomBytes(16).toString("hex");
  const state = `${csrf}.${appState}`;
  // form_post comes back as a cross-site POST, so the cookie must be SameSite=None
  const cookie = `cmp_apple=${csrf}.${nonce}; Path=/api/auth/apple; HttpOnly; SameSite=None; Max-Age=600; Secure`;
  return new Response(null, { status: 302, headers: { Location: appleAuthorizeUrl(state, nonce), "Set-Cookie": cookie } });
}
