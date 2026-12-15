"use client";

import { Check, ChevronDown, Mic, Square } from "lucide-react";
import { useEffect, useState, type ReactNode } from "react";

/*
 * The hero art. Everything is drawn on fixed canvases and scaled, so the renders stay crisp at any size.
 * The phone mirrors the real iOS session screen (Apps/iOS/Sources/HomeView.swift + Theme.swift).
 */

const APP = {
  cream: "#F9F3EE",
  mintWash: "#EEF3EA",
  ink: "#2F3A2F",
  secondary: "#6E7468",
  sage: "#8C9D79",
  sageDeep: "#6F8060",
  mint: "#C6D8BC",
  blue: "#92A5B9",
  terracotta: "#C98B78",
};
const WALLPAPER = "linear-gradient(120deg, #C9D6C0 0%, #DCE3E8 55%, #EFDCCF 100%)";

// ── Scaling helper ──────────────────────────────────────────────────────────

export function Canvas({ w, h, width, children, className }: { w: number; h: number; width: number; children: ReactNode; className?: string }) {
  const s = width / w;
  return (
    <div className={className} style={{ width, height: h * s, position: "relative" }}>
      <div className="absolute left-0 top-0 origin-top-left" style={{ width: w, height: h, transform: `scale(${s})` }}>
        {children}
      </div>
    </div>
  );
}

// ── The Mac desktop (640 × 400) ─────────────────────────────────────────────

const TRAINS = [
  { dep: "9:10", arr: "12:52", len: "3h 42m", price: "$89" },
  { dep: "10:25", arr: "14:02", len: "3h 37m", price: "$96" },
  { dep: "11:40", arr: "15:18", len: "3h 38m", price: "$74" },
  { dep: "13:05", arr: "16:49", len: "3h 44m", price: "$112" },
];

export function MacDesktop({ hud = true, cursor = true }: { hud?: boolean; cursor?: boolean }) {
  return (
    <div className="relative h-[400px] w-[640px] overflow-hidden font-sans text-[#1d2520]" style={{ background: WALLPAPER }}>
      {/* menu bar */}
      <div className="flex h-[16px] items-center gap-3 bg-white/40 px-3 text-[7px] font-medium backdrop-blur">
                <span className="font-semibold">Safari</span>
        <span className="opacity-70">File</span>
        <span className="opacity-70">Edit</span>
        <span className="opacity-70">View</span>
        <span className="ml-auto flex items-center gap-1 opacity-80">
          <span className="inline-block size-[5px] rounded-full" style={{ background: APP.sageDeep }} />
          Otoni
        </span>
        <span className="opacity-70">Fri 9:41</span>
      </div>

      {/* browser window */}
      <div className="absolute left-[46px] top-[34px] h-[326px] w-[548px] overflow-hidden rounded-[9px] bg-white shadow-[0_0_0_0.5px_rgba(0,0,0,0.12),0_18px_40px_-12px_rgba(40,50,40,0.35)]">
        <div className="flex h-[26px] items-center gap-[5px] border-b border-black/5 bg-[#f6f4f1] px-[9px]">
          <span className="size-[7px] rounded-full bg-[#ec6a5e]" />
          <span className="size-[7px] rounded-full bg-[#f4bf4f]" />
          <span className="size-[7px] rounded-full bg-[#61c554]" />
          <div className="mx-auto flex h-[15px] w-[220px] items-center justify-center rounded-[4px] bg-black/[0.05] text-[7px] text-black/55">
            Otoni demo · Train times
          </div>
        </div>
        <div className="px-[22px] pt-[16px]">
          <div className="text-[7px] font-medium uppercase tracking-[0.12em] text-black/40">Friday, Dec 18</div>
          <div className="mt-[3px] text-[15px] font-semibold tracking-[-0.02em]">New York → Boston</div>
          <div className="mt-[12px] flex flex-col gap-[6px]">
            {TRAINS.map((t) => {
              const on = t.dep === "11:40";
              return (
                <div
                  key={t.dep}
                  className="flex h-[38px] items-center rounded-[7px] px-[12px] text-[9px]"
                  style={{
                    background: on ? "#eef3ea" : "#faf9f7",
                    boxShadow: on ? `0 0 0 1px ${APP.sage}` : "0 0 0 0.5px rgba(0,0,0,0.08)",
                  }}
                >
                  <span className="w-[86px] font-semibold">
                    {t.dep} <span className="font-normal text-black/40">→</span> {t.arr}
                  </span>
                  <span className="text-black/45">{t.len}</span>
                  <span className="ml-auto mr-[12px] font-semibold">{t.price}</span>
                  <span
                    className="rounded-[5px] px-[9px] py-[4px] text-[8px] font-medium"
                    style={on ? { background: APP.ink, color: "white" } : { background: "rgba(0,0,0,0.05)", color: "rgba(0,0,0,0.6)" }}
                  >
                    {on ? "Selected" : "Select"}
                  </span>
                </div>
              );
            })}
          </div>
          <div className="mt-[14px] flex items-center justify-between rounded-[7px] bg-[#faf9f7] px-[12px] py-[9px] text-[8px] shadow-[0_0_0_0.5px_rgba(0,0,0,0.08)]">
            <span className="text-black/55">1 adult · Window seat · Coach</span>
            <span className="rounded-[5px] bg-black px-[10px] py-[4px] font-medium text-white">Save trip</span>
          </div>
        </div>
      </div>

      {/* cursor over the sample itinerary */}
      {cursor && (
        <svg className="absolute" style={{ left: 548, top: 330 }} width="13" height="18" viewBox="0 0 13 18">
          <path d="M1 1 L1 15 L4.6 11.6 L7 17 L9.4 16 L7.1 10.7 L12 10.7 Z" fill="black" stroke="white" strokeWidth="1.1" strokeLinejoin="round" />
        </svg>
      )}

      {/* Otoni HUD */}
      {hud && (
        <div className="absolute right-[12px] top-[24px] flex w-[176px] flex-col gap-[6px] rounded-[10px] bg-white/80 p-[9px] text-[7.5px] shadow-[0_0_0_0.5px_rgba(0,0,0,0.08),0_10px_24px_-8px_rgba(40,50,40,0.3)] backdrop-blur-md">
          <div className="flex items-center gap-[5px] font-semibold" style={{ color: APP.ink }}>
            <span className="relative flex size-[6px]">
              <span className="absolute inset-0 animate-ping rounded-full opacity-60" style={{ background: APP.sage }} />
              <span className="relative size-[6px] rounded-full" style={{ background: APP.sageDeep }} />
            </span>
            From iPhone
            <span className="ml-auto rounded-full px-[6px] py-[1.5px] font-medium" style={{ background: "#f6e9e4", color: APP.terracotta }}>
              Stop
            </span>
          </div>
          <div className="leading-[1.35]" style={{ color: APP.ink }}>
            “Save the 11:40 to Boston on Friday.”
          </div>
          <div className="flex flex-col gap-[3px]" style={{ color: APP.secondary }}>
            <Step done>Opened Safari</Step>
            <Step done>Found the 11:40 train</Step>
            <Step>Saving the trip to Calendar</Step>
          </div>
        </div>
      )}
    </div>
  );
}

