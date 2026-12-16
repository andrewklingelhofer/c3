import Link from "next/link";
import { GitHubLogo, Logo } from "./brand-icons";
import { Button } from "@/components/ui/button";

/** The one header used on every page. */
export function SiteHeader() {
  return (
    <header className="sticky top-0 z-40 border-b border-line bg-paper/80 backdrop-blur-md">
      <nav aria-label="Main" className="mx-auto flex h-14 max-w-5xl items-center justify-between px-4 sm:px-6">
        <Link href="/" className="flex min-h-11 items-center gap-2 text-[15px] font-semibold tracking-tight">
          <Logo className="size-7" />
          C3
        </Link>
        <div className="flex items-center gap-3 sm:gap-5">
          <a
            href="https://github.com/creedants/c3"
            target="_blank"
            rel="noopener noreferrer"
            className="inline-flex min-h-11 items-center gap-1.5 rounded-sm text-[13px] font-medium text-ink-2 transition-colors hover:text-ink focus-visible:outline-2 focus-visible:outline-offset-2"
          >
            <GitHubLogo className="size-4" />
            GitHub
          </a>
          <Button asChild variant="outline"><a href="https://github.com/creedants/c3#run-from-source">Get C3</a></Button>
        </div>
      </nav>
    </header>
  );
}
