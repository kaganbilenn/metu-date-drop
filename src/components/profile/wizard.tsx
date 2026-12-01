import Image from "next/image";
import Link from "next/link";
import { logout } from "@/app/auth-actions";
import { publishProfile, saveOnboardingStep, updateProfilePhoto } from "@/app/profile-actions";
import {
  photoHref, previewStep, profileHref, type OnboardingState, type ProfileRoute,
} from "@/lib/profile/onboarding";
import { readOnboarding, requireStudent } from "@/lib/profile/server";
import { DraftFields } from "./fields";
import { PhotoUpload } from "./upload";

export type WizardSearch = { campus?: string; step?: string; notice?: string };

const notices = new Map([
  ["invalid", "Bu değişiklik kaydedilemedi. Alanları kontrol edip tekrar dene."],
  ["stale", "Taslak veya sorular değişti. Güncel sürümü kontrol edip tekrar dene."],
  ["saved", "Taslağın kaydedildi."],
  ["incomplete", "Profili yayımlamadan önce gerekli alanları tamamla."],
]);

function FormContext({ campus, step, route }: { campus: string; step: string; route: ProfileRoute }) {
  return (
    <>
      <input type="hidden" name="campus" value={campus} />
      <input type="hidden" name="step" value={step} />
      <input type="hidden" name="route" value={route} />
    </>
  );
}

function Revision({ state }: { state: OnboardingState }) {
  return (
    <>
      <input type="hidden" name="version" value={state.id} />
      <input type="hidden" name="revision" value={state.revision} />
    </>
  );
}

function PhotoTile({ campus, id, index }: { campus: string; id: string; index: number }) {
  return (
    <Image unoptimized src={photoHref(campus, id)} alt={`Profil fotoğrafı ${index + 1}`}
      width={320} height={320} className="aspect-square w-full rounded-lg bg-profile-surface object-cover" />
  );
}

function PhotoEditor({ state, campus, step, route }: {
  state: OnboardingState; campus: string; step: string; route: ProfileRoute;
}) {
  return (
    <section className="space-y-4">
      <p className="text-sm text-profile-muted">
        {state.photos.length} / {state.limits.max_photos} fotoğraf · En az {state.limits.min_photos} fotoğraf
      </p>
      <ul className="grid grid-cols-2 gap-3 sm:grid-cols-4">
        {state.photos.map(({ id }, index) => (
          <li key={id} className="min-w-0 space-y-2">
            <PhotoTile campus={campus} id={id} index={index} />
            <form action={updateProfilePhoto} className="flex flex-wrap gap-1">
              <FormContext campus={campus} step={step} route={route} />
              <input type="hidden" name="photo" value={id} />
              <button className="profile-button px-2" name="operation" value="up" disabled={index === 0}
                aria-label={`Fotoğraf ${index + 1} öne al`}>↑</button>
              <button className="profile-button px-2" name="operation" value="down" disabled={index === state.photos.length - 1}
                aria-label={`Fotoğraf ${index + 1} geriye al`}>↓</button>
              <button className="profile-button px-2" name="operation" value="delete">Sil</button>
            </form>
          </li>
        ))}
      </ul>
      <PhotoUpload campus={campus} full={state.photos.length >= state.limits.max_photos} />
      <p className="text-xs text-profile-muted">Yeni fotoğraflar ve sıralama profili yayımlayana kadar taslakta kalır. Silme hemen uygulanır.</p>
    </section>
  );
}

function ProfilePreview({ campus, state }: { campus: string; state: OnboardingState }) {
  const preview = state.progress.preview;
  const education = [preview.department, preview.academic_year].filter(Boolean).join(" · ");
  return (
    <div className="mt-5 space-y-4 rounded-profile border border-profile-border bg-profile-surface p-4 sm:p-5">
      {preview.show_photos && state.photos.length > 0 && (
        <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
          {state.photos.map(({ id }, index) => <PhotoTile key={id} campus={campus} id={id} index={index} />)}
        </div>
      )}
      <div>
        <h2 className="text-xl font-semibold">{preview.display_name || "Görünen ad eklenmedi"}</h2>
        {education && <p className="mt-1 text-sm text-profile-muted">{education}</p>}
      </div>
      {preview.bio && <p className="whitespace-pre-wrap break-words text-sm leading-6">{preview.bio}</p>}
      {!!preview.interest_labels?.length && (
        <ul className="flex flex-wrap gap-2">
          {preview.interest_labels.map((interest, index) => (
            <li key={index} className="rounded-full border border-profile-border bg-white px-3 py-1.5 text-sm">{interest}</li>
          ))}
        </ul>
      )}
    </div>
  );
}

