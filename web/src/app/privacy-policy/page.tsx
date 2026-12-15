import { LegalPage, legalMetadata } from "@/components/legal";

export const metadata = legalMetadata("Privacy Policy", "/privacy-policy",
  "What Otoni collects, how screen and voice data travel between your devices, who we share data with, and how to access or delete it.");

const policy = `
This Privacy Policy explains how Glacier Labs, LLC (“Glacier Labs,” “we,” “us”) collects, uses and shares information when you use Otoni, including the otoni.app website, the waitlist, our iPhone, iPad and Mac apps, and the relay we operate (together, the “Service”).

The short version: your screen, voice and commands travel between your own devices, end‑to‑end encrypted, and we can’t read them. We collect what we need to run your account and the waitlist. We don’t sell your personal information, show ads or use your data to train AI models.

## Information we collect

**Account information.** When you sign in with Apple or Google, we receive your name, email address, profile photo (if your provider shares one), an account identifier and the tokens needed to keep you signed in. If you choose to hide your email, Apple gives us a private relay address. We never receive your Apple or Google password.

**Waitlist information.** We store your signup date, waitlist and invitation status, and anything you add in the waitlist form, such as your name, an optional X handle and how you plan to use Otoni. If you redeem an invite code, we record that and limit repeated attempts.

**Technical and usage information.** When you sign in, we record your IP address and browser or device type with your session. We derive your approximate country from your IP address. If you arrive from another site or a campaign link, we record the referring domain and the campaign details in the link. Our hosting and network providers keep operational logs, such as IP addresses, request times and errors, which we use to keep the Service working and secure.

**On your devices.** The apps create encryption keys for pairing and store them, along with your sign‑in session, in your device’s Keychain. If iCloud sync is available, pairing records sync through your own iCloud account, under Apple’s privacy policy. We don’t have access to your iCloud data.

## Your screen, voice and commands

The Otoni apps send your Mac’s screen, your commands and, when you turn it on, your voice between your iPhone or iPad and your Mac. This content is end‑to‑end encrypted between your paired devices. We don’t store it and can’t read it.

**How your devices connect.** Your devices connect directly when possible, over your local network or Tailscale. Otherwise, encrypted traffic passes through the Otoni relay, which runs on Cloudflare, or through a Cloudflare tunnel started by the Mac app. To set up direct connections, your devices also contact connection servers run by Cloudflare and Google. These services can see network details such as IP addresses, timing and the amount of data sent, but not the content. Our relay stores only your Mac’s public key, the time of its last connection and a list of devices you have removed.

**Microphone.** Otoni uses your iPhone or iPad microphone only while voice is turned on, never in the background. Your voice plays into the “Otoni Microphone” on your Mac, where Skydive in the ChatGPT app can hear it. OpenAI processes it under its own terms and privacy policy. We don’t receive your audio, and Otoni does not record it.

**Camera.** Otoni uses your camera only while you scan your Mac’s pairing code, in Otoni or with your Camera app. The code is read on your device. Otoni does not record or upload camera images.

You can turn off microphone, screen recording, accessibility and local network access at any time in your device settings. Some features stop working without them.

## How we use information

We use information to create and secure your account, run the waitlist and send invitations, provide and support the Service, send you messages about your account or the Service, understand which sites and campaigns bring people to Otoni, prevent fraud and abuse, and comply with the law. We don’t sell your personal information or share it for targeted advertising.

## Cookies and analytics

The website uses cookies that are needed for sign‑in and security, including short‑lived cookies that protect the sign‑in process. If you arrive from another site or a campaign link, a cookie keeps those details until you join the waitlist or for up to 30 days. We use Cloudflare Web Analytics to count visits, see which sites refer visitors and measure page speed. It doesn’t use cookies or track you across sites, and we don’t send it your account details or waitlist answers.

## How we share information

We share information only as described here. **Service providers** process data for us under contract: Vercel (website hosting), Neon (database), Cloudflare (relay, networking and analytics), and Apple and Google (sign‑in). **Services you choose**, such as Apple iCloud, Tailscale and OpenAI, handle information under their own terms. We may also disclose information **when required by law** or to protect the rights, property or safety of our users, the public or Glacier Labs, and as part of a **merger, acquisition or sale of assets**, subject to this policy.

## Retention

We keep account and waitlist information while your account is open and as needed to provide the Service. Sign‑in sessions expire. When you ask us to delete your account, we delete your account and waitlist information within 30 days, unless we must keep certain records for legal, security or fraud‑prevention reasons. Logs and backups are kept for a limited time and then deleted.

## Security

We protect information with measures such as encryption in transit, end‑to‑end encryption between your devices and limited access to our systems. No method of transmission or storage is completely secure, so we can’t guarantee absolute security. Keep your devices, accounts and pairing codes private.

## Your choices and rights

You can ask us to access, correct or delete your information, or to remove you from the waitlist, by emailing [help@otoni.app](mailto:help@otoni.app) with the subject “Otoni privacy.” Depending on where you live, you may have more rights under local law, such as the right to know what we collect, to receive a copy of your data or to object to certain uses. We’ll respond within the time required by law and may need to verify your identity first. We won’t treat you differently for exercising your rights. Please never send passwords or pairing links by email.

## Children

Otoni is for people 18 and older. We don’t knowingly collect personal information from anyone under 18. If you believe a minor has given us information, contact us and we’ll delete it.

## International users

Glacier Labs is based in the United States, and our service providers may process information in the United States and other countries. Data protection laws there may differ from those where you live.

## Changes to this policy

We may update this policy from time to time. We’ll change the date at the top, and if a change is significant, we’ll give you notice, for example on the website or by email.

## Contact us

Questions about this policy or your information: [help@otoni.app](mailto:help@otoni.app), Glacier Labs, LLC. See also our [Terms of Use](/terms-and-conditions).
`;

export default function PrivacyPolicy() {
  return <LegalPage title="Privacy Policy">{policy}</LegalPage>;
}
