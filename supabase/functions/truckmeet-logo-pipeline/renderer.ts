// WASM distribueras med funktionen; ingen hämtning av kod, typsnitt eller bilder vid körning.
// Den statiska npm-importen måste ingå i deployens låsta beroendegraf.
import type { Raster } from "./pipeline.ts";
interface MagickImage {
  width: number;
  height: number;
  resize(width: number, height: number): void;
  strip(): void;
  write(format: string, callback: (data: Uint8Array) => void): void;
}
interface MagickModule {
  initializeImageMagick(data: Uint8Array): Promise<void>;
  ImageMagick: {
    read(data: Uint8Array, callback: (image: MagickImage) => void): void;
  };
  MagickFormat: { Png: string };
}
export async function createRenderer(
  wasm: Uint8Array,
): Promise<(data: Uint8Array<ArrayBuffer>, mime: string) => Promise<Raster>> {
  const magick = await import(
    // deno-lint-ignore no-import-prefix -- exakt låst WASM-version för separat deploy.
    "npm:@imagemagick/magick-wasm@0.0.35"
  ) as unknown as MagickModule;
  await magick.initializeImageMagick(wasm);
  return (data, _mime) => {
    let result: Raster | undefined;
    magick.ImageMagick.read(data, (image) => {
      // Gräns före resize; WASM-processen måste dessutom ha en hård minnes/CPU-gräns.
      if (
        image.width < 1 || image.height < 1 ||
        image.width * image.height > 16_000_000
      ) throw new Error("pixel_limit");
      const scale = Math.min(1, 1600 / Math.max(image.width, image.height));
      if (scale < 1) {
        image.resize(
          Math.max(1, Math.round(image.width * scale)),
          Math.max(1, Math.round(image.height * scale)),
        );
      }
      image.strip();
      image.write(magick.MagickFormat.Png, (output) => {
        result = {
          data: new Uint8Array(output),
          width: image.width,
          height: image.height,
        };
      });
    });
    if (!result) throw new Error("decode_failed");
    return Promise.resolve(result);
  };
}
