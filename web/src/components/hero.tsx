"use client";

import { InvitedBy, JoinButton } from "@/components/waitlist-dialog";
import { Fill, MacBook, Phone } from "./hero-art";

const BAR_KEYFRAMES = `@keyframes hero-bar{0%,100%{transform:scaleY(.55)}50%{transform:scaleY(1.15)}}.hero-bar{animation:hero-bar 1.1s ease-in-out infinite}@media (prefers-reduced-motion:reduce){.hero-bar{animation:none}}`;

/** Copy on the left; the real iPhone app overlapping a MacBook on the right. Stacks on small screens. */
export function Hero() {
  return (
    <section className="grid items-center gap-12 overflow-hidden px-6 pb-14 pt-16 sm:px-10 sm:pt-24 md:grid-cols-[0.9fr_1.1fr] md:gap-10 md:pb-24">
      <style>{BAR_KEYFRAMES}</style>
      <div>
        <div className="relative">
          <div className="absolute inset-x-0 -top-11 flex">
            <InvitedBy />
          </div>
        </div>
        <h1 className="enter text-[clamp(2.5rem,1rem+4.4vw,3.75rem)] font-semibold leading-[1.02] tracking-[-0.055em]">
          Run your Mac
          <br className="hidden sm:block" /> from your pocket.
        </h1>
        <p className="enter mt-5 max-w-[27rem] text-[17px] leading-relaxed text-ink-2" style={{ animationDelay: "80ms" }}>
          Say what you need on your iPhone. Skydive by OpenAI takes over your Mac, clicking, typing and switching apps
          until it’s done, at home or across town.
        </p>
        <div className="enter mt-8" style={{ animationDelay: "140ms" }}>
          <JoinButton size="lg" />
        </div>
      </div>

      <div
        className="enter relative mx-auto w-full max-w-[34rem] pb-4 md:max-w-none"
        style={{ animationDelay: "220ms" }}
        role="img"
        aria-label="Otoni on an iPhone showing a live view of a Mac, where Skydive is booking a train ticket."
      >
        <Fill className="w-[86%] md:w-[92%]" ratio={720 / 470}>{(w) => <MacBook width={w} hud={false} />}</Fill>
        <div className="absolute -bottom-2 right-0 w-[34%] md:w-[30%]">
          <Fill ratio={430 / 902}>{(w) => <Phone width={w} />}</Fill>
        </div>
      </div>
    </section>
  );
}
