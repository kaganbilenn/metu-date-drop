import type { DropMode, DropState } from "./weekly";

export const modeCopy: Record<DropMode, { name: string; description: string }> = {
  date: { name: "Date Drop", description: "Romantik tanışmalar için haftalık döngü." },
  friend: { name: "Friend Drop", description: "Yeni arkadaşlıklar için haftalık döngü." },
};

export const stateCopy: Record<DropState, { label: string; deadline?: string; detail?: string }> = {
  upcoming: { label: "Yaklaşan", deadline: "Katılım açılıyor" },
  open: { label: "Katılıma açık", deadline: "Katılım kapanıyor" },
  joined: { label: "Katıldın", deadline: "Katılım kapanıyor" },
  closed: { label: "Katılım kapalı", deadline: "Planlanan sonuç zamanı" },
  awaiting_results: { label: "Sonuçlar bekleniyor", deadline: "Planlanan sonuç zamanı", detail: "Sonuçlar yayımlandığında durum güncellenecek." },
  revealed: { label: "Sonuçlar açıklandı", deadline: "Döngü sona eriyor" },
  no_cycle: { label: "Aktif döngü yok", detail: "Üniversiten için takvim eklendiğinde burada görünecek." },
};

export const dashboardCopy = {
  title: "Kontrol paneli",
  weekly: "Haftalık Drop’lar",
  profile: "Profil durumu",
  navigation: "Panel menüsü",
  profileEdit: "Profili düzenle",
  logout: "Çıkış yap",
  loading: "Panel yükleniyor…",
  unavailable: "Haftalık döngüler yüklenemedi.",
  profileUnavailable: "Profil durumu yüklenemedi.",
  profileNotConfigured: "Üniversiten için profil ayarları henüz açılmadı.",
  complete: "Profilin tamamlandı.",
  incomplete: "Profilini daha sonra tamamlayabilirsin.",
  retry: "Yeniden dene",
  test: "Yerel test döngüsü",
  unresolved: "Katılım koşulları henüz onaylanmadı.",
  join: "Katıl",
  withdraw: "Katılımı geri çek",
  pending: "Kaydediliyor…",
  refreshing: "Durum güncelleniyor…",
};

export const dropNotices = new Map([
  ["published", "Profilin yayımlandı."],
  ["drop-joined", "Katılımın kaydedildi."],
  ["drop-withdrawn", "Katılımın geri çekildi."],
  ["drop-closed", "Bu döngünün katılım süresi kapalı."],
  ["drop-unresolved", dashboardCopy.unresolved],
  ["drop-error", "Katılım güncellenemedi. Tekrar dene."],
]);
