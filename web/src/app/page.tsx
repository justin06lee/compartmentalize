import Link from "next/link";
import Dive, { type DiveLevel } from "./Dive";
import Reveal from "./Reveal";

// The paintings, outermost first: each one is the canvas inside the box in the one before
const levels: DiveLevel[] = [
  {
    src: "/art/snow-slope.webp",
    small: "/art/snow-slope-960.webp",
    alt: "A snowfield under a mountain slope, in thick oil paint",
    title: "Endless",
    body: "No edges. Pan and zoom as far as you like; the canvas grows to meet you.",
    box: { x: 0.57, y: 0.2, w: 0.2 },
  },
  {
    src: "/art/paris-fold.webp",
    small: "/art/paris-fold-960.webp",
    alt: "A Paris street folding up over itself, in thick oil paint",
    title: "Boxes inside boxes",
    body: "Close a shape, click it with the Dream tool, and dive in. Every box holds a canvas, as deep as you go.",
    box: { x: 0.4, y: 0.12, w: 0.2 },
  },
  {
    src: "/art/cafe-leaves.webp",
    small: "/art/cafe-leaves-960.webp",
    alt: "A café front in a storm of red leaves, in thick oil paint",
    title: "Together",
    body: "Share a board and draw on it with friends at the same time, stroke for stroke.",
  },
];

export default function Home() {
  return (
    <>
      <section className="wrap-wide pb-6">
        <div className="tile hero">
          <img src="/art/paris-above.webp" srcSet="/art/paris-above-960.webp 960w, /art/paris-above.webp 1940w" sizes="(min-width: 1280px) 1240px, 100vw"
            alt="A Paris crossing seen from straight above, in thick oil paint" fetchPriority="high" className="tile-art drift" />
          <div className="tile-scrim hero-scrim" />
          <div className="tile-body fade-in">
            <h1 className="text-[44px] sm:text-[64px] md:text-[76px] leading-[1.02] font-semibold tracking-[-0.04em] max-w-[820px] mx-auto">
              Draw a box. Step inside it.
            </h1>
            <p className="mt-6 text-[19px] sm:text-[21px] text-white/85 max-w-[560px] mx-auto">
              An endless canvas for your Mac, where any shape you close becomes a whole new canvas of its own.
            </p>
            <div className="mt-10 flex justify-center gap-3">
              <a href="/download/Compartmentalize.zip" className="btn btn-light">Download for Mac</a>
              <Link href="#sync" className="btn btn-veil">Sync</Link>
            </div>
            <p className="mt-4 text-[13px] text-white/70">macOS 13 or later · free</p>
          </div>
        </div>
      </section>

      <Dive levels={levels} />

      <section id="sync" className="wrap-wide pb-6 scroll-mt-6">
        <Reveal>
          <div className="tile">
            <img src="/art/sunset-skyline.webp" srcSet="/art/sunset-skyline-960.webp 960w, /art/sunset-skyline.webp 1940w" sizes="(min-width: 1280px) 1240px, 100vw"
              alt="A skyline across the water at sunset, in thick oil paint" loading="lazy" className="tile-art" />
            <div className="tile-scrim" />
            <div className="tile-body">
              <h2 className="text-[40px] sm:text-[52px] leading-tight font-semibold tracking-[-0.035em]">Sync</h2>
              <p className="mt-4 text-[19px] text-white/85 max-w-[540px] mx-auto">
                Your boards on every Mac you sign in to, and shared boards friends can join from anywhere, even when you're offline.
              </p>
              <div className="mt-10 flex flex-col sm:flex-row justify-center gap-4">
                <div className="price">
                  <div className="text-[15px] text-[var(--ink-soft)]">Monthly</div>
                  <div className="mt-1 text-[36px] font-semibold tracking-tight">$2.99</div>
                  <div className="text-[14px] text-[var(--ink-faint)]">per month</div>
                </div>
                <div className="price">
                  <div className="text-[15px] text-[var(--ink-soft)]">Yearly</div>
                  <div className="mt-1 text-[36px] font-semibold tracking-tight">$24</div>
                  <div className="text-[14px] text-[var(--ink-faint)]">per year · 2 months free</div>
                </div>
              </div>
              <Link href="/account" className="btn btn-light mt-10">Get Sync</Link>
              <p className="mt-4 text-[13px] text-white/70">The app, and sharing on your own network, stay free.</p>
            </div>
          </div>
        </Reveal>
      </section>

      <section className="wrap-wide pb-10">
        <Reveal>
          <div className="tile">
            <img src="/art/blue-city.webp" srcSet="/art/blue-city-960.webp 960w, /art/blue-city.webp 1940w" sizes="(min-width: 1280px) 1240px, 100vw"
              alt="A city of blue towers, in thick oil paint" loading="lazy" className="tile-art" />
            <div className="tile-scrim" />
            <div className="tile-body">
              <h2 className="text-[40px] sm:text-[52px] leading-[1.05] font-semibold tracking-[-0.035em] max-w-[640px] mx-auto">
                Draw a box. Step inside it.
              </h2>
              <a href="/download/Compartmentalize.zip" className="btn btn-light mt-10">Download for Mac</a>
            </div>
          </div>
        </Reveal>
      </section>
    </>
  );
}
