import Stripe from "stripe";
import { sql } from "./db";

let client: Stripe | null = null;
export function stripe(): Stripe {
  if (!process.env.STRIPE_SECRET_KEY) throw new Error("STRIPE_SECRET_KEY is not set");
  client ??= new Stripe(process.env.STRIPE_SECRET_KEY);
  return client;
}

export function priceFor(plan: string): string | null {
  if (plan === "monthly") return process.env.STRIPE_PRICE_MONTHLY ?? null;
  if (plan === "yearly") return process.env.STRIPE_PRICE_YEARLY ?? null;
  return null;
}

// Copies a subscription's state onto its user
export async function syncSubscription(sub: Stripe.Subscription): Promise<void> {
  const customer = typeof sub.customer === "string" ? sub.customer : sub.customer.id;
  const item = sub.items.data[0];
  const priceId = item?.price.id;
  const plan = priceId === process.env.STRIPE_PRICE_YEARLY ? "yearly" : priceId === process.env.STRIPE_PRICE_MONTHLY ? "monthly" : null;
  const end = item?.current_period_end ? new Date(item.current_period_end * 1000) : null;
  await sql`update users set sub_status = ${sub.status}, plan = ${plan}, sub_period_end = ${end}
            where stripe_customer_id = ${customer}`;
}
