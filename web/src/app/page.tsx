import Link from "next/link";

export default function Home() {
  return (
    <>
      <section className="wrap pt-16 pb-24 text-center fade-in">
        <img src="/mark.svg" alt="" width={168} height={168} className="mx-auto mb-10 rounded-[28px] shadow-[0_20px_60px_-20px_rgba(27,23,38,0.35)]" />
        <h1 className="text-[56px] leading-[1.05] font-semibold tracking-[-0.035em] max-w-[760px] mx-auto">
          Draw a box. Step inside it.
        </h1>
        <p className="mt-6 text-[21px] text-[var(--ink-soft)] max-w-[560px] mx-auto">
          An endless canvas for your Mac, where any shape you close becomes a whole new canvas of its own.
        </p>
        <div className="mt-10 flex justify-center gap-3">
          <a href="/download/Compartmentalize.zip" className="btn btn-ink">Download for Mac</a>
          <Link href="#sync" className="btn btn-soft">Sync</Link>
        </div>
        <p className="mt-4 text-[13px] text-[var(--ink-faint)]">macOS 13 or later · free</p>
      </section>

      <section className="wrap grid gap-5 md:grid-cols-3 pb-28">
        {[
          ["Endless", "No edges. Pan and zoom as far as you like; the canvas grows to meet you."],
          ["Boxes inside boxes", "Close a shape, click it with the Dream tool, and dive in. Every box holds a canvas, as deep as you go."],
          ["Together", "Share a board and draw on it with friends at the same time, stroke for stroke."],
        ].map(([title, body]) => (
          <div key={title} className="rounded-[24px] bg-[var(--paper-deep)] p-7">
            <h3 className="text-[19px] font-semibold tracking-tight">{title}</h3>
            <p className="mt-2 text-[16px] text-[var(--ink-soft)]">{body}</p>
          </div>
        ))}
      </section>

      <section id="sync" className="wrap pb-32 scroll-mt-10">
        <div className="rounded-[32px] bg-[var(--dream-wash)] px-8 py-16 md:px-16 text-center">
          <h2 className="text-[40px] leading-tight font-semibold tracking-[-0.03em]">Sync</h2>
          <p className="mt-4 text-[19px] text-[var(--ink-soft)] max-w-[540px] mx-auto">
            Your boards on every Mac you sign in to, and shared boards friends can join from anywhere, even when you're offline.
          </p>
          <div className="mt-10 flex flex-col sm:flex-row justify-center gap-4">
            <div className="rounded-[22px] bg-[var(--paper)] px-10 py-8 min-w-[220px]">
              <div className="text-[15px] text-[var(--ink-soft)]">Monthly</div>
              <div className="mt-1 text-[36px] font-semibold tracking-tight">$2.99</div>
              <div className="text-[14px] text-[var(--ink-faint)]">per month</div>
            </div>
            <div className="rounded-[22px] bg-[var(--paper)] px-10 py-8 min-w-[220px]">
              <div className="text-[15px] text-[var(--ink-soft)]">Yearly</div>
              <div className="mt-1 text-[36px] font-semibold tracking-tight">$24</div>
              <div className="text-[14px] text-[var(--ink-faint)]">per year · 2 months free</div>
            </div>
          </div>
          <Link href="/account" className="btn btn-ink mt-10">Get Sync</Link>
          <p className="mt-4 text-[13px] text-[var(--ink-faint)]">The app, and sharing on your own network, stay free.</p>
        </div>
      </section>
    </>
  );
}
