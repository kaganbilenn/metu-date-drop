import Link from "next/link";

export default function Home() {
  return (
    <main className="grid min-h-dvh place-items-center bg-stone-100 px-6 py-16 text-stone-950">
      <div className="w-full max-w-2xl border-l-4 border-red-800 pl-6 sm:pl-10">
        <h1 className="text-5xl font-semibold tracking-tight text-balance sm:text-7xl">
          METU Date Drop
        </h1>
        <p className="mt-5 max-w-lg text-lg leading-relaxed text-stone-700">
          ODTÜ öğrencileri için haftalık tanışma ve arkadaşlık eşleşmeleri.
        </p>
        <Link href="/login" className="mt-8 inline-flex rounded-lg bg-red-800 px-5 py-3 font-semibold text-white hover:bg-red-900">
          Üniversite e-postasıyla giriş yap
        </Link>
      </div>
    </main>
  );
}
