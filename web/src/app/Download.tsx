"use client";

import { useSyncExternalStore } from "react";

const MAC = "/download/Compartmentalize.dmg";
const WINDOWS = "/download/Compartmentalize-Setup.exe";

// Which computer is looking: a Mac unless the browser says Windows. The page
// is built for a Mac and corrects itself on a PC once it's on screen.
function useWindows(): boolean {
  return useSyncExternalStore(
    () => () => {},
    () => /Windows/i.test(navigator.userAgent),
    () => false,
  );
}

// The download button, for the visitor's own computer
export function DownloadButton({ className, label }: { className: string; label?: string }) {
  const windows = useWindows();
  return (
    <a href={windows ? WINDOWS : MAC} className={className}>
      {label ?? (windows ? "Download for Windows" : "Download for Mac")}
    </a>
  );
}

// The line under it: what it needs, and the other computer's download
export function DownloadNote({ className }: { className: string }) {
  const windows = useWindows();
  return (
    <p className={className}>
      {windows ? "Windows 10 or later" : "macOS 13 or later"} · free ·{" "}
      <a href={windows ? MAC : WINDOWS} className="underline underline-offset-4 decoration-white/40 hover:decoration-white">
        {windows ? "Mac" : "Windows"}
      </a>
    </p>
  );
}
