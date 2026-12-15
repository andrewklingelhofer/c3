"use client";

import { useRef, type ReactNode } from "react";
import { useMediaQuery, useStageScale, useTimeline } from "./use-timeline";

/*
 * A scripted loop: you speak on the iPhone (no transcript, just voice), the request travels to the
 * Mac, and Skydive drives the Mac on its own: the cursor moves, apps open, things get clicked and typed.
 * Everything inside the Mac screen is drawn on a fixed 640×400 canvas.
 */

// ── Timeline ────────────────────────────────────────────────────────────────

const LISTEN = 2200;
const SEND = 700;
const HOLD = 1600;

type Key = { t: number; x: number; y: number; click?: boolean };
type Scene = { app: AppId; work: number; cursor: Key[] };
type AppId = "design" | "messages" | "terminal";

const DOCK: Record<AppId | "finder" | "safari", number> = { finder: 232, design: 276, messages: 320, terminal: 364, safari: 408 };
const DOCK_Y = 372;
const REST = { x: 560, y: 250 };

const SCENES: Scene[] = [
  {
    app: "design",
    work: 4300,
    cursor: [
      { t: 0, ...REST },
      { t: 700, x: DOCK.design, y: DOCK_Y, click: true },
      { t: 1700, x: 250, y: 165, click: true },
      { t: 2600, x: 515, y: 304, click: true },
      { t: 3600, x: 560, y: 200 },
    ],
  },
  {
    app: "messages",
    work: 4800,
    cursor: [
      { t: 0, ...REST },
      { t: 700, x: DOCK.messages, y: DOCK_Y, click: true },
      { t: 1600, x: 140, y: 92, click: true },
      { t: 2100, x: 330, y: 300 },
      { t: 3800, x: 551, y: 310, click: true },
      { t: 4400, x: 580, y: 230 },
    ],
  },
  {
    app: "terminal",
    work: 4200,
    cursor: [
      { t: 0, ...REST },
      { t: 700, x: DOCK.terminal, y: DOCK_Y, click: true },
      { t: 1300, x: 560, y: 120 },
    ],
  },
];

const OPEN_AT = 900;
const sceneLen = (s: Scene) => LISTEN + SEND + s.work + HOLD;
const CYCLE = SCENES.reduce((a, s) => a + sceneLen(s), 0);

type Phase = "listen" | "send" | "work" | "done";

function frameAt(t: number) {
  let local = t % CYCLE;
  let i = 0;
  while (local >= sceneLen(SCENES[i])) local -= sceneLen(SCENES[i++]);
  const s = SCENES[i];
  const phase: Phase =
    local < LISTEN ? "listen" : local < LISTEN + SEND ? "send" : local < LISTEN + SEND + s.work ? "work" : "done";
  const w = local - LISTEN - SEND; // ms into Skydive's work (negative before)
  return { i, local, phase, w, sendP: clamp((local - LISTEN) / SEND) };
}
type Frame = ReturnType<typeof frameAt>;

const clamp = (n: number) => Math.min(1, Math.max(0, n));
const ease = (p: number) => (p < 0.5 ? 2 * p * p : 1 - (-2 * p + 2) ** 2 / 2);

function cursorAt(keys: Key[], w: number) {
  if (w <= keys[0].t) return { x: keys[0].x, y: keys[0].y, clickAge: Infinity };
  let k = 0;
  while (k < keys.length - 1 && w > keys[k + 1].t) k++;
  const a = keys[k];
  const b = keys[Math.min(k + 1, keys.length - 1)];
  // travel during the first 70% of each segment, then settle
  const span = Math.max(1, b.t - a.t);
  const p = ease(clamp((w - a.t) / (span * 0.7)));
  const last = [...keys].reverse().find((key) => key.click && key.t <= w);
  return { x: a.x + (b.x - a.x) * p, y: a.y + (b.y - a.y) * p, clickAge: last ? w - last.t : Infinity };
}

// ── Stage ───────────────────────────────────────────────────────────────────

type Box = { x: number; y: number; w: number; h: number };
type Layout = { w: number; h: number; mac: Box; phone: Box; path: string };

