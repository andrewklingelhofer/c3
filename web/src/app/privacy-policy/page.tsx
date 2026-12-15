import { LegalPage, legalMetadata } from "@/components/legal";

export const metadata = legalMetadata("Privacy Policy", "/privacy-policy",
  "How Glacier Labs handles Otoni sign-in, waitlist information, device pairing, voice and screen data, and how to request deletion.");

const policy = `
Glacier Labs, LLC operates Otoni. This policy covers otoni.app, the beta waitlist, and our iPhone and Mac apps.

## Accounts and the waitlist

When you sign in with Apple or Google, we receive an account identifier, authentication tokens and the profile details your provider shares, such as your email address, name and profile photo. Apple may supply a private relay address. We do not receive your Apple or Google password.

We use this information to recognize you, secure your session, show your place in line and send beta invitations. We store your signup date, invitation status, referral code and referral activity. We may also record the referring site’s domain, campaign source, medium and name, approximate country, IP address, browser details and your questionnaire responses, including your name, optional X handle and how you plan to use Otoni.

## Your devices and commands

Pairing gives your iPhone access to your Mac. The apps exchange commands, screen images and, when enabled, microphone audio over encrypted connections. Pairing information may sync through iCloud. A relay may carry encrypted traffic and receive connection information such as IP addresses and timing.

Otoni uses Apple speech recognition for dictation. If on-device recognition is unavailable, Apple may process speech remotely. Text and audio sent to your Mac can reach the app or AI service you choose. Its own privacy policy applies. You can change microphone, speech, screen recording and accessibility permissions in device settings.

## Storage and service providers

We use cookies for sign-in. We keep the first referring domain or campaign details and a referral code in separate cookies until you join or for up to 30 days. We use these to credit invitations and measure which channels bring people to Otoni. Native apps use the device Keychain for sign-in. Signing out ends the session on that device. It does not unpair your devices.

We use Cloudflare Web Analytics to count page views and visits, see which sites refer visitors and measure page speed. It does not use tracking cookies. We don’t send your sign-in details or waitlist answers to the analytics service.

We use services including Vercel for hosting, Neon for database storage, Cloudflare for networking, and Apple and Google for authentication. These providers may process information outside your country. We use operational logs to diagnose problems and prevent abuse. We may disclose information when required by law.

## Your choices

We keep account and waitlist records while needed to provide the service, manage invitations and meet security or legal obligations. Backups and logs may remain for a limited period after deletion.

To request access, correction, removal from the waitlist or deletion of your account, email [help@glacierlabs.xyz](mailto:help@glacierlabs.xyz) with the subject “Otoni privacy”. We may ask you to verify your identity. Please never send a password or pairing link.

We’ll update the date above when this policy changes. Read our [Terms of Use](/terms-and-conditions).
`;

export default function PrivacyPolicy() {
  return <LegalPage title="Privacy Policy">{policy}</LegalPage>;
}
