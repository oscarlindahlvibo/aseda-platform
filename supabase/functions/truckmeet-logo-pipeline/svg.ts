// En konservativ SVG-delmängd. Vi rekonstruerar XML, skickar aldrig rå SVG till renderaren.
// DTD, entiteter, CSS, animation, bilder, use och alla okända element/attribut avvisas eller tas bort.
const tags = new Set([
  "svg",
  "g",
  "path",
  "rect",
  "circle",
  "ellipse",
  "line",
  "polyline",
  "polygon",
  "defs",
  "linearGradient",
  "radialGradient",
  "stop",
  "clipPath",
  "title",
  "desc",
]);
const attrs = new Set([
  "viewBox",
  "width",
  "height",
  "x",
  "y",
  "x1",
  "x2",
  "y1",
  "y2",
  "cx",
  "cy",
  "r",
  "rx",
  "ry",
  "d",
  "points",
  "fill",
  "stroke",
  "stroke-width",
  "stroke-linecap",
  "stroke-linejoin",
  "fill-rule",
  "clip-rule",
  "opacity",
  "fill-opacity",
  "stroke-opacity",
  "transform",
  "gradientTransform",
  "gradientUnits",
  "offset",
  "stop-color",
  "stop-opacity",
  "id",
  "clip-path",
]);
export function sanitizeSvg(source: string): string {
  if (
    source.length > 10 * 1024 * 1024 || /<!|&/.test(source) ||
    source.includes("\0")
  ) {
    throw new Error("unsafe_svg");
  }
  source = source.replace(/^\s*<\?xml\s[^?]*\?>/, "");
  const tokens = source.match(/<[^>]*>|[^<]+/g) ?? [];
  if (tokens.join("") !== source) throw new Error("invalid_svg");
  const stack: { name: string; keep: boolean }[] = [];
  const output: string[] = [];
  let root = false;
  for (const token of tokens) {
    if (!token.startsWith("<")) {
      if (token.includes(">")) throw new Error("invalid_svg");
      if (!stack.length && token.trim()) throw new Error("invalid_svg");
      if (
        stack.at(-1)?.keep && ["title", "desc"].includes(stack.at(-1)!.name)
      ) output.push(token);
      continue;
    }
    const close = token.match(/^<\/([a-zA-Z][\w:-]*)\s*>$/);
    if (close) {
      const top = stack.pop();
      if (top?.name !== close[1]) throw new Error("invalid_svg");
      if (top.keep) output.push(`</${top.name}>`);
      continue;
    }
    const open = token.match(/^<([a-zA-Z][\w:-]*)([\s\S]*?)(\/?)>$/);
    if (!open || stack.length > 64) throw new Error("invalid_svg");
    const [, name, raw, self] = open;
    if (!stack.length) {
      if (root || name !== "svg" || self) throw new Error("invalid_svg");
      root = true;
    }
    const keep = tags.has(name) && (stack.length === 0 || stack.at(-1)!.keep);
    let rest = raw;
    const safe: string[] = [];
    const seen = new Set<string>();
    while (rest.trim()) {
      const attr = rest.match(
        /^\s+([a-zA-Z_:][\w:.-]*)\s*=\s*(["'])([^"'<>]*)\2/,
      );
      if (!attr || seen.has(attr[1])) throw new Error("invalid_svg_attribute");
      const [, key, , value] = attr;
      seen.add(key);
      rest = rest.slice(attr[0].length);
      if (!attrs.has(key)) continue;
      if (/url\s*\(/i.test(value) && !/^url\(#[A-Za-z][\w-]*\)$/.test(value)) {
        continue;
      }
      if (
        /[\\:]/.test(value) || /(?:https?|data|javascript)\s*:/i.test(value)
      ) continue;
      if (key === "id" && !/^[A-Za-z][\w-]*$/.test(value)) continue;
      safe.push(`${key}="${value}"`);
    }
    if (name === "svg" && keep) safe.push('xmlns="http://www.w3.org/2000/svg"');
    if (keep) {
      output.push(
        `<${name}${safe.length ? " " + safe.join(" ") : ""}${self ? "/" : ""}>`,
      );
    }
    if (!self) stack.push({ name, keep });
  }
  if (!root || stack.length) throw new Error("invalid_svg");
  return output.join("");
}
