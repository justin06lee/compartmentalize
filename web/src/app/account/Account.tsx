"use client";

import { useEffect, useState } from "react";

type Me = { signedIn: boolean; email?: string; name?: string; subscribed?: boolean; plan?: string; status?: string; renews?: string };

export default function Account() {
  const [me, setMe] = useState<Me | null>(null);
  const [busy, setBusy] = useState("");
  const [error, setError] = useState("");

  useEffect(() => {
    fetch("/api/me").then((r) => r.json()).then((m: Me) => {
      if (!m.signedIn) window.location.href = "/signin";
      else setMe(m);
    });
  }, []);

  async function go(path: string, body: object, label: string) {
    setBusy(label);
    setError("");
    const res = await fetch(path, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
    const data = await res.json().catch(() => ({}));
    if (res.ok && data.url) window.location.href = data.url;
    else {
      setError(data.error ?? "Something went wrong");
      setBusy("");
    }
  }

  async function signOut() {
    await fetch("/api/auth/signout", { method: "POST" });
    window.location.href = "/";
  }

  if (!me) return <div className="wrap pt-24 text-center text-[var(--ink-faint)]">…</div>;

  const renews = me.renews ? new Date(me.renews).toLocaleDateString(undefined, { month: "long", day: "numeric", year: "numeric" }) : null;

  return (
    <div className="wrap max-w-[520px] pt-16 pb-32 fade-in">
      <h1 className="text-[34px] font-semibold tracking-[-0.03em]">Account</h1>
      <p className="mt-1 text-[var(--ink-soft)]">{me.email ?? me.name ?? "Signed in with Apple"}</p>

      <div className="mt-10 rounded-[24px] bg-[var(--paper-deep)] p-7">
        <div className="flex items-baseline justify-between">
          <h2 className="text-[19px] font-semibold tracking-tight">Sync</h2>
          <span className={`text-[14px] ${me.subscribed ? "text-[var(--dream)]" : "text-[var(--ink-faint)]"}`}>
            {me.subscribed ? (me.plan === "yearly" ? "Yearly" : "Monthly") : "Off"}
          </span>
        </div>
        {me.subscribed ? (
          <>
            <p className="mt-2 text-[15px] text-[var(--ink-soft)]">
              {me.status === "past_due" ? "Your last payment didn't go through." : renews ? `Renews ${renews}.` : "Active."}
            </p>
            <button className="btn btn-soft mt-6 bg-[var(--paper)]" disabled={!!busy} onClick={() => go("/api/billing/portal", {}, "portal")}>
              {busy === "portal" ? "Opening…" : "Manage subscription"}
            </button>
          </>
        ) : (
          <>
            <p className="mt-2 text-[15px] text-[var(--ink-soft)]">Boards on all your Macs, and shared boards friends join from anywhere.</p>
            <div className="mt-6 flex gap-3">
              <button className="btn btn-ink" disabled={!!busy} onClick={() => go("/api/billing/checkout", { plan: "monthly" }, "monthly")}>
                {busy === "monthly" ? "Opening…" : "$2.99 / month"}
              </button>
              <button className="btn btn-soft bg-[var(--paper)]" disabled={!!busy} onClick={() => go("/api/billing/checkout", { plan: "yearly" }, "yearly")}>
                {busy === "yearly" ? "Opening…" : "$24 / year"}
              </button>
            </div>
          </>
        )}
        {error && <p className="mt-4 text-[14px] text-[#d4483b]">{error}</p>}
      </div>

      <button className="mt-8 text-[15px] text-[var(--ink-soft)] hover:text-[var(--ink)]" onClick={signOut}>Sign out</button>
    </div>
  );
}
