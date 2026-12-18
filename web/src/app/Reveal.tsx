"use client";

import { useEffect, useRef, type ReactNode } from "react";

// Its children ease in the first time they scroll into view. Anything already
// on screen when the page loads is left alone.
export default function Reveal({ children, className = "" }: { children: ReactNode; className?: string }) {
  const ref = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const el = ref.current;
    if (!el || window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    if (el.getBoundingClientRect().top < window.innerHeight * 0.9) return;
    el.classList.add("reveal-wait");
    const seen = new IntersectionObserver(
      (entries) => {
        if (!entries.some((e) => e.isIntersecting)) return;
        el.classList.add("reveal-in");
        seen.disconnect();
      },
      { threshold: 0.15 },
    );
    seen.observe(el);
    return () => seen.disconnect();
  }, []);

  return (
    <div ref={ref} className={`reveal ${className}`}>
      {children}
    </div>
  );
}
