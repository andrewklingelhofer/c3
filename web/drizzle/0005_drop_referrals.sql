ALTER TABLE "waitlist_entry" DROP CONSTRAINT "waitlist_entry_referral_code_unique";--> statement-breakpoint
ALTER TABLE "waitlist_entry" DROP CONSTRAINT "waitlist_entry_referred_by_waitlist_entry_id_fk";
--> statement-breakpoint
ALTER TABLE "waitlist_entry" DROP COLUMN "referral_code";--> statement-breakpoint
ALTER TABLE "waitlist_entry" DROP COLUMN "referred_by";--> statement-breakpoint
ALTER TABLE "waitlist_entry" DROP COLUMN "referral_count";