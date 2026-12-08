import { assert, equal, rejects } from "../_shared/test.ts";
import { type Logo, type LogoDependencies, processLogo } from "./pipeline.ts";
import { sanitizeSvg } from "./svg.ts";
Deno.test("SVG: script, foreignObject, handlers, CSS och externa referenser tas bort", () => {
  const safe = sanitizeSvg(
    `<svg width="800" height="800" onload="evil()"><script>evil()</script><foreignObject><p>html</p></foreignObject><image href="https://evil.invalid"/><use href="#x"/><path id="shape" d="M0 0 L1 1" fill="url(https://evil.invalid)" style="x"/><rect fill="url(#shape)"/></svg>`,
  );
  assert(
    !/script|foreignObject|https:|onload|style|href|<use|<image/.test(safe),
  );
  assert(safe.includes('fill="url(#shape)"'));
  assert(safe.includes('d="M0 0 L1 1"'));
});
Deno.test("SVG: DTD, entiteter, trasig XML, dubbla attribut och flera rötter avvisas", async () => {
  for (
    const source of [
      "<!DOCTYPE svg><svg></svg>",
      '<svg><path fill="&#106;avascript:foo"/></svg>',
      "<svg><g></svg>",
      '<svg width="1" width="2"></svg>',
      "<svg></svg><svg></svg>",
      "<svg><?evil?></svg>",
    ]
  ) await rejects(() => sanitizeSvg(source));
});
const svg = new TextEncoder().encode(
  '<svg width="800" height="800"><rect width="50" height="50"/></svg>',
);
const png = new Uint8Array([137, 80, 78, 71, 13, 10, 26, 10, 1]);
const logo: Logo = {
  id: "00000000-0000-0000-0000-000000000001",
  event_id: "00000000-0000-0000-0000-000000000002",
  sponsorship_id: "00000000-0000-0000-0000-000000000003",
  original_path:
    "events/00000000-0000-0000-0000-000000000002/sponsors/00000000-0000-0000-0000-000000000003/logo.svg",
  original_mime: "image/svg+xml",
  status: "draft",
  public_path: null,
};
function deps(overrides: Partial<LogoDependencies> = {}): LogoDependencies {
  return {
    download: () => Promise.resolve({ data: svg, mime: "image/svg+xml" }),
    rasterize: () => Promise.resolve({ data: png, width: 800, height: 800 }),
    upload: () => Promise.resolve(),
    save: () => Promise.resolve(),
    ...overrides,
  };
}
Deno.test("Logotyp: hashad PNG, metadata efter upload, ingen automatisk publicering", async () => {
  const calls: string[] = [];
  const metadata = await processLogo(
    logo,
    deps({
      upload: (path) => {
        calls.push(path);
        return Promise.resolve();
      },
      save: (_id, data) => {
        calls.push("save");
        assert(!("status" in data));
        return Promise.resolve();
      },
    }),
  );
  assert(/-[a-f0-9]{64}\.png$/.test(String(metadata.public_path)));
  equal(calls[1], "save");
  assert(typeof metadata.original_sha256 === "string");
});
Deno.test("Logotyp: typ/storlek/pixlar/sökväg och publicerad version skyddas", async () => {
  await rejects(() =>
    processLogo({
      ...logo,
      original_path: logo.original_path + "/../other.svg",
    }, deps())
  );
  await rejects(() => processLogo({ ...logo, status: "published" }, deps()));
  await rejects(() =>
    processLogo(
      logo,
      deps({
        download: () => Promise.resolve({ data: svg, mime: "image/png" }),
      }),
    )
  );
  await rejects(() =>
    processLogo(
      logo,
      deps({
        download: () =>
          Promise.resolve({
            data: new Uint8Array(10485761),
            mime: "image/svg+xml",
          }),
      }),
    )
  );
  await rejects(() =>
    processLogo(
      logo,
      deps({
        rasterize: () =>
          Promise.resolve({ data: png, width: 2000, height: 800 }),
      }),
    )
  );
  let saves = 0;
  await rejects(() =>
    processLogo(
      logo,
      deps({
        upload: () => {
          throw new Error("storage");
        },
        save: () => {
          saves++;
          return Promise.resolve();
        },
      }),
    )
  );
  equal(saves, 0);
  equal(
    (await processLogo(
      { ...logo, public_path: "existing" },
      deps({
        download: () => {
          throw new Error("unexpected");
        },
      }),
    )).duplicate,
    true,
  );
});

import { dimensions } from "./dimensions.ts";
Deno.test("Bildgränser: PNG- och SVG-bomber stoppas före avkodning", async () => {
  const header = new Uint8Array(24);
  header.set([137, 80, 78, 71, 13, 10, 26, 10]);
  header.set(new TextEncoder().encode("IHDR"), 12);
  const view = new DataView(header.buffer);
  view.setUint32(16, 100000);
  view.setUint32(20, 100000);
  await rejects(() => dimensions(header, "image/png"));
  await rejects(() =>
    dimensions(
      new TextEncoder().encode('<svg width="999999" height="999999"></svg>'),
      "image/svg+xml",
    )
  );
  equal(
    dimensions(
      new TextEncoder().encode('<svg viewBox="0 0 800 600"></svg>'),
      "image/svg+xml",
    ),
    { width: 800, height: 600 },
  );
});
