import { appCallback, cleanState, createAppHandoff, currentUser } from "@/lib/auth";
import { appUrl } from "@/lib/http";

// Already signed in on the web: send the Mac app straight back with a code
export async function GET(req: Request) {
  const state = cleanState(new URL(req.url).searchParams.get("state"));
  const user = await currentUser(req);
  if (!state) return new Response("Missing state", { status: 400 });
  if (!user) return Response.redirect(`${appUrl()}/signin?app=${state}`, 302);
  return new Response(null, { status: 302, headers: { Location: appCallback(await createAppHandoff(user.id), state) } });
}
