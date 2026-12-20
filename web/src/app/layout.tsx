import type { Metadata } from "next";
import Link from "next/link";
import "./globals.css";

export const metadata: Metadata = {
  title: "Compartmentalize",
  description: "A paint program for Mac and Windows where any box you draw can become a whole new canvas.",
  icons: { icon: "/mark.svg" },
};

export default function RootLayout({ children }: LayoutProps<"/">) {
  return (
    <html lang="en">
      <body className="min-h-dvh flex flex-col">
        <header className="wrap flex items-center justify-between py-5">
          <Link href="/" className="flex items-center gap-2.5 font-semibold tracking-tight">
            <img src="/mark.svg" alt="" width={28} height={28} className="rounded-md" />
            Compartmentalize
          </Link>
          <nav className="flex items-center gap-6 text-[15px] text-[var(--ink-soft)]">
            <Link href="/#sync" className="hover:text-[var(--ink)] transition-colors">Sync</Link>
            <Link href="/account" className="hover:text-[var(--ink)] transition-colors">Account</Link>
          </nav>
        </header>
        <main className="flex-1">{children}</main>
        <footer className="wrap py-10 text-[13px] text-[var(--ink-faint)] flex justify-between">
          <span>Made by justin06lee</span>
          <span>Based on Paintbrush · GPLv3</span>
        </footer>
      </body>
    </html>
  );
}
