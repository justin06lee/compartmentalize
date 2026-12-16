import { appleIdentity } from "@/lib/apple";
import { appCallback, cleanState, createAppHandoff, createSession, sessionCookie, upsertUser } from "@/lib/auth";
import { appUrl } from "@/lib/http";

function back(path: string, headers: Record<string, string> = {}) {
  return new Response(null, { status: 303, headers: { Location: path.startsWith("compartment:") ? path : `${appUrl()}${path}`, ...headers } });
}

export async function POST(req: Request) {
  const form = await req.formData();
  const code = String(form.get("code") ?? "");
  const state = String(form.get("state") ?? "");
  const cookie = (req.headers.get("cookie") ?? "").split(";").map((s) => s.trim()).find((s) => s.startsWith("cmp_apple="));
  const [csrf, nonce] = (cookie?.slice("cmp_apple=".length) ?? "").split(".");
  const [stateCsrf, appStateRaw] = state.split(".");
  if (!code || !csrf || !nonce || csrf !== stateCsrf) return back("/signin?error=apple");

  try {
    const { sub, email } = await appleIdentity(code, nonce);
    let name: string | null = null;
    const userJson = form.get("user");
    if (typeof userJson === "string") {
      try {
        const u = JSON.parse(userJson) as { name?: { firstName?: string; lastName?: string } };
        name = [u.name?.firstName, u.name?.lastName].filter(Boolean).join(" ") || null;
      } catch {}
    }
    const userId = await upsertUser({ email, appleSub: sub, name });
    const token = await createSession(userId, "web");
    const appState = cleanState(appStateRaw);
    const next = appState ? appCallback(await createAppHandoff(userId), appState) : "/account";
    const res = back(next, { "Set-Cookie": sessionCookie(token) });
    res.headers.append("Set-Cookie", "cmp_apple=; Path=/api/auth/apple; Max-Age=0");
    return res;
  } catch (e) {
    console.error(e);
    return back("/signin?error=apple");
  }
}
