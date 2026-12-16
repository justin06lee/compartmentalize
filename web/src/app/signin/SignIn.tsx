"use client";

import { useSearchParams } from "next/navigation";
import { useState } from "react";

export default function SignIn() {
  const params = useSearchParams();
  const appState = params.get("app") ?? "";
  const [email, setEmail] = useState("");
  const [code, setCode] = useState("");
  const [sent, setSent] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState(params.get("error") === "apple" ? "Sign in with Apple didn't go through. Try again." : "");

  async function post(path: string, body: object) {
    const res = await fetch(path, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) throw new Error(data.error ?? "Something went wrong");
    return data;
  }

  async function sendCode(e: React.FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError("");
    try {
      await post("/api/auth/email/start", { email });
      setSent(true);
    } catch (err) {
      setError((err as Error).message);
    } finally {
      setBusy(false);
    }
  }

  async function verify(e: React.FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError("");
    try {
      const { next } = await post("/api/auth/email/verify", { email, code, appState });
      window.location.href = next;
    } catch (err) {
      setError((err as Error).message);
      setBusy(false);
    }
  }

  return (
    <div className="wrap max-w-[380px] pt-20 pb-32 fade-in">
      <h1 className="text-[34px] font-semibold tracking-[-0.03em] text-center">Sign in</h1>
      <p className="mt-2 text-center text-[var(--ink-soft)]">
        {appState ? "to use Sync in Compartmentalize" : "to Compartmentalize"}
      </p>

      <a href={`/api/auth/apple${appState ? `?app=${appState}` : ""}`} className="btn btn-ink w-full mt-10">
        <svg width="16" height="19" viewBox="0 0 814 1000" fill="currentColor" aria-hidden>
          <path d="M788 341c-6 4-108 62-108 190 0 149 131 201 135 203-1 3-21 72-69 142-43 62-88 124-156 124s-86-40-164-40c-77 0-104 41-167 41s-106-57-156-127C45 791 0 666 0 548c0-191 124-292 246-292 65 0 119 43 160 43 39 0 100-45 174-45 28 0 129 3 208 87zM555 159c31-37 53-88 53-139 0-7-1-14-2-20-50 2-110 34-146 76-28 32-55 83-55 135 0 8 1 16 2 18 3 1 8 1 13 1 45 0 102-30 135-71z" />
        </svg>
        Continue with Apple
      </a>

      <div className="my-6 text-center text-[13px] text-[var(--ink-faint)]">or with email</div>

      {!sent ? (
        <form onSubmit={sendCode} className="flex flex-col gap-3">
          <input className="field" type="email" required autoComplete="email" placeholder="you@example.com" value={email} onChange={(e) => setEmail(e.target.value)} />
          <button className="btn btn-soft w-full" disabled={busy || !email}>{busy ? "Sending…" : "Send a code"}</button>
        </form>
      ) : (
        <form onSubmit={verify} className="flex flex-col gap-3 fade-in">
          <p className="text-[15px] text-[var(--ink-soft)] text-center">Enter the 6-digit code sent to {email}</p>
          <input className="field text-center tracking-[0.4em] text-[22px]" inputMode="numeric" autoComplete="one-time-code" maxLength={6} autoFocus placeholder="000000" value={code} onChange={(e) => setCode(e.target.value.replace(/\D/g, ""))} />
          <button className="btn btn-ink w-full" disabled={busy || code.length !== 6}>{busy ? "Checking…" : "Sign in"}</button>
          <button type="button" className="text-[14px] text-[var(--ink-soft)] hover:text-[var(--ink)]" onClick={() => { setSent(false); setCode(""); }}>Use a different email</button>
        </form>
      )}

      {error && <p className="mt-4 text-center text-[14px] text-[#d4483b]">{error}</p>}
    </div>
  );
}
