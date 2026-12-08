import { sha256, uuid } from "../_shared/http.ts";
import { dimensions } from "./dimensions.ts";
import { sanitizeSvg } from "./svg.ts";
export type Logo = {
  id: string;
  event_id: string;
  sponsorship_id: string;
  original_path: string;
  original_mime: string;
  status: string;
  public_path: string | null;
};
export type Raster = {
  data: Uint8Array<ArrayBuffer>;
  width: number;
  height: number;
};
export interface LogoDependencies {
  download(
    path: string,
  ): Promise<{ data: Uint8Array<ArrayBuffer>; mime: string }>;
  rasterize(data: Uint8Array<ArrayBuffer>, mime: string): Promise<Raster>;
  upload(path: string, data: Uint8Array<ArrayBuffer>): Promise<void>;
  save(id: string, metadata: Record<string, unknown>): Promise<void>;
}
export function detectMime(data: Uint8Array): string {
  if (
    data.length >= 8 &&
    [137, 80, 78, 71, 13, 10, 26, 10].every((v, i) => data[i] === v)
  ) return "image/png";
  if (
    data.length >= 3 && data[0] === 255 && data[1] === 216 && data[2] === 255
  ) return "image/jpeg";
  if (
    data.length >= 12 &&
    new TextDecoder().decode(data.slice(0, 4)) === "RIFF" &&
    new TextDecoder().decode(data.slice(8, 12)) === "WEBP"
  ) return "image/webp";
  const text = new TextDecoder("utf-8", { fatal: true }).decode(data);
  if (/^\s*(?:<\?xml\s[^?]*\?>\s*)?<svg[\s>]/.test(text)) {
    return "image/svg+xml";
  }
  throw new Error("unsupported_type");
}
export async function processLogo(
  logo: Logo,
  deps: LogoDependencies,
): Promise<Record<string, unknown>> {
  if (
    ![logo.id, logo.event_id, logo.sponsorship_id].every((id) => uuid.test(id))
  ) throw new Error("invalid_id");
  const prefix = `events/${logo.event_id}/sponsors/${logo.sponsorship_id}/`;
  const filename = logo.original_path.slice(prefix.length);
  if (
    !logo.original_path.startsWith(prefix) ||
    !/^[a-zA-Z0-9._-]+$/.test(filename) || [".", ".."].includes(filename)
  ) throw new Error("invalid_path");
  // Ett redan bearbetat original är immutabelt; publicerade filer skrivs aldrig över.
  if (logo.public_path) {
    return { id: logo.id, public_path: logo.public_path, duplicate: true };
  }
  if (logo.status !== "draft") throw new Error("immutable_logo");
  const source = await deps.download(logo.original_path);
  if (!source.data.length || source.data.length > 10485760) {
    throw new Error("original_size");
  }
  const mime = detectMime(source.data);
  if (
    mime !== source.mime.split(";")[0].trim() || mime !== logo.original_mime
  ) throw new Error("mime_mismatch");
  const hash = await sha256(source.data);
  const input = mime === "image/svg+xml"
    ? new TextEncoder().encode(
      sanitizeSvg(
        new TextDecoder("utf-8", { fatal: true }).decode(source.data),
      ),
    )
    : source.data;
  dimensions(input, mime);
  const raster = await deps.rasterize(input, mime);
  if (
    !Number.isInteger(raster.width) || !Number.isInteger(raster.height) ||
    raster.width < 1 || raster.height < 1 ||
    Math.max(raster.width, raster.height) > 1600 ||
    Math.max(raster.width, raster.height) < 300 ||
    raster.data.length > 1048576 || detectMime(raster.data) !== "image/png"
  ) throw new Error("invalid_raster");
  const publicHash = await sha256(raster.data);
  const path = `${prefix}${logo.id}-${publicHash}.png`;
  await deps.upload(path, raster.data);
  const metadata = {
    original_sha256: hash,
    public_sha256: publicHash,
    public_path: path,
    public_mime: "image/png",
    public_bytes: raster.data.length,
    width: raster.width,
    height: raster.height,
  };
  await deps.save(logo.id, metadata);
  return { id: logo.id, ...metadata };
}