const WIDE: Layout = {
  w: 1000,
  h: 540,
  phone: { x: 70, y: 50, w: 220, h: 440 },
  mac: { x: 340, y: 70, w: 600, h: 375 },
  path: "M 290 270 C 315 270, 315 258, 340 258",
};
const TALL: Layout = {
  w: 400,
  h: 760,
  mac: { x: 10, y: 14, w: 380, h: 238 },
  phone: { x: 90, y: 300, w: 220, h: 440 },
  path: "M 200 300 C 200 285, 200 267, 200 252",
};

export function Demo() {
  const wrap = useRef<HTMLDivElement>(null);
  const wide = useMediaQuery("(min-width: 640px)");
  const L = wide === false ? TALL : WIDE;
  const scale = useStageScale(wrap, L.w);
  const t = useTimeline(wrap, LISTEN + SEND + 2800);
  const f = frameAt(t);
  const ready = scale > 0 && wide !== null;

  return (
    <div
      ref={wrap}
      role="img"
      aria-label="Demo: you speak to your iPhone, and Skydive takes over your Mac, opening apps, clicking and typing until the task is done."
      className="relative w-full select-none text-[#ededed] aspect-[400/760] sm:aspect-[1000/540]"
    >
      <div
        className="absolute left-0 top-0 origin-top-left transition-opacity duration-700"
        style={{ width: L.w, height: L.h, transform: `scale(${scale})`, opacity: ready ? 1 : 0 }}
      >
        <div
          className="absolute isolate overflow-hidden rounded-[14px] border border-[#2a2a2a] shadow-[0_30px_70px_-30px_rgb(29_37_32/.55)]"
          style={{ left: L.mac.x, top: L.mac.y, width: L.mac.w, height: L.mac.h, WebkitMaskImage: "-webkit-radial-gradient(white, black)" }}
        >
          <Fit width={L.mac.w}>
            <MacScreen f={f} />
          </Fit>
        </div>
        <Line L={L} f={f} />
        <Phone box={L.phone} f={f} />
      </div>
    </div>
  );
}

/** Scales the 640×400 Mac canvas to a given pixel width. */
function Fit({ width, children }: { width: number; children: ReactNode }) {
  return (
    <div className="origin-top-left" style={{ width: 640, height: 400, transform: `scale(${width / 640})` }}>
      {children}
    </div>
  );
}

function Line({ L, f }: { L: Layout; f: Frame }) {
  const nums = L.path.match(/-?\d+(\.\d+)?/g)!.map(Number);
  const p = ease(f.sendP);
  const sending = f.phase === "send";
  return (
    <svg className="absolute inset-0 overflow-visible" width={L.w} height={L.h} aria-hidden>
      <path d={L.path} fill="none" stroke="rgb(29 37 32 / .28)" strokeWidth={1.5} strokeDasharray="3 5" />
      {sending && (
        <path
          d={L.path}
          pathLength={100}
          fill="none"
          stroke="#5f7d50"
          strokeWidth={3}
          strokeLinecap="round"
          strokeDasharray="40 200"
          strokeDashoffset={40 - p * 140}
          style={{ filter: "drop-shadow(0 0 6px rgb(143 176 120 / .9))" }}
        />
      )}
      <circle cx={nums[0]} cy={nums[1]} r={3.5} fill={sending ? "#5f7d50" : "rgb(29 37 32 / .35)"} />
      <circle cx={nums.at(-2)} cy={nums.at(-1)} r={3.5} fill={f.phase === "work" && f.w < 300 ? "#5f7d50" : "rgb(29 37 32 / .35)"} />
    </svg>
  );
}

// ── iPhone ──────────────────────────────────────────────────────────────────

