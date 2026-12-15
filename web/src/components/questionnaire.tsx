"use client";

import { useActionState, useEffect, useState } from "react";
import { submitProfile, type ProfileState } from "@/app/actions";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";

type Props = {
  email: string;
  defaults: { name: string; xHandle: string; useCase: string };
  submitLabel: string;
  onSaved?: () => void | Promise<void>;
};

const MAX_USE = 280;

export function Questionnaire({ email, defaults, submitLabel, onSaved }: Props) {
  const [state, action, pending] = useActionState<ProfileState, FormData>(submitProfile, null);
  const [count, setCount] = useState(defaults.useCase.length);
  const e = state?.errors ?? {};

  useEffect(() => {
    if (state?.ok) void onSaved?.();
  }, [state, onSaved]);

  return (
    <form action={action} className="space-y-4" noValidate>
      <Field id="name" label="Name" error={e.name}>
        <Input id="name" name="name" defaultValue={defaults.name} autoComplete="name" required maxLength={80} aria-invalid={Boolean(e.name)} />
      </Field>

      <Field id="email" label="Email">
        <Input id="email" value={email} readOnly disabled />
      </Field>

      <Field id="xHandle" label="X handle" hint="Optional" error={e.xHandle}>
        <div className="relative">
          <span className="pointer-events-none absolute left-3.5 top-1/2 -translate-y-1/2 text-[15px] text-ink-3">@</span>
          <Input
            id="xHandle"
            name="xHandle"
            defaultValue={defaults.xHandle}
            autoComplete="off"
            autoCapitalize="none"
            spellCheck={false}
            placeholder="username"
            aria-invalid={Boolean(e.xHandle)}
            className="pl-8"
          />
        </div>
      </Field>

      <Field id="useCase" label="What would you use Otoni for?" hint="Optional" error={e.useCase}>
        <Textarea
          id="useCase"
          name="useCase"
          defaultValue={defaults.useCase}
          rows={3}
          maxLength={MAX_USE}
          onChange={(ev) => setCount(ev.target.value.length)}
          placeholder="e.g. Keep things moving on my Mac while I’m away from my desk."
          aria-invalid={Boolean(e.useCase)}
          className="resize-none"
        />
        <span className="mt-1 block text-right font-mono text-[11px] tabular-nums text-ink-3">
          {count}/{MAX_USE}
        </span>
      </Field>

      {e.form && (
        <p role="alert" className="text-[13px] text-destructive">
          {e.form}
        </p>
      )}

      <Button type="submit" size="lg" className="w-full" disabled={pending}>
        {pending ? "Saving…" : submitLabel}
      </Button>
    </form>
  );
}

function Field({ id, label, hint, error, children }: { id: string; label: string; hint?: string; error?: string; children: React.ReactNode }) {
  return (
    <div>
      <div className="mb-1.5 flex items-baseline justify-between px-0.5">
        <Label htmlFor={id} className="text-[13px] font-medium text-ink">
          {label}
        </Label>
        {hint && <span className="text-[12px] text-ink-3">{hint}</span>}
      </div>
      {children}
      {error && (
        <p role="alert" className="mt-1.5 px-0.5 text-[12.5px] text-destructive">
          {error}
        </p>
      )}
    </div>
  );
}
