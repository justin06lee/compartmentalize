export const metadata = { title: "Connect to a Mac · Compartmentalize", robots: { index: false } };

import { Connect } from "./Connect";

// A Mac's code as a link that can be tapped anywhere: what follows the # is
// the code (it never reaches this server), and the button hands it to the app
export default function Page() {
  return (
    <div className="wrap max-w-[440px] pt-24 pb-32 text-center fade-in">
      <img src="/mark.svg" alt="" width={96} height={96} className="mx-auto mb-8 rounded-[20px]" />
      <h1 className="text-[34px] font-semibold leading-[1.15] tracking-[-0.03em]">Your Mac&apos;s boards on this device</h1>
      <Connect />
    </div>
  );
}