function Phone({ box, f }: { box: Box; f: Frame }) {
  const listening = f.phase === "listen";
  const label =
    f.phase === "listen" ? "Listening" : f.phase === "send" ? "Sending to your Mac" : f.phase === "work" ? "Skydive is working" : "Done";

  return (
    <div
      className="absolute rounded-[40px] border border-[#333] bg-[#111] p-[7px] shadow-[0_30px_70px_-30px_rgb(29_37_32/.55)]"
      style={{ left: box.x, top: box.y, width: box.w, height: box.h }}
    >
      <div className="relative h-full w-full overflow-hidden rounded-[33px] border border-[#222] bg-black">
        <div className="absolute left-1/2 top-[9px] h-[22px] w-[70px] -translate-x-1/2 rounded-full bg-[#111]" />
        <div className="flex items-center justify-between px-4 pt-11">
          <span className="text-[13px] font-semibold tracking-tight">Otoni</span>
          <span className="flex items-center gap-1.5 text-[9.5px] text-[#8d8d8d]">
            <span className="h-1.5 w-1.5 rounded-full bg-ok" />
            MacBook Pro
          </span>
        </div>

        {/* live view of the Mac */}
        <div className="mx-3 mt-3 isolate overflow-hidden rounded-[10px] border border-[#222]" style={{ height: 180 * (400 / 640), WebkitMaskImage: "-webkit-radial-gradient(white, black)" }}>
          <Fit width={180}>
            <MacScreen f={f} />
          </Fit>
        </div>

        {/* voice orb */}
        <div className="absolute inset-x-0 top-[200px] flex flex-col items-center">
          <Orb active={listening} t={f.local} />
          <div className="mt-4 flex h-4 items-center gap-1.5 text-[11.5px] text-[#c2c2c2]">
            {f.phase === "work" && <span className="h-3 w-3 animate-spin rounded-full border-[1.5px] border-[#333] border-t-[#bbb]" />}
            {f.phase === "done" && (
              <svg viewBox="0 0 16 16" className="h-3.5 w-3.5 text-ok" fill="none" aria-hidden>
                <path d="m3.5 8.5 3 3 6-6.5" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" />
              </svg>
            )}
            {label}
          </div>
        </div>

        {/* stop */}
        <div className="absolute inset-x-0 bottom-6 flex justify-center">
          <span
            className="flex h-8 items-center gap-1.5 rounded-full px-3.5 text-[11px] transition-colors duration-300"
            style={{
              background: f.phase === "work" ? "rgb(255 80 80 / .12)" : "#121212",
              color: f.phase === "work" ? "#ff7b7b" : "#555",
              boxShadow: "inset 0 0 0 1px #222",
            }}
          >
            <span className="h-2 w-2 rounded-[2px] bg-current" />
            Stop
          </span>
        </div>
      </div>
    </div>
  );
}

function Orb({ active, t }: { active: boolean; t: number }) {
  return (
    <div className="relative grid h-[84px] w-[84px] place-items-center">
      {active && (
        <>
          <span className="absolute inset-0 rounded-full bg-white/10" style={{ transform: `scale(${1.12 + Math.sin(t / 220) * 0.06})` }} />
          <span className="absolute inset-0 rounded-full bg-white/5" style={{ transform: `scale(${1.3 + Math.sin(t / 300 + 1) * 0.08})` }} />
        </>
      )}
      <div
        className="relative grid h-full w-full place-items-center rounded-full transition-colors duration-300"
        style={{ background: active ? "#ededed" : "#151515", boxShadow: active ? "none" : "inset 0 0 0 1px #2a2a2a" }}
      >
        <div className="flex h-8 items-center gap-[3px]">
          {Array.from({ length: 9 }, (_, i) => {
            const h = active ? Math.round(5 + Math.abs(Math.sin(t / 105 + i * 1.25) * Math.cos(t / 240 + i)) * 24) : 3 + (i % 3) * 2;
            return <span key={i} className="w-[3px] rounded-full" style={{ height: h, background: active ? "#000" : "#555" }} />;
          })}
        </div>
      </div>
    </div>
  );
}

// ── Mac screen (640×400 canvas) ─────────────────────────────────────────────

const APP_NAME: Record<AppId, string> = { design: "Design", messages: "Messages", terminal: "Terminal" };

