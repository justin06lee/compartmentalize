import { sql } from "@/lib/db";
import { isSubscribed, requireUser } from "@/lib/auth";
import { HttpError, appUrl, handle, json, readJson } from "@/lib/http";
import { priceFor, stripe } from "@/lib/stripe";

export const POST = handle(async (req: Request) => {
  const user = await requireUser(req);
  const { plan } = await readJson<{ plan?: string }>(req);
  const price = priceFor(plan ?? "");
  if (!price) throw new HttpError(400, "Choose monthly or yearly");
  if (isSubscribed(user)) throw new HttpError(409, "You already have Sync");

  let customer = user.stripe_customer_id;
  if (!customer) {
    const made = await stripe().customers.create({ email: user.email ?? undefined, name: user.name ?? undefined, metadata: { user_id: user.id } });
    customer = made.id;
    await sql`update users set stripe_customer_id = ${customer} where id = ${user.id}`;
  }
  const session = await stripe().checkout.sessions.create({
    mode: "subscription",
    customer,
    line_items: [{ price, quantity: 1 }],
    allow_promotion_codes: true,
    automatic_tax: { enabled: process.env.STRIPE_AUTOMATIC_TAX === "1" },
    customer_update: process.env.STRIPE_AUTOMATIC_TAX === "1" ? { address: "auto" } : undefined,
    success_url: `${appUrl()}/account?welcome=1`,
    cancel_url: `${appUrl()}/account`,
    client_reference_id: user.id,
  });
  return json({ url: session.url });
});
