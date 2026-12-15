import * as React from "react"
import { cn } from "@/lib/utils"

function Textarea({ className, ...props }: React.ComponentProps<"textarea">) {
  return (
    <textarea
      data-slot="textarea"
      className={cn(
        "flex min-h-24 py-3 leading-relaxed w-full min-w-0 rounded-lg border border-line-2 bg-surface px-3.5 text-[15px] text-ink outline-none transition-[border,box-shadow,background] duration-200 placeholder:text-ink-3 hover:border-[rgb(29_37_32/.22)] focus-visible:border-sage-lo focus-visible:bg-white focus-visible:ring-4 focus-visible:ring-sage/35 disabled:cursor-default disabled:bg-paper-2/70 disabled:text-ink-2 aria-invalid:border-destructive aria-invalid:ring-4 aria-invalid:ring-destructive/15",
        className
      )}
      {...props}
    />
  )
}

export { Textarea }
