import { requestCode } from "@/app/auth-actions";

const messages = new Map([
  ["email", "Geçerli bir üniversite e-posta adresi gir."],
  ["eligibility", "Bu adresle öğrenci kaydı şu anda yapılamıyor."],
  ["rate", "Çok sık kod istendi. Biraz bekleyip tekrar dene."],
  ["expired", "Doğrulama oturumu sona erdi. Yeni bir kod iste."],
  ["membership", "Bu hesap için aktif bir öğrenci üyeliği bulunamadı."],
  ["unavailable", "Şu anda kod gönderilemiyor. Daha sonra tekrar dene."],
]);

export default async function LoginPage({ searchParams }: { searchParams: Promise<{ notice?: string }> }) {
  const notice = messages.get((await searchParams).notice ?? "");
  return (
    <>
      <h1 className="text-3xl font-semibold tracking-tight">Giriş yap</h1>
      <p className="mt-3 text-sm leading-6 text-stone-600">Üniversite e-posta adresine tek kullanımlık giriş kodu gönderelim.</p>
      {notice && <p role="alert" className="mt-5 rounded-lg bg-red-50 p-3 text-sm text-red-900">{notice}</p>}
      <form action={requestCode} className="mt-7 space-y-4">
        <label htmlFor="email" className="block text-sm font-medium">Üniversite e-posta adresi</label>
        <input id="email" name="email" type="email" autoComplete="email" autoCapitalize="none"
          spellCheck={false} maxLength={254} placeholder="e123456@metu.edu.tr" required
          className="w-full rounded-lg border border-stone-400 px-4 py-3 outline-offset-2 focus-visible:outline-red-800" />
        <button className="w-full rounded-lg bg-red-800 px-4 py-3 font-medium text-white hover:bg-red-900">Kod gönder</button>
      </form>
    </>
  );
}
