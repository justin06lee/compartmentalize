import { currentUser, isSubscribed } from "@/lib/auth";
import { handle, json } from "@/lib/http";

export const GET = handle(async (req: Request) => {
  const user = await currentUser(req);
  if (!user) return json({ signedIn: false });
  return json({
    signedIn: true,
    email: user.email,
    name: user.name,
    subscribed: isSubscribed(user),
    plan: user.plan,
    status: user.sub_status,
    renews: user.sub_period_end,
  });
});
