export const metadata = { title: "Join a board · Compartmentalize" };

import { DownloadButton } from "../../Download";
import { Suspense } from "react";

async function OpenButton({ params }: { params: Promise<{ token: string }> }) {
  const { token } = await params;
  const clean = /^[A-Za-z0-9_-]{20,100}$/.test(token) ? token : "";
  return <a href={`compartment://board/${clean}`} className="btn btn-ink">Open in Compartmentalize</a>;
}

// Invites open here; the button hands the invite to the app
export default function Page({ params }: PageProps<"/join/[token]">) {
  return (
    <div className="wrap max-w-[440px] pt-24 pb-32 text-center fade-in">
      <img src="/mark.svg" alt="" width={96} height={96} className="mx-auto mb-8 rounded-[20px]" />
      <h1 className="text-[34px] font-semibold tracking-[-0.03em]">You're invited to a board</h1>
      <p className="mt-3 text-[var(--ink-soft)]">Open it in Compartmentalize to draw on it together.</p>
      <div className="mt-10 flex flex-col gap-3">
        <Suspense fallback={<span className="btn btn-ink opacity-50">Open in Compartmentalize</span>}>
          <OpenButton params={params} />
        </Suspense>
        <DownloadButton className="btn btn-soft" label="Download the app" />
      </div>
    </div>
  );
}
