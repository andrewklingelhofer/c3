import { Plus } from "lucide-react";
import { Hero } from "@/components/hero";
import { SiteFooter } from "@/components/site-footer";
import { SiteHeader } from "@/components/site-header";
import { JoinButton } from "@/components/waitlist-dialog";

const STEPS = [
  { title: "Say it", body: "Tap and talk on your iPhone, from the couch, the car or across town." },
  { title: "Your Mac moves", body: "Skydive by OpenAI takes over: it opens apps, clicks and types for you." },
  { title: "Stop anytime", body: "One tap on your phone halts everything instantly." },
];

const POINTS = [
  { title: "Works from anywhere", body: "Same Wi‑Fi, Tailscale or an encrypted relay. It finds the fastest way to your Mac on its own." },
  { title: "Watch it work", body: "A live view of your Mac on your phone, so you always know what it’s doing." },
  { title: "Set up in a minute", body: "Open Otoni on your Mac and your iPhone finds it through iCloud. No port forwarding, no VPN." },
];

const FAQ = [
  {
    q: "What is Otoni?",
    a: "An iPhone app and a Mac app that work as a pair. You say what you want on your phone, and Skydive by OpenAI does the clicking and typing on your Mac.",
  },
  {
    q: "What does it work on?",
    a: "Mac and iPhone only, on macOS 26 and iOS 26 or later.",
  },
  {
    q: "Does it work when I’m away from home?",
    a: "Yes. Otoni finds the fastest way to your Mac on its own, whether you’re on the same Wi‑Fi or across the country.",
  },
  {
    q: "Can you see my screen or hear what I say?",
    a: "No. Everything between your iPhone and your Mac is end‑to‑end encrypted.",
  },
];

function Cells({ items }: { items: { title: string; body: string }[] }) {
  return (
    <section className="grid border-t border-line sm:grid-cols-3">
      {items.map((p, i) => (
        <div key={p.title} className={`px-6 py-8 sm:py-10 ${i > 0 ? "border-t border-line sm:border-l sm:border-t-0" : ""}`}>
          <h2 className="text-[15px] font-medium tracking-tight">{p.title}</h2>
          <p className="mt-1.5 text-[14px] leading-relaxed text-ink-2">{p.body}</p>
        </div>
      ))}
    </section>
  );
}

export default function Home() {
  return (
    <div className="flex min-h-dvh flex-col">
      <SiteHeader />

      <main className="flex flex-1 flex-col">
        <div className="mx-auto w-full max-w-5xl flex-1 border-x border-line">
          <Hero />

          <Cells items={STEPS} />

          {/* Statement */}
          <section className="border-t border-line px-6 py-20 sm:px-10 sm:py-28">
            <p className="max-w-3xl text-[clamp(1.75rem,1rem+3vw,3rem)] font-semibold leading-[1.08] tracking-[-0.045em]">
              No chat window. No mouse.
              <span className="text-ink-3"> Just say what you want and watch your Mac do it.</span>
            </p>
          </section>

          <Cells items={POINTS} />

          {/* FAQ */}
          <section id="faq" className="scroll-mt-14 divide-y divide-line border-t border-line">
            {FAQ.map((f) => (
              <details key={f.q} className="group">
                <summary className="flex min-h-14 cursor-pointer list-none items-center justify-between gap-6 px-6 py-4 text-[15px] font-medium tracking-tight [&::-webkit-details-marker]:hidden">
                  {f.q}
                  <Plus className="size-4 shrink-0 text-ink-3 transition-transform duration-300 group-open:rotate-45" />
                </summary>
                <p className="-mt-1 max-w-3xl px-6 pb-5 text-[14px] leading-relaxed text-ink-2">{f.a}</p>
              </details>
            ))}
          </section>

          {/* Closing */}
          <section className="dot-grid border-t border-line px-6 py-20 text-center sm:py-24">
            <h2 className="text-[clamp(1.75rem,1rem+2.5vw,2.5rem)] font-semibold tracking-[-0.045em]">Get access.</h2>
            <JoinButton size="lg" className="mt-6" />
          </section>
        </div>
      </main>

      <SiteFooter />
    </div>
  );
}
