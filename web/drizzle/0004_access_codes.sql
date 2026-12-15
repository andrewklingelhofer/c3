CREATE TABLE "access_attempt" (
	"user_id" text PRIMARY KEY NOT NULL,
	"attempts" integer NOT NULL,
	"started_at" timestamp with time zone NOT NULL,
	"redeemed_id" uuid
);
--> statement-breakpoint
CREATE TABLE "access_code" (
	"id" uuid PRIMARY KEY DEFAULT gen_random_uuid() NOT NULL,
	"digest" text NOT NULL,
	"label" text NOT NULL,
	"remaining" integer NOT NULL,
	"expires_at" timestamp with time zone NOT NULL,
	"revoked_at" timestamp with time zone,
	"created_at" timestamp with time zone DEFAULT now() NOT NULL,
	CONSTRAINT "access_code_digest_unique" UNIQUE("digest")
);
--> statement-breakpoint
ALTER TABLE "access_attempt" ADD CONSTRAINT "access_attempt_user_id_user_id_fk" FOREIGN KEY ("user_id") REFERENCES "public"."user"("id") ON DELETE cascade ON UPDATE no action;--> statement-breakpoint
ALTER TABLE "access_attempt" ADD CONSTRAINT "access_attempt_redeemed_id_access_code_id_fk" FOREIGN KEY ("redeemed_id") REFERENCES "public"."access_code"("id") ON DELETE no action ON UPDATE no action;