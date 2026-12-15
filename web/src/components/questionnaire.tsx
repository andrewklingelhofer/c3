"use client";

import { useActionState, useEffect, useState } from "react";
import { submitProfile, type ProfileState } from "@/app/actions";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import { LIMITS } from "@/lib/limits";

type Props = {
  email: string;
  defaults: { name: string };
  onSaved?: () => void | Promise<void>;
};
type Errors = NonNullable<NonNullable<ProfileState>["errors"]>;

/** Checked here for instant feedback; the server action enforces the same limits. */
function check(form: FormData): Errors {
  const e: Errors = {};
  const name = String(form.get("name") ?? "").trim();
  if (!name) e.name = "Tell us what to call you.";
  else if (name.length > LIMITS.name) e.name = `Please keep your name under ${LIMITS.name} characters.`;
  if (String(form.get("xHandle") ?? "").trim().length > LIMITS.xHandle) e.xHandle = "That’s too long for an X handle.";
  if (String(form.get("useCase") ?? "").trim().length > LIMITS.useCase)
    e.useCase = `Please keep this under ${LIMITS.useCase.toLocaleString()} characters.`;
  return e;
}

export function Questionnaire({ email, defaults, onSaved }: Props) {
  const [state, action, pending] = useActionState<ProfileState, FormData>(submitProfile, null);
  const [local, setLocal] = useState<Errors>({});
  const e = { ...(state?.errors ?? {}), ...local };

  useEffect(() => {
    if (state?.ok) void onSaved?.();
  }, [state, onSaved]);

  return (
    <form
      action={action}
      onSubmit={(ev) => {
        const errs = check(new FormData(ev.currentTarget));
        setLocal(errs);
        if (Object.keys(errs).length) ev.preventDefault();
      }}
      className="space-y-4"
      noValidate
    >
      <Field id="name" label="Name" error={e.name}>
        <Input id="name" name="name" defaultValue={defaults.name} autoComplete="name" required aria-invalid={Boolean(e.name)} />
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
            autoComplete="off"
            autoCapitalize="none"
            spellCheck={false}
            aria-invalid={Boolean(e.xHandle)}
            className="pl-8"
          />
        </div>
      </Field>

      <Field id="useCase" label="What would you use Otoni for?" hint="Optional" error={e.useCase}>
        <Textarea id="useCase" name="useCase" rows={4} aria-invalid={Boolean(e.useCase)} className="resize-none" />
      </Field>

      {e.form && (
        <p role="alert" className="text-[13px] text-destructive">
          {e.form}
        </p>
      )}

      <Button type="submit" size="lg" className="w-full" disabled={pending}>
        {pending ? "Submitting…" : "Submit"}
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