function Step({ done, children }: { done?: boolean; children: ReactNode }) {
  return (
    <div className="flex items-center gap-[4px]">
      {done ? (
        <Check className="size-[7px]" strokeWidth={3} style={{ color: APP.sageDeep }} />
      ) : (
        <span className="size-[6px] animate-spin rounded-full border-[1.2px] border-t-transparent" style={{ borderColor: APP.sage, borderTopColor: "transparent" }} />
      )}
      {children}
    </div>
  );
}

// ── The iPhone (402 × 874 screen, real session UI) ──────────────────────────

const BARS = [3, 5, 4, 8, 12, 9, 15, 20, 17, 24, 28, 22, 30, 26, 32, 27, 22, 29, 24, 18, 26, 21, 15, 19, 23, 17, 12, 16, 20, 14, 10, 13, 9, 6, 8, 5];

export function PhoneScreen({ prompt = "Save the 11:40 to Boston on Friday.", state = "working" }: { prompt?: string; state?: "listening" | "working" }) {
  return (
    <div
      className="relative h-[874px] w-[402px] overflow-hidden font-sans"
      style={{ background: `linear-gradient(180deg, ${APP.cream} 0%, ${APP.cream} 55%, ${APP.mintWash} 100%)`, color: APP.ink }}
    >
      {/* status bar */}
      <div className="flex h-[54px] items-center justify-between px-[46px] pt-[8px] text-[17px] font-semibold">
        <span>9:41</span>
        <span className="flex items-center gap-[6px]">
          <svg width="18" height="12" viewBox="0 0 18 12"><path d="M1 9h3v3H1zM6 6h3v6H6zM11 3h3v9h-3zM16 0h2v12h-2z" fill="currentColor" /></svg>
          <span className="inline-block h-[12px] w-[25px] rounded-[4px] border-[1.5px] border-current p-[1.5px]"><span className="block h-full w-[80%] rounded-[1.5px] bg-current" /></span>
        </span>
      </div>
      <div className="absolute left-1/2 top-[11px] h-[37px] w-[124px] -translate-x-1/2 rounded-full bg-black" />

      {/* host pill */}
      <div className="mx-auto mt-[14px] flex w-fit items-center gap-[8px] rounded-full bg-white px-[16px] py-[10px] text-[15px] shadow-[0_2px_10px_rgba(163,154,143,0.18)]">
        <span className="font-semibold">MacBook Pro</span>
        <span style={{ color: APP.secondary }}>Live</span>
        <ChevronDown className="size-[14px]" style={{ color: APP.secondary }} />
      </div>

      {/* live view of the Mac */}
      <div className="absolute left-[11px] top-[222px] rounded-[22px] bg-white/70 p-[6px] shadow-[0_12px_40px_-10px_rgba(163,154,143,0.45)]">
        <div className="overflow-hidden rounded-[17px]">
          <Canvas w={640} h={400} width={368}>
            <MacDesktop hud={false} />
          </Canvas>
        </div>
      </div>

      {/* transcript + controls */}
      <div className="absolute inset-x-0 top-[644px] flex flex-col items-center">
        <div className="px-[30px] text-center text-[19px] leading-snug tracking-[-0.01em]">{prompt}</div>
        {state === "working" ? (
          <>
            <div className="mt-[14px] flex items-center gap-[8px] rounded-full bg-white px-[18px] py-[9px] text-[15px] font-medium shadow-[0_2px_10px_rgba(163,154,143,0.18)]" style={{ color: APP.terracotta }}>
              <Square className="size-[11px] fill-current" />
              Stop
            </div>
            <div className="mt-[8px] text-[13px]" style={{ color: APP.secondary }}>Working…</div>
          </>
        ) : (
          <div className="mt-[14px] text-[13px]" style={{ color: APP.secondary }}>Listening</div>
        )}
      </div>

      {/* voice bar */}
      <div className="absolute inset-x-[20px] bottom-[42px] flex h-[76px] items-center gap-[14px] rounded-full bg-white px-[16px] shadow-[0_6px_24px_-8px_rgba(163,154,143,0.4)]">
        <span className="flex size-[44px] shrink-0 items-center justify-center rounded-full" style={{ background: "#dfe8d8" }}>
          <Mic className="size-[20px]" style={{ color: APP.sageDeep }} />
        </span>
        <div className="flex flex-1 items-center justify-between">
          {BARS.map((h, i) => (
            <span
              key={i}
              className="hero-bar w-[3px] rounded-full"
              style={{ height: h, background: i / BARS.length < 0.6 ? APP.sage : APP.blue, animationDelay: `${(i % 7) * -140}ms` }}
            />
          ))}
        </div>
      </div>
      <div className="absolute bottom-[8px] left-1/2 h-[5px] w-[140px] -translate-x-1/2 rounded-full bg-black/80" />
    </div>
  );
}

