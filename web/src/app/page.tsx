import { Plus } from "lucide-react";
import { Hero } from "@/components/hero";
import { SiteFooter } from "@/components/site-footer";
import { SiteHeader } from "@/components/site-header";
import { Button } from "@/components/ui/button";
import { FAQ, POINTS, STEPS } from "@/lib/content";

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
              Tap to click. Slide to scroll.
              <span className="text-ink-3"> Or tap the mic and tell Skydive what to do.</span>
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
            <h2 className="text-[clamp(1.75rem,1rem+2.5vw,2.5rem)] font-semibold tracking-[-0.045em]">Pair your devices.</h2>
            <Button asChild size="lg" className="mt-6"><a href="https://github.com/creedants/c3#run-from-source">Build C3 with Xcode</a></Button>
          </section>
        </div>
      </main>

      <SiteFooter />
    </div>
  );
}