function MacScreen({ f }: { f: Frame }) {
  // While listening for the next request, keep showing the last scene's window as it fades out.
  const idx = f.phase === "listen" ? (f.i + SCENES.length - 1) % SCENES.length : f.i;
  const scene = SCENES[idx];
  const w = f.phase === "listen" ? scene.work + 1 : f.w;
  const open = f.phase !== "listen" && w >= OPEN_AT;
  const working = f.phase === "work";
  const c = cursorAt(scene.cursor, f.phase === "listen" || f.phase === "send" ? -1 : w);

  return (
    <div
      className="relative h-[400px] w-[640px] overflow-hidden text-[12px]"
      style={{
        background:
          "radial-gradient(120% 90% at 80% 0%, #2a2a2e 0%, #121214 45%, #060607 100%), #0a0a0a",
      }}
    >
      {/* menu bar */}
      <div className="absolute inset-x-0 top-0 flex h-[22px] items-center gap-4 bg-black/40 px-3 text-[11px] text-[#ddd] backdrop-blur">
        <svg viewBox="0 0 384 512" className="h-3 w-3 fill-current" aria-hidden>
          <path d="M318.7 268.7c-.2-36.7 16.4-64.4 50-84.8-18.8-26.9-47.2-41.7-84.7-44.6-35.5-2.8-74.3 20.7-88.5 20.7-15 0-49.4-19.7-76.4-19.7C63.3 141.2 4 184.8 4 273.5q0 39.3 14.4 81.2c12.8 36.7 59 126.7 107.2 125.2 25.2-.6 43-17.9 75.8-17.9 31.8 0 48.3 17.9 76.4 17.9 48.6-.7 90.4-82.5 102.6-119.3-65.2-30.7-61.7-90-61.7-91.9zm-56.6-164.2c27.3-32.4 24.8-61.9 24-72.5-24.1 1.4-52 16.4-67.9 34.9-17.5 19.8-27.8 44.3-25.6 71.9 26.1 2 49.9-11.4 69.5-34.3z" />
        </svg>
        <span className="font-semibold">{open ? APP_NAME[scene.app] : "Finder"}</span>
        <span className="text-[#aaa]">File</span>
        <span className="text-[#aaa]">Edit</span>
        <span className="text-[#aaa]">View</span>
        <span className="ml-auto flex items-center gap-3">
          <span
            className="flex items-center gap-1.5 rounded-full px-2 py-[1px] transition-opacity duration-300"
            style={{ opacity: working ? 1 : 0, background: "rgb(255 255 255 / .1)" }}
          >
            <span className="h-1.5 w-1.5 rounded-full bg-white" style={{ opacity: 0.5 + Math.abs(Math.sin(f.local / 300)) * 0.5 }} />
            Skydive
          </span>
          <span className="text-[#aaa]">Tue 9:41</span>
        </span>
      </div>

      {/* window */}
      <div
        className="absolute left-[70px] top-[40px] h-[290px] w-[500px] overflow-hidden rounded-[10px] border border-white/10 bg-[#141414] shadow-[0_30px_60px_-20px_rgb(0_0_0/.9)] transition-[opacity,transform] duration-300"
        style={{ opacity: open ? 1 : 0, transform: open ? "none" : "scale(.96) translateY(8px)" }}
      >
        <div className="flex h-7 items-center gap-1.5 border-b border-white/[.06] bg-[#1b1b1b] px-3">
          {["#ff5f57", "#febc2e", "#28c840"].map((col) => (
            <span key={col} className="h-[9px] w-[9px] rounded-full" style={{ background: col }} />
          ))}
          <span className="ml-2 text-[10.5px] text-[#888]">{WINDOW_TITLE[scene.app]}</span>
        </div>
        <div className="relative h-[262px]">
          {scene.app === "design" && <DesignApp w={w} />}
          {scene.app === "messages" && <MessagesApp w={w} />}
          {scene.app === "terminal" && <TerminalApp w={w} />}
        </div>
      </div>

      {/* dock */}
      <div className="absolute bottom-[8px] left-1/2 flex -translate-x-1/2 gap-[10px] rounded-[16px] border border-white/10 bg-white/[.06] px-[8px] py-[6px] backdrop-blur">
        {(["finder", "design", "messages", "terminal", "safari"] as const).map((id) => (
          <div key={id} className="relative">
            <DockIcon id={id} />
            {open && id === scene.app && <span className="absolute -bottom-[5px] left-1/2 h-[3px] w-[3px] -translate-x-1/2 rounded-full bg-white/70" />}
          </div>
        ))}
      </div>

      {/* cursor */}
      <div className="absolute left-0 top-0 z-10" style={{ transform: `translate(${c.x}px, ${c.y}px)` }}>
        {c.clickAge < 450 && (
          <span
            className="absolute -left-4 -top-4 h-8 w-8 rounded-full border border-white"
            style={{ opacity: 1 - c.clickAge / 450, transform: `scale(${0.4 + (c.clickAge / 450) * 0.9})` }}
          />
        )}
        <svg width="16" height="22" viewBox="0 0 16 22" className="drop-shadow-[0_2px_3px_rgb(0_0_0/.6)]" aria-hidden>
          <path d="M1 1v17l4.5-4.2 3 6.7 2.6-1.2-3-6.6H14L1 1z" fill="#fff" stroke="#000" strokeWidth="1.2" strokeLinejoin="round" />
        </svg>
      </div>
    </div>
  );
}

