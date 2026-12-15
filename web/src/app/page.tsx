import { Plus } from "lucide-react";
import Link from "next/link";
import { Logo } from "@/components/brand-icons";
import { Demo } from "@/components/demo";
import { SiteFooter } from "@/components/legal";
import { JoinButton, WaitlistProvider } from "@/components/waitlist-dialog";
import { enabledProviders } from "@/lib/auth";

const STEPS = [
  { n: "01", title: "Say it", body: "Tap and talk on your iPhone, from the couch, the car or across town." },
  { n: "02", title: "Your Mac moves", body: "Skydive by OpenAI takes over: it opens apps, clicks and types for you." },
  { n: "03", title: "Stop anytime", body: "One tap on your phone halts everything instantly." },
];

const POINTS = [
  { title: "Works from anywhere", body: "Same Wi‑Fi, Tailscale or an encrypted relay. It finds the fastest way to your Mac on its own." },
  { title: "Watch it work", body: "A live view of your Mac on your phone, so you always know what it’s doing." },
  { title: "Private by design", body: "End‑to‑end encrypted between your iPhone and your Mac. We never see your screen." },
];

const FAQ = [
  {
    q: "What is Otoni?",
    a: "An iPhone app and a Mac app that work as a pair. You say what you want on your phone, and your Mac gets it done, with Skydive by OpenAI doing the clicking and typing. There’s no chat window to babysit.",
  },
  {
    q: "Does it work when I’m away from home?",
    a: "Yes. Otoni tries every route at once (same Wi‑Fi, Tailscale or an encrypted relay) and uses the fastest one that works. On very strict networks you still get voice control and a live glance of your screen.",
  },
  {
    q: "Can you see my screen or hear what I say?",
    a: "No. Your iPhone and Mac set up their own encryption keys, and everything between them is end‑to‑end encrypted. When we relay traffic, we only pass along data we can’t read.",
  },
  {
    q: "What do I need?",
    a: "An iPhone on iOS 26 or later and a Mac on macOS 26 or later. Otoni is free during the beta.",
  },
  {
    q: "When do I get in, and how do I check my spot?",
    a: "We invite people in waves through TestFlight, in waitlist order. Every friend who joins with your link moves you up three days. To see your spot, open the waitlist and sign in with the same Apple or Google account. If you used Hide My Email, pick Apple again.",
  },
  {
    q: "I need help.",
    a: "Email help@glacierlabs.xyz with your device model, OS version and what happened. Please never send passwords, codes or pairing links.",
  },
];