/** iPhone 17 Pro-ish hardware around the 402 × 874 screen. */
export function Phone({ width, prompt, state, className }: { width: number; prompt?: string; state?: "listening" | "working"; className?: string }) {
  const bezel = 14;
  return (
    <Canvas w={402 + bezel * 2} h={874 + bezel * 2} width={width} className={className}>
      <div
        className="relative rounded-[70px] p-[14px]"
        style={{
          background: "linear-gradient(145deg, #d9d6d0, #b8b4ad 40%, #e6e3dd)",
          boxShadow: "inset 0 0 0 2px rgba(255,255,255,0.5), 0 40px 80px -30px rgba(40,45,35,0.45), 0 10px 20px -10px rgba(40,45,35,0.25)",
        }}
      >
        <div className="overflow-hidden rounded-[56px] bg-black p-[0px] [box-shadow:inset_0_0_0_3px_#111]">
          <PhoneScreen prompt={prompt} state={state} />
        </div>
      </div>
    </Canvas>
  );
}

/** A light MacBook lid + base around the 640 × 400 desktop. */
export function MacBook({ width, hud = true }: { width: number; hud?: boolean }) {
  return (
    <Canvas w={720} h={470} width={width}>
      <div className="absolute left-[30px] top-0 w-[660px] rounded-[20px] bg-[#1b1c1d] p-[10px] pb-[14px] shadow-[inset_0_0_0_1.5px_#3a3b3d]">
        <div className="overflow-hidden rounded-[8px]">
          <MacDesktop hud={hud} />
        </div>
      </div>
      <div className="absolute left-0 top-[424px] h-[16px] w-[720px] rounded-b-[18px] rounded-t-[3px] bg-[linear-gradient(180deg,#e4e2de,#c7c4be)] shadow-[0_24px_40px_-16px_rgba(40,45,35,0.45)]" />
      <div className="absolute left-[310px] top-[424px] h-[6px] w-[100px] rounded-b-[6px] bg-[#b9b6b0]" />
    </Canvas>
  );
}

/** Measures its own width and renders a fixed-ratio canvas into it. `ratio` (w / h) reserves space before the first measure. */
export function Fill({ children, className, ratio }: { children: (w: number) => ReactNode; className?: string; ratio?: number }) {
  const [el, setEl] = useState<HTMLDivElement | null>(null);
  const [w, setW] = useState(0);
  useEffect(() => {
    if (!el) return;
    const ro = new ResizeObserver(([e]) => setW(e.contentRect.width));
    ro.observe(el);
    return () => ro.disconnect();
  }, [el]);
  return (
    <div ref={setEl} className={className} style={ratio ? { aspectRatio: ratio } : undefined}>
      {w > 0 && children(w)}
    </div>
  );
}
