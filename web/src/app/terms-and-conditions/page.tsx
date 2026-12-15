import { LegalPage, legalMetadata } from "@/components/legal";

export const metadata = legalMetadata("Terms of Use", "/terms-and-conditions",
  "Terms for joining the Otoni beta and using the website, iPhone and Mac apps from Glacier Labs.");

const terms = `
These terms cover the Otoni website, waitlist and apps provided by Glacier Labs, LLC. By using Otoni, you agree to these terms. Our [Privacy Policy](/privacy-policy) explains how we handle information.

## Beta access

Signing in lets you join the waitlist or access your account. Invitations go out in waves. A waitlist position or referral does not guarantee access or a release date. Beta features can change, fail or become unavailable.

## Use only devices you control

Only pair or control a Mac you own or have permission to use. Keep your account, devices, QR codes and pairing links private. Remove devices you no longer trust. Do not use Otoni for unauthorized access, surveillance, interference with other users or unlawful activity.

## Review commands and results

A voice command or remote tap can change files, send messages or trigger actions in other apps. Speech recognition and AI agents can make mistakes. Check which Mac and app are active, review important actions and keep backups. Do not rely on the beta for emergencies or safety-critical tasks.

You retain your rights in your content. Use only material you have permission to process. Third-party apps, account providers and AI services have their own terms and may charge separately.

## Availability and changes

We may limit access to prevent misuse or protect the service. You can stop using Otoni at any time. We provide the beta as available, without promising uninterrupted or error-free operation. These terms do not limit rights that applicable law protects.

We’ll update the date above when these terms change. Contact [help@glacierlabs.xyz](mailto:help@glacierlabs.xyz) with questions or account requests.
`;

export default function Terms() {
  return <LegalPage title="Terms of Use">{terms}</LegalPage>;
}
