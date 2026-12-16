"use client";

import "./globals.css";

// Replaces the root layout when it fails, so it brings its own document and no shared components.
// Never show or log the error itself: server messages can carry account details.
export default function GlobalError({ retry }: { error: unknown; retry: () => void }) {
  return (
    <html lang="en" className="antialiased">
      <body className="flex min-h-dvh flex-col items-center justify-center bg-paper px-6 text-center font-sans text-ink">
        <title>Something went wrong · C3</title>
        <h1 className="text-3xl font-semibold tracking-[-0.045em]">Something went wrong.</h1>
        <p className="mt-3 max-w-sm text-[15px] leading-relaxed text-ink-2">
          Try again in a moment. If it keeps happening, visit{" "}
          <a href="https://github.com/creedants/c3" className="text-ink underline underline-offset-4">
            the C3 repository
          </a>
          .
        </p>
        <button
          type="button"
          onClick={() => retry()}
          className="mt-8 h-11 rounded-full bg-ink px-5 text-[15px] font-medium text-paper"
        >
          Try again
        </button>
      </body>
    </html>
  );
}
