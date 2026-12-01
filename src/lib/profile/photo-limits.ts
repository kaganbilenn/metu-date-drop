export const profilePhotoLimits = {
  browserBytes: 12 * 1024 * 1024,
  uploadBytes: 3 * 1024 * 1024,
  inputEdge: 6000,
  inputPixels: 16_000_000,
  outputEdge: 1600,
  jpegQuality: 82,
} as const;

export const photoBucket = "profile-photos";
export const uuidPattern = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
