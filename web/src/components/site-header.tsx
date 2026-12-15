import Link from "next/link";
import { Logo } from "./brand-icons";
import { JoinButton } from "./waitlist-dialog";

/** The one header used on every page. */
export function SiteHeader() {
  return (
    <header className="sticky top-0 z-40 border-b border-line bg-paper/80 backdrop-blur-md">
      <nav className="mx-auto flex h-14 max-w-5xl items-center justify-between px-4 sm:px-6">
        <Link href="/" className="flex min-h-11 items-center gap-2 text-[15px] font-semibold tracking-tight">
          <Logo className="size-7" />
          Otoni
        </Link>
        <JoinButton variant="outline" className="h-11 px-3.5 text-[13px] sm:h-9">
          Join waitlist
        </JoinButton>
      </nav>
    </header>
  );
}
