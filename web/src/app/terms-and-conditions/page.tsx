import { LegalPage, legalMetadata } from "@/components/legal";

export const metadata = legalMetadata("License and credits", "/terms-and-conditions", "C3 · License and credits");

export default function Page() {
  return <LegalPage title="License and credits">{`C3 is an independent fork by Marcus Gibson, based on [Otoni](https://github.com/ayush-goyal/otoni) by Ayush Goyal and the Otoni contributors.

The [MIT License](https://github.com/creedants/c3/blob/main/LICENSE) grants permission to use, modify and redistribute the software under its terms. Include the copyright and permission notices with copies or substantial portions. The software is provided without warranty.

Use C3 only with devices you are authorized to control. Optional services have their own terms. C3 is independent of OpenAI.`}</LegalPage>;
}
