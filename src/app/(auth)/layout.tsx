import Link from "next/link";
import type { ReactNode } from "react";

export default function AuthLayout({ children }: { children: ReactNode }) {
  return (
    <main className="grid min-h-dvh place-items-center bg-stone-100 px-5 py-10 text-stone-950">
      <section className="w-full max-w-md rounded-2xl border border-stone-200 bg-white p-6 shadow-sm sm:p-9">
        <Link href="/" className="mb-8 inline-block text-sm font-semibold text-red-800 hover:underline">
          METU Date Drop
        </Link>
        {children}
      </section>
    </main>
  );
}
