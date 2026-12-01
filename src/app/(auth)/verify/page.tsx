import Link from "next/link";
import { cookies } from "next/headers";
import { redirect } from "next/navigation";
import { verifyCode } from "@/app/auth-actions";
import { pendingEmailCookie } from "@/lib/supabase/auth";

const messages = new Map([
  ["code", "Kod yanlış veya süresi dolmuş. Kodu kontrol et ya da yeni bir kod iste."],
  ["rate", "Çok fazla doğrulama denemesi yapıldı. Biraz bekleyip tekrar dene."],
  ["unavailable", "Doğrulama şu anda kullanılamıyor. Daha sonra tekrar dene."],
]);

export default async function VerifyPage({ searchParams }: { searchParams: Promise<{ notice?: string }> }) {
  const email = (await cookies()).get(pendingEmailCookie)?.value;
  if (!email) {
    redirect("/login?notice=expired");
  }
  const notice = messages.get((await searchParams).notice ?? "");

  return (
    <>
      <h1 className="text-3xl font-semibold tracking-tight">E-postanı doğrula</h1>
      <p className="mt-3 text-sm leading-6 text-stone-600">
        <strong className="wrap-break-word font-medium">{email}</strong> adresine gönderilen altı haneli kodu gir.
      </p>
      {notice && <p role="alert" className="mt-5 rounded-lg bg-red-50 p-3 text-sm text-red-900">{notice}</p>}
      <form action={verifyCode} className="mt-7 space-y-4">
        <label htmlFor="code" className="block text-sm font-medium">Doğrulama kodu</label>
        <input id="code" name="code" type="text" inputMode="numeric" autoComplete="one-time-code"
          pattern="[0-9]{6}" maxLength={6} placeholder="000000" required
          className="w-full rounded-lg border border-stone-400 px-4 py-3 text-lg tracking-widest outline-offset-2 focus-visible:outline-red-800" />
        <button className="w-full rounded-lg bg-red-800 px-4 py-3 font-medium text-white hover:bg-red-900">Doğrula ve giriş yap</button>
      </form>
      <Link href="/login" className="mt-6 inline-block py-2 text-sm font-medium text-red-800 hover:underline">
        Yeni kod iste veya adresi değiştir
      </Link>
    </>
  );
}
