"use client";

import { useSyncExternalStore } from "react";

// What the Mac's code looks like after compartment://mac/: its secret, then
// its name and where it is
const CODE = /^[A-Za-z0-9_-]{22}(\?[A-Za-z0-9%&=.,:_-]{0,1000})?$/;

function watchHash(changed: () => void) {
  window.addEventListener("hashchange", changed);
  return () => window.removeEventListener("hashchange", changed);
}

export function Connect() {
  // null until the page is in a browser: the code is only in the address there
  const hash = useSyncExternalStore<string | null>(watchHash, () => window.location.hash.slice(1), () => null);
  if (hash === null)
    return (
      <>
        <p className="mt-3 text-[var(--ink-soft)] invisible" aria-hidden="true">
          Connect to see its boards and open them here.
        </p>
        <div className="mt-10 flex flex-col gap-3">
          <span className="btn btn-ink opacity-50">Connect in Compartmentalize</span>
        </div>
      </>
    );
  if (!CODE.test(hash))
    return (
      <p className="mt-3 text-[var(--ink-soft)]">
        This link has no Mac&apos;s code in it. On the Mac, choose File ▸ Connect iPhone… in Compartmentalize and scan the code it shows.
      </p>
    );
  const name = decodeName(hash);
  return (
    <>
      <p className="mt-3 text-[var(--ink-soft)]">
        {name ? `Connect to ${name} to see its boards and open them here.` : "Connect to see its boards and open them here."}
      </p>
      <div className="mt-10 flex flex-col gap-3">
        <a href={`compartment://mac/${hash}`} className="btn btn-ink">Connect in Compartmentalize</a>
      </div>
    </>
  );
}

function decodeName(hash: string): string {
  const m = /[?&]name=([^&]*)/.exec(hash);
  if (!m) return "";
  try {
    return decodeURIComponent(m[1]).slice(0, 60);
  } catch {
    return "";
  }
}
