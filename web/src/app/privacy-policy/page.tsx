import { LegalPage, legalMetadata } from "@/components/legal";

export const metadata = legalMetadata("Privacy and data flow", "/privacy-policy", "C3 · Privacy and data flow");

export default function Page() {
  return <LegalPage title="Privacy and data flow">{`## Paired devices

By default C3 pairs your phone and Mac by QR code without a hosted account. Pairing keys are stored on your devices. C3 sends screen content, microphone audio and controls over an encrypted connection between the paired devices. Only approve a device you recognize.

## Optional services

Voice commands reach Skydive on your Mac. Check its settings and privacy terms before sharing sensitive information. Remote connections can use a tunnel or relay whose operator can observe connection metadata.

## Website and sign-in

Website hosts can receive IP addresses and request logs. Deployments can enable Cloudflare analytics and campaign cookies. If a deployment enables sign-in, the account server receives identity information from Apple or Google and stores account and access records. Contact the operator of that deployment about its records.`}</LegalPage>;
}
