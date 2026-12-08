// Återanvänd grundagentens Auth/Storage-stubbar och pgTAP-runner oförändrade.
// Endast testsökvägen byts till edge-sviten; inga databasanslutningar används.
import { readFile } from "node:fs/promises";
const original = new URL("../../tests/run-pglite.mjs", import.meta.url);
let source = await readFile(original, "utf8");
source = source.replace(
  "new URL('../migrations/', import.meta.url)",
  `new URL(${
    JSON.stringify(new URL("../../migrations/", import.meta.url).href)
  })`,
)
  .replace(
    "new URL('./database/', import.meta.url)",
    `new URL(${JSON.stringify(new URL("./", import.meta.url).href)})`,
  );
await import(
  `data:text/javascript;base64,${Buffer.from(source).toString("base64")}`
);
