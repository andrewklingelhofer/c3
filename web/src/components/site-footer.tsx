import Link from "next/link";

/** The one footer used on every page. */
export function SiteFooter() {
  const link = "flex min-h-11 items-center transition-colors hover:text-ink";
  return (
    <footer className="border-t border-line">
      <nav
        aria-label="Footer"
        className="mx-auto flex max-w-5xl flex-wrap items-center gap-x-5 px-4 py-3 text-[13px] text-ink-2 sm:px-6"
      >
        <span className="mr-auto flex min-h-11 items-center">C3 by Marcus Gibson</span>
        <a className={link} href="https://github.com/ayush-goyal/otoni">Based on Otoni by Ayush Goyal and the Otoni contributors</a>
        <Link className={link} href="/privacy-policy">
          Privacy
        </Link>
        <Link className={link} href="/terms-and-conditions">
          License
        </Link>
      </nav>
    </footer>
  );
}
