import { requireUser } from "@/lib/auth";
import { HttpError, appUrl, handle, json } from "@/lib/http";
import { stripe } from "@/lib/stripe";

// Stripe's own page for changing plan, card, or cancelling
export const POST = handle(async (req: Request) => {
  const user = await requireUser(req);
  if (!user.stripe_customer_id) throw new HttpError(400, "No subscription yet");
  const session = await stripe().billingPortal.sessions.create({ customer: user.stripe_customer_id, return_url: `${appUrl()}/account` });
  return json({ url: session.url });
});
