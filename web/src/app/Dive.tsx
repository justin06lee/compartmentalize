"use client";

import { useEffect, useRef, useState } from "react";

// Scrolling dives through boxes: each painting has a dream box in it, and the
// next painting is the canvas inside that box. Scroll, and the view zooms into
// the box until what's inside fills the frame, the way the app does.
//
// Before any scrolling the box is a window cut into the paint, with the next
// painting set back behind it: it shifts a little as the pointer moves (and
// drifts on its own), the way something further away does. Diving in, the
// window's edge fades and what's behind it comes forward to fill the frame.

export type DiveLevel = {
  src: string;
  small: string;
  alt: string;
  title: string;
  body: string;
  // Where this painting's box is: left, top and size, as fractions of the frame
  box?: { x: number; y: number; w: number };
};

const ease = (p: number) => (p < 0.5 ? 4 * p * p * p : 1 - Math.pow(-2 * p + 2, 3) / 2);
const clamp = (v: number) => Math.min(1, Math.max(0, v));

function Painting({ levels, index }: { levels: DiveLevel[]; index: number }) {
  const level = levels[index];
  const box = level.box;
  const inner = index + 1 < levels.length && box;
  // The one point that stays put while the box grows to fill the frame
  const origin = box ? `${(box.x / (1 - box.w)) * 100}% ${(box.y / (1 - box.w)) * 100}%` : "50% 50%";
  return (
    <div
      className="absolute inset-0"
      style={{ transformOrigin: origin, transform: `scale(var(--zoom-${index}, 1))`, willChange: "transform" }}
    >
      <img
        src={level.src}
        srcSet={`${level.small} 960w, ${level.src} 1940w`}
        sizes="(min-width: 1280px) 1240px, 100vw"
        alt={level.alt}
        loading={index === 0 ? "eager" : "lazy"}
        decoding="async"
        className="absolute inset-0 h-full w-full object-cover"
      />
      {inner && box && (
        <div
          className="dive-box absolute overflow-hidden"
          style={{
            left: `${box.x * 100}%`,
            top: `${box.y * 100}%`,
            width: `${box.w * 100}%`,
            height: `${box.w * 100}%`,
            borderRadius: `calc(var(--stage-radius) * ${box.w})`,
            ["--edge" as string]: `var(--edge-${index}, 1)`,
            ["--depth" as string]: `var(--depth-${index}, 1)`,
          }}
        >
          <div className="dive-behind">
            <Painting levels={levels} index={index + 1} />
          </div>
          <div className="dive-edge" />
        </div>
      )}
    </div>
  );
}

export default function Dive({ levels }: { levels: DiveLevel[] }) {
  const section = useRef<HTMLElement>(null);
  const stage = useRef<HTMLDivElement>(null);
  const [still, setStill] = useState(false);
  const dives = levels.length - 1;

  useEffect(() => {
    const query = window.matchMedia("(prefers-reduced-motion: reduce)");
    const sync = () => setStill(query.matches);
    sync();
    query.addEventListener("change", sync);
    return () => query.removeEventListener("change", sync);
  }, []);

  useEffect(() => {
    if (still) return;
    let frame = 0;
    const update = () => {
      frame = 0;
      const el = section.current, st = stage.current;
      if (!el || !st) return;
      const rect = el.getBoundingClientRect();
      const span = rect.height - window.innerHeight;
      const t = span > 0 ? clamp(-rect.top / span) * dives : 0;
      for (let i = 0; i < dives; i++) {
        const box = levels[i].box;
        if (!box) continue;
        // Each dive takes the middle of its stretch, so every painting rests a moment
        const p = ease(clamp((t - i - 0.18) / 0.64));
        st.style.setProperty(`--zoom-${i}`, String(Math.exp(Math.log(1 / box.w) * p)));
        st.style.setProperty(`--edge-${i}`, String(1 - clamp((p - 0.05) / 0.55)));
        st.style.setProperty(`--depth-${i}`, String(1 - p));
      }
      for (let i = 0; i < levels.length; i++)
        st.style.setProperty(`--caption-${i}`, String(clamp(1 - (Math.abs(t - i) - 0.2) / 0.16)));
    };
    const onScroll = () => {
      if (!frame) frame = requestAnimationFrame(update);
    };
    update();
    window.addEventListener("scroll", onScroll, { passive: true });
    window.addEventListener("resize", onScroll);
    return () => {
      window.removeEventListener("scroll", onScroll);
      window.removeEventListener("resize", onScroll);
      if (frame) cancelAnimationFrame(frame);
    };
  }, [still, dives, levels]);

  // The pointer, eased, plus a slow drift of its own: where the view through
  // the windows is looking from. Only while the stage is on screen.
  useEffect(() => {
    if (still) return;
    const st = stage.current;
    if (!st) return;
    let frame = 0, last = 0, onScreen = false;
    let toX = 0, toY = 0, x = 0, y = 0;
    const tick = (now: number) => {
      const dt = Math.min(64, now - last);
      last = now;
      const k = 1 - Math.exp(-dt / 220);
      x += (toX - x) * k;
      y += (toY - y) * k;
      st.style.setProperty("--look-x", (x + Math.sin(now / 5200) * 0.3).toFixed(4));
      st.style.setProperty("--look-y", (y + Math.cos(now / 6800) * 0.3).toFixed(4));
      frame = onScreen ? requestAnimationFrame(tick) : 0;
    };
    const onMove = (e: PointerEvent) => {
      if (e.pointerType === "touch") return;
      const r = st.getBoundingClientRect();
      toX = clamp((e.clientX - r.left) / r.width) * 2 - 1;
      toY = clamp((e.clientY - r.top) / r.height) * 2 - 1;
    };
    const onLeave = () => {
      toX = toY = 0;
    };
    const watch = new IntersectionObserver(([entry]) => {
      onScreen = entry.isIntersecting;
      if (onScreen && !frame) {
        last = performance.now();
        frame = requestAnimationFrame(tick);
      }
    });
    watch.observe(st);
    window.addEventListener("pointermove", onMove, { passive: true });
    document.documentElement.addEventListener("pointerleave", onLeave);
    return () => {
      watch.disconnect();
      window.removeEventListener("pointermove", onMove);
      document.documentElement.removeEventListener("pointerleave", onLeave);
      if (frame) cancelAnimationFrame(frame);
    };
  }, [still]);

  // Reduced motion: the same three, one under the other, nothing moving
  if (still)
    return (
      <section className="wrap-wide grid gap-5 pb-28">
        {levels.map((level) => (
          <figure key={level.src} className="dive-stage relative overflow-hidden">
            <img src={level.src} alt={level.alt} loading="lazy" className="absolute inset-0 h-full w-full object-cover" />
            <div className="dive-scrim" />
            <figcaption className="dive-caption" style={{ opacity: 1 }}>
              <h3>{level.title}</h3>
              <p>{level.body}</p>
            </figcaption>
          </figure>
        ))}
      </section>
    );

  return (
    <section ref={section} style={{ height: `${100 + dives * 130}dvh` }} className="relative">
      <div className="sticky top-0 flex h-dvh items-center">
        <div ref={stage} className="dive-stage wrap-wide relative overflow-hidden">
          <Painting levels={levels} index={0} />
          <div className="dive-scrim" />
          {levels.map((level, i) => (
            <div key={level.src} className="dive-caption" style={{ opacity: `var(--caption-${i}, ${i === 0 ? 1 : 0})` }}>
              <h3>{level.title}</h3>
              <p>{level.body}</p>
            </div>
          ))}
        </div>
      </div>
    </section>
  );
}
