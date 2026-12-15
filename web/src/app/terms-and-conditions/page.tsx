import { LegalPage, legalMetadata } from "@/components/legal";

export const metadata = legalMetadata("Terms of Use", "/terms-and-conditions",
  "The terms for using Otoni: the website, waitlist, iPhone, iPad and Mac apps, and relay.");

const terms = `
These Terms of Use (“Terms”) are an agreement between you and Glacier Labs, LLC (“Glacier Labs,” “we,” “us”). They cover Otoni, including the otoni.app website, the waitlist, our iPhone, iPad and Mac apps, and the relay we operate (together, the “Service”). By using the Service, you agree to these Terms and to our [Privacy Policy](/privacy-policy). If you don’t agree, don’t use the Service.

## Eligibility

You must be at least 18 years old and able to form a binding contract to use the Service. If you use it on behalf of a company or other organization, you confirm that you have authority to accept these Terms for it.

## Accounts, waitlist and beta access

You sign in with an Apple or Google account. You’re responsible for keeping your account and devices secure and for all activity under your account. Joining the waitlist doesn’t guarantee access or a release date. Invitations and invite codes are personal to you, may expire, and may not be sold or transferred.

Otoni is in beta. Features may change, break or be removed, and we may limit, suspend or end the beta at any time. The Service is currently free. If we introduce paid features, we’ll tell you before you are charged.

## Your devices and authorization

Only pair Otoni with, and control, a Mac you own or are authorized to use. Keep pairing codes and links private, and remove any device you no longer trust. You’re responsible for everything done through your paired devices, including by anyone you let use them.

## Automation and AI

Otoni passes your instructions to your Mac, where apps and AI agents such as Skydive can open apps, click, type, send messages, make purchases, change settings and delete files. Speech, AI and automation can misunderstand you or act unexpectedly. You are responsible for the instructions you give and for the actions taken on your Mac as a result. Check which Mac and app are active, review important actions before they happen, and keep backups. Don’t use Otoni for emergencies, safety‑critical tasks or decisions that need professional judgment, such as medical, legal or financial ones, without your own careful review.

## Third‑party services

Otoni works with services we don’t control, including Skydive and ChatGPT from OpenAI, Apple and Google sign‑in, Apple iCloud, Tailscale and Cloudflare. Your use of them is governed by their terms and privacy policies, and they may charge you separately. We aren’t responsible for third‑party services, and their availability may change. Otoni is not affiliated with or endorsed by OpenAI. Skydive and ChatGPT are trademarks of OpenAI. Other trademarks belong to their owners.

## Acceptable use

You agree not to use the Service to break the law or anyone’s rights; to access, monitor or control a device or account without authorization; to harass, spy on or harm anyone; to distribute malware or interfere with any network or system; to bypass the waitlist, invite codes or other access controls; to overload, probe or misuse our website, accounts or relay, or use the relay for traffic unrelated to Otoni; or to help anyone else do any of these things.

## Open source and our brand

The Otoni source code is available under the MIT License, which governs your use of that code. These Terms govern your use of the Service we operate and of the official apps we distribute. The Otoni name, logo and app icons belong to Glacier Labs and are not licensed under the MIT License. If you build or distribute your own version, use your own name and artwork, and don’t suggest that we endorse it.

## Your content and feedback

You keep your rights in the information and instructions you provide. You give us a limited license to process that information only as needed to operate and improve the Service, as described in our Privacy Policy. If you send us feedback or suggestions, we may use them without any obligation to you.

## Suspension and termination

You may stop using the Service at any time and can ask us to delete your account by emailing [help@otoni.app](mailto:help@otoni.app). We may suspend or end your access at any time, including if we reasonably believe you have broken these Terms, to protect the Service or other users, or if we stop offering the Service. Sections that by their nature should survive termination will survive, including those on automation and AI, disclaimers, limitation of liability, indemnification and governing law.

## Disclaimers

THE SERVICE IS PROVIDED “AS IS” AND “AS AVAILABLE,” WITHOUT WARRANTIES OF ANY KIND, WHETHER EXPRESS, IMPLIED OR STATUTORY, INCLUDING WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE, TITLE AND NON‑INFRINGEMENT. WE DON’T WARRANT THAT THE SERVICE WILL BE UNINTERRUPTED, SECURE OR ERROR‑FREE, THAT IT WILL WORK WITH ANY PARTICULAR DEVICE OR THIRD‑PARTY SERVICE, OR THAT ANY ACTION TAKEN ON YOUR MAC WILL BE CORRECT OR WHAT YOU INTENDED.

## Limitation of liability

TO THE FULLEST EXTENT PERMITTED BY LAW, GLACIER LABS AND ITS MEMBERS, EMPLOYEES AND AGENTS WILL NOT BE LIABLE FOR ANY INDIRECT, INCIDENTAL, SPECIAL, CONSEQUENTIAL, EXEMPLARY OR PUNITIVE DAMAGES, OR FOR ANY LOSS OF PROFITS, REVENUE, DATA OR GOODWILL, ARISING FROM OR RELATED TO THE SERVICE OR ANY ACTION TAKEN ON YOUR DEVICES, EVEN IF WE HAVE BEEN TOLD SUCH DAMAGES ARE POSSIBLE. OUR TOTAL LIABILITY FOR ALL CLAIMS RELATED TO THE SERVICE IS LIMITED TO THE GREATER OF THE AMOUNT YOU PAID US FOR THE SERVICE IN THE 12 MONTHS BEFORE THE CLAIM OR US$100. Some jurisdictions don’t allow certain exclusions or limits, so some of the above may not apply to you.

## Indemnification

To the extent permitted by law, you will defend, indemnify and hold harmless Glacier Labs and its members, employees and agents from any claims, losses, liabilities and expenses, including reasonable attorneys’ fees, arising from your use of the Service, your instructions and the actions taken on your devices, your violation of these Terms, or your violation of anyone’s rights.

## Governing law and disputes

These Terms are governed by the laws of the State of Georgia, USA, without regard to its conflict‑of‑law rules. Any dispute arising from these Terms or the Service will be resolved exclusively in the state or federal courts located in Georgia, and you and Glacier Labs consent to their jurisdiction. Either party may bring an individual claim in small claims court where it qualifies.

## Apps from Apple

If you downloaded Otoni from the App Store or TestFlight, these Terms are between you and Glacier Labs, not Apple. Apple’s standard Licensed Application End User License Agreement also applies to the app. Apple has no obligation to provide maintenance or support for it, and Apple is not responsible for any claims relating to the app, including product liability, legal compliance or intellectual property claims. Apple and its subsidiaries are third‑party beneficiaries of these Terms as they relate to the app and may enforce them against you.

## Changes to these Terms

We may update these Terms from time to time. We’ll change the date at the top, and if a change is significant, we’ll give you notice, for example on the website or by email. By continuing to use the Service after the changes take effect, you accept the updated Terms.

## General

These Terms and our Privacy Policy are the entire agreement between you and Glacier Labs about the Service. If any part of these Terms is found unenforceable, the rest remains in effect. Our failure to enforce a provision is not a waiver. You may not transfer these Terms without our consent. We may transfer them in connection with a merger, acquisition or sale of assets. Nothing in these Terms limits rights that you have under applicable law and that cannot be waived.

## Contact us

Questions about these Terms: [help@otoni.app](mailto:help@otoni.app), Glacier Labs, LLC.
`;

export default function Terms() {
  return <LegalPage title="Terms of Use">{terms}</LegalPage>;
}
