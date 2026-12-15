import { LegalPage, legalMetadata } from "@/components/legal";

export const metadata = legalMetadata("Support", "/support",
  "Get help with Otoni sign-in, the beta waitlist, and connecting your iPhone and Mac.");

const support = `
For help with Otoni, email [help@glacierlabs.xyz](mailto:help@glacierlabs.xyz). Include your device model, OS version and what happened. Never send passwords, verification codes, private screenshots or pairing links.

## Find your waitlist spot

Open the [waitlist](/?waitlist=1) and sign in with the same Apple or Google account you used to join. If you used Hide My Email, choose Apple again. If your sign-in expired, start a new one from the website.

## Connect your iPhone and Mac

Open Otoni on your Mac and follow the setup steps. Open Otoni on your iPhone using the same iCloud account, or use the pairing link from your Mac. Joining the waitlist does not grant access to your Mac.

## Account and privacy requests

To request account deletion or help with your information, email [help@glacierlabs.xyz](mailto:help@glacierlabs.xyz). See our [Privacy Policy](/privacy-policy) and [Terms of Use](/terms-and-conditions).
`;

export default function Support() {
  return <LegalPage title="Support">{support}</LegalPage>;
}
