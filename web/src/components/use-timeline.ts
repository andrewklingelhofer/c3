"use client";

import { useEffect, useRef, useState, type RefObject } from "react";

/**
 * Milliseconds elapsed while `ref` is on screen, ticking at ~30fps. Pauses off-screen and when the
 * tab is hidden. With reduced motion it returns `frozenAt` and never ticks.
 */
export function useTimeline(ref: RefObject<Element | null>, frozenAt: number) {
  const [t, setT] = useState(0);
  const reduced = useRef(false);

  useEffect(() => {
    reduced.current = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    if (reduced.current) {
      setT(frozenAt);
      return;
    }
    let visible = false;
    let raf = 0;
    let last = 0;
    let acc = 0;
    let lastPaint = 0;

    const loop = (now: number) => {
      if (last) acc += Math.min(now - last, 100);
      last = now;
      if (now - lastPaint > 33) {
        lastPaint = now;
        setT(acc);
      }
      raf = requestAnimationFrame(loop);
    };
    const start = () => {
      if (raf || !visible || document.hidden) return;
      last = 0;
      raf = requestAnimationFrame(loop);
    };
    const stop = () => {
      cancelAnimationFrame(raf);
      raf = 0;
    };

    const io = new IntersectionObserver(([e]) => {
      visible = e.isIntersecting;
      if (visible) start();
      else stop();
    });
    if (ref.current) io.observe(ref.current);
    const onVis = () => (document.hidden ? stop() : start());
    document.addEventListener("visibilitychange", onVis);
    return () => {
      stop();
      io.disconnect();
      document.removeEventListener("visibilitychange", onVis);
    };
  }, [ref, frozenAt]);

  return t;
}

/** Renders children on a fixed w×h design canvas scaled to the container's width. */
export function useStageScale(ref: RefObject<HTMLElement | null>, width: number) {
  const [scale, setScale] = useState(0);
  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    const ro = new ResizeObserver(([e]) => setScale(e.contentRect.width / width));
    ro.observe(el);
    return () => ro.disconnect();
  }, [ref, width]);
  return scale;
}

export function useMediaQuery(query: string) {
  const [matches, setMatches] = useState<boolean | null>(null);
  useEffect(() => {
    const mq = window.matchMedia(query);
    const on = () => setMatches(mq.matches);
    on();
    mq.addEventListener("change", on);
    return () => mq.removeEventListener("change", on);
  }, [query]);
  return matches;
}
