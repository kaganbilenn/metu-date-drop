import sharp from "sharp";
import { profilePhotoLimits } from "./photo-limits";

export class PhotoInputError extends Error {
  constructor(readonly status: 413 | 415) {
    super("Invalid photo");
  }
}

export async function sanitizePhoto(request: Request) {
  const { uploadBytes, outputEdge, inputEdge, inputPixels, jpegQuality } = profilePhotoLimits;
  if (Number(request.headers.get("content-length")) > uploadBytes) {
    throw new PhotoInputError(413);
  }
  if (!request.body) {
    throw new PhotoInputError(415);
  }

  const reader = request.body.getReader();
  const chunks: Uint8Array[] = [];
  let length = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      length += value.byteLength;
      if (length > uploadBytes) {
        await reader.cancel().catch(() => {});
        throw new PhotoInputError(413);
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }

  const input = Buffer.concat(chunks, length);
  // Refuse other formats before passing user bytes to a decoder.
  const jpeg = input[0] === 0xff && input[1] === 0xd8 && input[2] === 0xff;
  const png = input.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]));
  const webp = input.toString("ascii", 0, 4) === "RIFF" && input.toString("ascii", 8, 12) === "WEBP";
  if (!jpeg && !png && !webp) throw new PhotoInputError(415);

  try {
    const image = sharp(input, { limitInputPixels: inputPixels, failOn: "warning" });
    const { width, height, pages, format } = await image.metadata();
    if (!width || !height || width > inputEdge || height > inputEdge
      || (pages ?? 1) !== 1 || !["jpeg", "png", "webp"].includes(format ?? "")) {
      throw new PhotoInputError(415);
    }
    const output = await image.autoOrient().resize({ width: outputEdge, height: outputEdge,
      fit: "inside", withoutEnlargement: true }).flatten({ background: "#ffffff" })
      .jpeg({ quality: jpegQuality }).timeout({ seconds: 5 }).toBuffer();
    if (output.byteLength > uploadBytes) throw new PhotoInputError(413);
    return output;
  } catch (error) {
    if (error instanceof PhotoInputError) throw error;
    throw new PhotoInputError(415);
  }
}
