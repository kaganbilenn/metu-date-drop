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
        <p className="mt-8 text-sm font-semibold text-red-800">Yakında</p>
      </div>
    </main>
  );
}
