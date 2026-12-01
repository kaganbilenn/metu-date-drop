"use client";

import { useRef, useState, type ChangeEvent } from "react";
import { useRouter } from "next/navigation";
import { profilePhotoLimits } from "@/lib/profile/photo-limits";

async function compress(file: File) {
  if (file.size > profilePhotoLimits.browserBytes) throw Error("Fotoğraf dosyası çok büyük.");
  const image = await createImageBitmap(file);
  try {
    const ratio = Math.min(1, profilePhotoLimits.outputEdge / Math.max(image.width, image.height));
    const canvas = document.createElement("canvas");
    canvas.width = Math.max(1, Math.round(image.width * ratio));
    canvas.height = Math.max(1, Math.round(image.height * ratio));
    const context = canvas.getContext("2d", { alpha: false });
    if (!context) throw Error("Fotoğraf hazırlanamadı.");
    context.fillStyle = "#fff";
    context.fillRect(0, 0, canvas.width, canvas.height);
    context.drawImage(image, 0, 0, canvas.width, canvas.height);
    return await new Promise<Blob>((resolve, reject) => canvas.toBlob(
      (blob) => blob ? resolve(blob) : reject(Error("Fotoğraf hazırlanamadı.")),
      "image/jpeg", profilePhotoLimits.jpegQuality / 100,
    ));
  } finally {
    image.close();
  }
}

export function PhotoUpload({ campus, full }: { campus: string; full: boolean }) {
  const router = useRouter();
  const input = useRef<HTMLInputElement>(null);
  const [busy, setBusy] = useState(false);
  const [notice, setNotice] = useState("");

  async function upload(event: ChangeEvent<HTMLInputElement>) {
    const file = event.target.files?.[0];
    if (!file) return;
    setBusy(true);
    setNotice("");
    try {
      const image = await compress(file);
      const response = await fetch(`/api/profile-photos/${campus}`, { method: "POST", body: image });
      if (!response.ok) {
        setNotice(response.status === 409 ? "Fotoğraf sınırına ulaştın."
          : response.status === 413 || response.status === 415 ? "Bu fotoğraf yüklenemedi. Başka bir JPEG, PNG veya WebP dosyası seç."
          : "Fotoğraf yüklenemedi. Tekrar dene.");
      } else {
        setNotice("Fotoğraf taslağa eklendi.");
        router.refresh();
      }
    } catch {
      setNotice("Fotoğraf hazırlanamadı. Daha küçük bir JPEG, PNG veya WebP dosyası dene.");
    } finally {
      if (input.current) input.current.value = "";
      setBusy(false);
    }
  }

  return (
    <div>
      <input ref={input} type="file" accept="image/jpeg,image/png,image/webp" onChange={upload}
        aria-label="Fotoğraf seç" className="sr-only" tabIndex={-1} disabled={busy || full} />
      <button type="button" className="profile-button" disabled={busy || full} onClick={() => input.current?.click()}>
        {busy ? "Yükleniyor…" : "Fotoğraf ekle"}
      </button>
      {notice && <p role="status" className="mt-2 text-sm text-profile-muted">{notice}</p>}
    </div>
  );
}
