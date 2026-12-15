import { ArrowUpRight } from "lucide-react";
import Link from "next/link";
import { Logo } from "./brand-icons";
import { JoinButton } from "./waitlist-dialog";

// Avoid a public 404 while the repository is private. Set the flag before building.
const showGitHub = process.env.NODE_ENV === "development" || process.env.OTONI_GITHUB_PUBLIC === "1";

/** The one header used on every page. */
export function SiteHeader() {
  return (
    <header className="sticky top-0 z-40 border-b border-line bg-paper/80 backdrop-blur-md">
      <nav aria-label="Main" className="mx-auto flex h-14 max-w-5xl items-center justify-between px-4 sm:px-6">
        <Link href="/" className="flex min-h-11 items-center gap-2 text-[15px] font-semibold tracking-tight">
          <Logo className="size-7" />
          Otoni
        </Link>
        <div className="flex items-center gap-3 sm:gap-5">
          {showGitHub && (
            <a
              href="https://github.com/Ayush-Goyal/otoni"
              className="inline-flex min-h-11 items-center gap-0.5 rounded-sm text-[13px] font-medium text-ink-2 transition-colors hover:text-ink focus-visible:outline-2 focus-visible:outline-offset-2"
              rel="noreferrer"
            >
              GitHub
              <ArrowUpRight aria-hidden="true" className="hidden size-3.5 sm:block" />
            </a>
          )}
          <JoinButton variant="outline" className="h-11 px-3.5 text-[13px] sm:h-9">
            Join waitlist
          </JoinButton>
        </div>
      </nav>
    </header>
  );
}