const WINDOW_TITLE: Record<AppId, string> = {
  design: "Launch site — Design",
  messages: "Messages",
  terminal: "otoni — zsh",
};

function DockIcon({ id }: { id: "finder" | AppId | "safari" }) {
  const glyph: Record<typeof id, ReactNode> = {
    finder: <span className="text-[15px]">☺</span>,
    design: <span className="h-3.5 w-3.5 rotate-45 rounded-[3px] border-2 border-current" />,
    messages: <span className="h-3.5 w-4 rounded-[8px] rounded-bl-[2px] bg-current" />,
    terminal: <span className="text-[11px] font-bold">&gt;_</span>,
    safari: <span className="h-4 w-4 rounded-full border-2 border-current" />,
  };
  return (
    <div className="grid h-[34px] w-[34px] place-items-center rounded-[9px] bg-gradient-to-b from-[#3a3a3e] to-[#1e1e21] text-[#e5e5e5] shadow-[inset_0_1px_0_rgb(255_255_255/.12)]">
      {glyph[id]}
    </div>
  );
}

// ── Apps ────────────────────────────────────────────────────────────────────
// Positions inside the window map to the cursor keys above: window origin is (70, 40) + 28px title bar.

function DesignApp({ w }: { w: number }) {
  const selected = w >= 1700;
  const exporting = w >= 2600;
  const exported = w >= 3000;
  return (
    <div className="flex h-full">
      <div className="w-[96px] space-y-1.5 border-r border-white/[.06] p-2.5 text-[10px] text-[#888]">
        <div className="text-[9px] font-medium uppercase tracking-wide text-[#666]">Layers</div>
        {["Hero", "Features", "Footer", "Nav"].map((l, k) => (
          <div key={l} className="rounded px-1.5 py-[3px]" style={{ background: k === 0 && selected ? "rgb(255 255 255 / .1)" : undefined, color: k === 0 && selected ? "#eee" : undefined }}>
            {l}
          </div>
        ))}
      </div>
      <div className="dot-grid relative flex-1">
        {/* Hero frame at window-local (≈114..250, 120..)  */}
        <div className="absolute left-[24px] top-[24px] h-[150px] w-[200px] rounded-[4px] bg-[#1f1f22]" style={{ outline: selected ? "1.5px solid #fff" : "1px solid #2a2a2a" }}>
          <div className="m-3 h-2.5 w-2/3 rounded bg-white/25" />
          <div className="mx-3 h-2 w-1/2 rounded bg-white/10" />
          <div className="mx-3 mt-3 h-14 rounded bg-white/[.06]" />
          {selected && <span className="absolute -top-4 left-0 text-[9px] text-[#ccc]">Hero</span>}
        </div>
        <div className="absolute left-[24px] top-[186px] h-[60px] w-[200px] rounded-[4px] bg-[#1a1a1c] outline outline-1 outline-[#2a2a2a]" />
        {exported && (
          <div className="absolute bottom-3 left-1/2 flex -translate-x-1/2 items-center gap-1.5 rounded-full bg-white px-3 py-1 text-[10px] text-black">
            ✓ hero@2x.png exported
          </div>
        )}
      </div>
      <div className="w-[110px] border-l border-white/[.06] p-2.5 text-[10px] text-[#888]">
        <div className="text-[9px] font-medium uppercase tracking-wide text-[#666]">Export</div>
        <div className="mt-2 flex gap-1">
          <span className="rounded bg-white/[.06] px-1.5 py-[2px]">2x</span>
          <span className="rounded bg-white/[.06] px-1.5 py-[2px]">PNG</span>
        </div>
        {/* Export button ≈ screen (515, 304) */}
        <div
          className="absolute bottom-[12px] right-[12px] w-[86px] rounded-[5px] py-[5px] text-center text-[10px] transition-colors"
          style={{ background: exporting ? "#fff" : "rgb(255 255 255 / .12)", color: exporting ? "#000" : "#ddd" }}
        >
          Export Hero
        </div>
      </div>
    </div>
  );
}