export default function Home() {
  return (
    <WaitlistProvider providers={enabledProviders}>
      <div className="flex min-h-dvh flex-col">
        <header className="sticky top-0 z-50 border-b border-line bg-paper/80 backdrop-blur-md">
          <nav className="mx-auto flex h-14 max-w-5xl items-center justify-between px-4 sm:px-6">
            <Link href="/" className="flex min-h-11 items-center gap-2 text-[15px] font-semibold tracking-tight">
              <Logo className="size-5" />
              Otoni
            </Link>
            <JoinButton variant="outline" className="h-11 px-3 text-[13px] sm:h-9">
              Join waitlist
            </JoinButton>
          </nav>
        </header>

        <main className="flex flex-1 flex-col">
          <div className="mx-auto w-full max-w-5xl flex-1 border-x border-line">
            {/* Hero */}
            <section className="px-4 pb-14 pt-14 text-center sm:px-6 sm:pb-16 sm:pt-28">
              <div className="enter inline-flex items-center gap-2 rounded-full border border-line-2 bg-surface/70 px-3 py-1 text-[12px] text-ink-2">
                <span className="size-1.5 rounded-full bg-leaf" />
                Private beta · Works with Skydive by OpenAI
              </div>
              <h1
                className="enter mx-auto mt-6 max-w-3xl text-[clamp(2.25rem,10.6vw,2.75rem)] font-semibold leading-[1.02] tracking-[-0.055em] sm:text-[clamp(2.5rem,1.2rem+5vw,4.5rem)]"
                style={{ animationDelay: "60ms" }}
              >
                Talk to your Mac.
                <br />
                <span className="text-sage-lo">It does the rest.</span>
              </h1>
              <p className="enter mx-auto mt-5 max-w-[30rem] text-[17px] leading-relaxed text-ink-2" style={{ animationDelay: "120ms" }}>
                Say what you need from your iPhone. Your Mac takes it from there, clicking, typing and switching apps on
                its own until it’s done.
              </p>
              <div className="enter mt-8 flex flex-col items-center gap-3" style={{ animationDelay: "180ms" }}>
                <JoinButton size="lg" />
                <span className="text-[12px] text-ink-3">Free during the beta</span>
              </div>
            </section>

            {/* Demo */}
            <section id="how" className="border-t border-line px-4 py-10 sm:px-10 sm:py-14">
              <div className="crosshairs enter rounded-xl border border-line bg-surface" style={{ animationDelay: "260ms" }}>
                <div className="dot-grid overflow-hidden rounded-xl">
                  <Demo />
                </div>
              </div>
            </section>

            {/* Steps */}
            <section className="grid border-t border-line sm:grid-cols-3">
              {STEPS.map((s, i) => (
                <div key={s.n} className={`px-6 py-8 sm:py-10 ${i > 0 ? "border-t border-line sm:border-l sm:border-t-0" : ""}`}>
                  <div className="font-mono text-[12px] text-sage-lo">{s.n}</div>
                  <h2 className="mt-3 text-[15px] font-medium tracking-tight">{s.title}</h2>
                  <p className="mt-1.5 text-[14px] leading-relaxed text-ink-2">{s.body}</p>
                </div>
              ))}
            </section>

            {/* Statement */}
            <section className="border-t border-line px-6 py-20 sm:px-10 sm:py-28">
              <p className="max-w-3xl text-[clamp(1.75rem,1rem+3vw,3rem)] font-semibold leading-[1.08] tracking-[-0.045em]">
                No chat window. No mouse.
                <span className="text-ink-3"> Just say what you want and watch your Mac do it.</span>
              </p>
            </section>

            {/* Points */}
            <section className="grid border-t border-line sm:grid-cols-3">
              {POINTS.map((p, i) => (
                <div key={p.title} className={`px-6 py-8 sm:py-10 ${i > 0 ? "border-t border-line sm:border-l sm:border-t-0" : ""}`}>
                  <h2 className="text-[15px] font-medium tracking-tight">{p.title}</h2>
                  <p className="mt-1.5 text-[14px] leading-relaxed text-ink-2">{p.body}</p>
                </div>
              ))}
            </section>

            {/* FAQ */}
            <section id="faq" className="grid scroll-mt-14 border-t border-line md:grid-cols-[1fr_2fr]">
              <div className="px-6 py-8 sm:py-10">
                <h2 className="text-[15px] font-medium tracking-tight">Questions</h2>
                <p className="mt-1.5 text-[14px] leading-relaxed text-ink-2">
                  Anything else?{" "}
                  <a href="mailto:help@glacierlabs.xyz" className="text-ink underline decoration-line-2 underline-offset-4 hover:decoration-ink">
                    help@glacierlabs.xyz
                  </a>
                </p>
              </div>
              <div className="divide-y divide-line border-t border-line md:border-l md:border-t-0">
                {FAQ.map((f) => (
                  <details key={f.q} className="group">
                    <summary className="flex min-h-14 cursor-pointer list-none items-center justify-between gap-6 px-6 py-4 text-[15px] font-medium tracking-tight [&::-webkit-details-marker]:hidden">
                      {f.q}
                      <Plus className="size-4 shrink-0 text-ink-3 transition-transform duration-300 group-open:rotate-45" />
                    </summary>
                    <p className="-mt-1 px-6 pb-5 text-[14px] leading-relaxed text-ink-2">{f.a}</p>
                  </details>
                ))}
              </div>
            </section>

            {/* Closing */}
            <section className="dot-grid border-t border-line px-6 py-20 text-center sm:py-24">
              <h2 className="text-[clamp(1.75rem,1rem+2.5vw,2.5rem)] font-semibold tracking-[-0.045em]">Get early access.</h2>
              <p className="mx-auto mt-3 max-w-sm text-[15px] text-ink-2">We’re letting people in a few at a time.</p>
              <JoinButton size="lg" className="mt-7" />
            </section>
          </div>
        </main>

        <SiteFooter />
      </div>
    </WaitlistProvider>
  );
}
