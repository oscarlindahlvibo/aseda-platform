// Avvisa dekompressionsbomber före avkodning. Ogiltiga headers får aldrig nå WASM.
export function dimensions(
  data: Uint8Array<ArrayBuffer>,
  mime: string,
): { width: number; height: number } {
  const view = new DataView(data.buffer, data.byteOffset, data.byteLength);
  let width = 0, height = 0;
  if (mime === "image/png" && data.length >= 24) {
    if (new TextDecoder().decode(data.slice(12, 16)) !== "IHDR") {
      throw new Error("invalid_png");
    }
    width = view.getUint32(16);
    height = view.getUint32(20);
  } else if (mime === "image/jpeg") {
    let offset = 2;
    while (offset + 4 <= data.length) {
      if (data[offset++] !== 0xff) throw new Error("invalid_jpeg");
      while (data[offset] === 0xff) offset++;
      const marker = data[offset++];
      if (marker === 0xd9 || marker === 0xda) break;
      if (marker === 0x01 || (marker >= 0xd0 && marker <= 0xd7)) continue;
      if (offset + 2 > data.length) break;
      const length = view.getUint16(offset);
      if (length < 2 || offset + length > data.length) {
        throw new Error("invalid_jpeg");
      }
      if (
        [
          0xc0,
          0xc1,
          0xc2,
          0xc3,
          0xc5,
          0xc6,
          0xc7,
          0xc9,
          0xca,
          0xcb,
          0xcd,
          0xce,
          0xcf,
        ].includes(marker) && length >= 8
      ) {
        height = view.getUint16(offset + 3);
        width = view.getUint16(offset + 5);
        break;
      }
      offset += length;
    }
  } else if (mime === "image/webp" && data.length >= 30) {
    const chunk = new TextDecoder().decode(data.slice(12, 16));
    if (chunk === "VP8X") {
      if ((data[20] & 2) !== 0) throw new Error("animated_image");
      width = 1 + data[24] + (data[25] << 8) + (data[26] << 16);
      height = 1 + data[27] + (data[28] << 8) + (data[29] << 16);
    } else if (
      chunk === "VP8 " && data[23] === 0x9d && data[24] === 1 &&
      data[25] === 0x2a
    ) {
      width = view.getUint16(26, true) & 0x3fff;
      height = view.getUint16(28, true) & 0x3fff;
    } else if (chunk === "VP8L" && data[20] === 0x2f) {
      const bits = view.getUint32(21, true);
      width = 1 + (bits & 0x3fff);
      height = 1 + ((bits >>> 14) & 0x3fff);
    }
  } else if (mime === "image/svg+xml") {
    const root = new TextDecoder().decode(data).match(/^<svg\s[^>]*>/)?.[0];
    const w = root?.match(/\bwidth="([\d.]+)(?:px)?"/);
    const h = root?.match(/\bheight="([\d.]+)(?:px)?"/);
    if (w && h) {
      width = Number(w[1]);
      height = Number(h[1]);
    } else {
      const box = root?.match(
        /\bviewBox="\s*[-\d.]+[ ,]+[-\d.]+[ ,]+([\d.]+)[ ,]+([\d.]+)\s*"/,
      );
      if (box) {
        width = Number(box[1]);
        height = Number(box[2]);
      }
    }
  }
  if (
    !Number.isFinite(width) || !Number.isFinite(height) || width < 1 ||
    height < 1 || width > 16000 || height > 16000 || width * height > 16_000_000
  ) throw new Error("pixel_limit");
  return { width, height };
}
