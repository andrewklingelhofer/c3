import { Plus } from "lucide-react";
import { Demo } from "@/components/demo";
import { SiteFooter } from "@/components/site-footer";
import { SiteHeader } from "@/components/site-header";
import { InvitedBy, JoinButton } from "@/components/waitlist-dialog";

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
    a: "An iPhone app and a Mac app that work as a pair. You say what you want on your phone, and Skydive by OpenAI does the clicking and typing on your Mac. There’s no chat window to babysit.",
  },
  {
    q: "What do I need?",
    a: "An iPhone on iOS 26 or later and a Mac on macOS 26 or later. Otoni is free during the beta.",
  },
  {
    q: "Does it work when I’m away from home?",
    a: "Yes. Otoni tries every route at once (same Wi‑Fi, Tailscale or an encrypted relay) and uses the fastest one that works.",
  },
  {
    q: "Can you see my screen or hear what I say?",
    a: "No. Everything between your iPhone and your Mac is end‑to‑end encrypted. When we relay traffic, we only pass along data we can’t read.",
  },
  {
    q: "When do I get in?",
    a: "We send TestFlight invites in waves. Friends who join with your link help you both get in sooner. To check your status, open the waitlist and sign in with the same Apple or Google account (choose Apple again if you used Hide My Email).",
  },
  {
    q: "How do I get help or delete my data?",
    a: "Email help@glacierlabs.xyz with your device, OS version and what happened, or to ask us to delete your account. Never send passwords, codes or pairing links.",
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
          {/* Hero */}
          <section className="px-4 pb-14 pt-16 text-center sm:px-6 sm:pb-16 sm:pt-28">
            <div className="relative">
              <div className="absolute inset-x-0 -top-11 flex justify-center">
                <InvitedBy />
              </div>
            </div>
            <h1 className="enter mx-auto max-w-3xl text-[clamp(2.25rem,10.6vw,2.75rem)] font-semibold leading-[1.02] tracking-[-0.055em] sm:text-[clamp(2.5rem,1.2rem+5vw,4.5rem)]">
              Talk to your Mac.
              <br />
              <span className="text-sage-lo">It does the rest.</span>
            </h1>
            <p className="enter mx-auto mt-5 max-w-[30rem] text-[17px] leading-relaxed text-ink-2" style={{ animationDelay: "80ms" }}>
              Say what you need from your iPhone. Your Mac takes it from there, clicking, typing and switching apps on
              its own until it’s done.
            </p>
            <div className="enter mt-8 flex justify-center" style={{ animationDelay: "140ms" }}>
              <JoinButton size="lg" />
            </div>
          </section>

          {/* Demo */}
          <section className="border-t border-line px-4 py-10 sm:px-10 sm:py-14">
            <div className="crosshairs enter rounded-xl border border-line bg-surface" style={{ animationDelay: "220ms" }}>
              <div className="dot-grid isolate overflow-hidden rounded-xl [-webkit-mask-image:-webkit-radial-gradient(white,black)]">
                <Demo />
              </div>
            </div>
          </section>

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
            <h2 className="text-[clamp(1.75rem,1rem+2.5vw,2.5rem)] font-semibold tracking-[-0.045em]">Get access.</h2>
            <JoinButton size="lg" className="mt-6" />
          </section>
        </div>
      </main>

      <SiteFooter />
    </div>
  );
}