function MessagesApp({ w }: { w: number }) {
  const reply = "Running 10 min late, sorry!";
  const opened = w >= 1600;
  const typed = reply.slice(0, Math.max(0, Math.floor((w - 2100) / 55)));
  const sent = w >= 3800;
  return (
    <div className="flex h-full">
      <div className="w-[150px] border-r border-white/[.06] p-2 text-[11px]">
        {[
          { n: "Maya", m: "Are you still coming at 7?" },
          { n: "Sam", m: "Sent the deck" },
          { n: "Design team", m: "Love the new hero" },
        ].map((r, k) => (
          <div
            key={r.n}
            className="rounded-[6px] px-2 py-1.5"
            style={{ background: k === 0 && opened ? "rgb(255 255 255 / .1)" : undefined }}
          >
            <div className="font-medium text-[#ddd]">{r.n}</div>
            <div className="truncate text-[9.5px] text-[#777]">{r.m}</div>
          </div>
        ))}
      </div>
      <div className="relative flex flex-1 flex-col">
        {opened && (
          <>
            <div className="border-b border-white/[.06] py-1.5 text-center text-[10.5px] text-[#aaa]">Maya</div>
            <div className="flex flex-1 flex-col justify-end gap-1.5 p-3">
              <div className="max-w-[70%] rounded-[12px] rounded-bl-[3px] bg-[#262628] px-2.5 py-1.5 text-[10.5px] text-[#ddd]">
                Are you still coming at 7?
              </div>
              {sent && (
                <div className="ml-auto max-w-[70%] rounded-[12px] rounded-br-[3px] bg-white px-2.5 py-1.5 text-[10.5px] text-black">
                  {reply}
                </div>
              )}
            </div>
            {/* input + send ≈ screen (551, 310) */}
            <div className="m-2 flex items-center gap-1.5">
              <div className="h-[24px] flex-1 truncate rounded-full border border-white/10 px-2.5 text-[10.5px] leading-[22px] text-[#ddd]">
                {sent ? "" : typed}
                {!sent && w >= 2100 && <span className="caret !h-[10px] !w-[1px]" />}
              </div>
              <span className="grid h-[22px] w-[22px] place-items-center rounded-full bg-white text-[11px] text-black">↑</span>
            </div>
          </>
        )}
      </div>
    </div>
  );
}

function TerminalApp({ w }: { w: number }) {
  const cmd = "pnpm test";
  const typed = cmd.slice(0, Math.max(0, Math.floor((w - 1300) / 70)));
  const lines: Array<[number, ReactNode]> = [
    [2100, <span key="r" className="text-[#888]"> RUN  v3.2.4 ~/otoni</span>],
    [2400, <span key="a"><span className="text-ok">✓</span> auth.test.ts <span className="text-[#666]">(24)</span></span>],
    [2650, <span key="b"><span className="text-ok">✓</span> relay.test.ts <span className="text-[#666]">(61)</span></span>],
    [2900, <span key="c"><span className="text-ok">✓</span> waitlist.test.ts <span className="text-[#666]">(127)</span></span>],
    [3150, <span key="d"><span className="text-[#ff7b7b]">✗</span> handshake.test.ts <span className="text-[#666]">(2 failed)</span></span>],
    [3500, <span key="e" className="text-[#ddd]"> Tests  <span className="text-ok">212 passed</span> | <span className="text-[#ff7b7b]">2 failed</span></span>],
  ];
  return (
    <div className="h-full bg-[#0c0c0c] p-3 text-[10.5px] leading-[1.7] tabular-nums text-[#ccc]">
      <div>
        <span className="text-[#888]">~/otoni</span> <span className="text-white">❯</span> {typed}
        {w >= 1300 && w < 2100 && <span className="caret !h-[10px] !w-[6px] !bg-[#ccc]" />}
      </div>
      {lines.map(([at, node]) => (w >= at ? <div key={at}>{node}</div> : null))}
    </div>
  );
}