export async function ProfileWizard({ route, search }: { route: ProfileRoute; search: WizardSearch }) {
  const { client, campus } = await requireStudent(typeof search.campus === "string" ? search.campus : undefined);
  const state = await readOnboarding(client, campus);
  const steps = state?.progress.visible ?? [];
  const current = search.step === previewStep || steps.includes(search.step ?? "") ? search.step : steps[0];
  const index = current === previewStep ? steps.length : steps.indexOf(current ?? "");
  const step = state?.steps.find(({ id }) => id === current);
  const questions = step?.questions.filter(({ enabled }) => enabled !== false) ?? [];
  const fields = questions.filter(({ type }) => type !== "photos");
  const alert = notices.get(search.notice ?? "");
  const title = route === "/profile" ? "Profilini düzenle" : "Profilini oluştur";

  return (
    <main className="min-h-dvh bg-profile-surface px-4 py-6 text-stone-950 sm:py-10">
      <div className="mx-auto max-w-2xl space-y-4">
        <header className="flex flex-wrap items-center justify-between gap-3">
          <Link href={profileHref("/dashboard", campus)} className="profile-button">Kontrol paneli</Link>
          <form action={logout} id="sign-out"><button className="profile-button">Çıkış yap</button></form>
        </header>
        <section className="profile-panel">
          <h1 className="text-2xl font-semibold tracking-tight sm:text-3xl">{title}</h1>
          {!state ? (
            <p className="mt-3 text-profile-muted">Üniversiten için profil ayarları henüz açılmadı.</p>
          ) : (
            <>
              <div className="my-5 space-y-2">
                <div className="flex justify-between gap-2 text-sm text-profile-muted">
                  <span>Adım {index + 1} / {steps.length + 1}</span>
                  <span>{state.progress.completed} / {state.progress.total} gerekli alan</span>
                </div>
                <progress aria-label="Profil tamamlama durumu" value={state.progress.completed} max={state.progress.total}
                  className="block h-2 w-full accent-profile-accent" />
                <nav aria-label="Profil adımları" className="mt-3 flex flex-wrap gap-2 text-sm">
                  {[...steps, previewStep].map((id) => (
                    <Link key={id} href={profileHref(route, campus, id)}
                      aria-current={id === current ? "step" : undefined}
                      className="rounded-lg border border-profile-border px-2.5 py-2 aria-[current=step]:border-profile-accent aria-[current=step]:font-semibold">
                      {id === previewStep ? "Önizleme" : state.steps.find((entry) => entry.id === id)?.title}
                    </Link>
                  ))}
                </nav>
              </div>
              {alert && <p role="status" className="my-4 rounded-lg bg-profile-surface p-3 text-sm">{alert}</p>}
              {current === previewStep ? (
                <>
                  <p className="text-sm text-profile-muted">Profilini yayımlamadan önce, erişim izni olan eşleşmelerin göreceği alanları incele.</p>
                  <ProfilePreview campus={campus} state={state} />
                  {(!state.progress.complete || state.progress.invalid.length > 0) && (
                    <p className="mt-4 text-sm text-profile-muted">
                      Gerekli alanları tamamla ve eski seçimleri güncelle. Taslağınla kontrol paneline gidebilirsin.
                    </p>
                  )}
                  <form action={publishProfile} id="publish-profile" className="mt-5">
                    <FormContext campus={campus} step={previewStep} route={route} />
                    <Revision state={state} />
                    <button className="profile-button profile-primary" disabled={!state.progress.complete || state.progress.invalid.length > 0}>
                      Profili yayımla
                    </button>
                  </form>
                </>
              ) : step && (
                <>
                  <h2 className="mb-4 text-lg font-semibold">{step.title}</h2>
                  {questions.some(({ type }) => type === "photos") && (
                    <PhotoEditor state={state} campus={campus} step={step.id} route={route} />
                  )}
                  {fields.some(({ id }) => state.progress.invalid.includes(id)) && (
                    <p className="mt-4 text-sm text-profile-muted">Önceki seçimlerinden bazıları güncellenmeli.</p>
                  )}
                  <form action={saveOnboardingStep} id="profile-step" className="mt-5 space-y-4">
                    <FormContext campus={campus} step={step.id} route={route} />
                    <Revision state={state} />
                    <DraftFields key={`${state.id}:${state.revision}:${step.id}`} questions={fields} answers={state.answers} limits={state.limits} />
                    <div className="flex flex-wrap gap-2">
                      <button className="profile-button profile-primary" name="intent" value="next">Kaydet ve devam et</button>
                      {!!fields.length && <button className="profile-button" name="intent" value="stay">Taslağı kaydet</button>}
                    </div>
                  </form>
                </>
              )}
              <div className="mt-5 flex flex-wrap gap-3 border-t border-profile-border pt-4 text-sm">
                {index > 0 && <Link className="profile-button" href={profileHref(route, campus, steps[index - 1])}>Geri</Link>}
                {current !== previewStep && (
                  <Link className="profile-button" href={profileHref(route, campus, steps[index + 1] ?? previewStep)}>
                    Şimdilik atla
                  </Link>
                )}
                <Link className="profile-button" href={profileHref("/dashboard", campus)}>Daha sonra tamamla</Link>
              </div>
            </>
          )}
        </section>
      </div>
    </main>
  );
}
