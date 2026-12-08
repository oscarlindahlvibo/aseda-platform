import { isDeepStrictEqual } from "node:util";
export function assert(
  value: unknown,
  message = "Kontrollen misslyckades",
): asserts value {
  if (!value) throw new Error(message);
}
export function equal(actual: unknown, expected: unknown) {
  if (!isDeepStrictEqual(actual, expected)) {
    throw new Error(
      `Fick ${JSON.stringify(actual)}, väntade ${JSON.stringify(expected)}`,
    );
  }
}
export async function rejects(action: () => unknown | Promise<unknown>) {
  try {
    await action();
  } catch {
    return;
  }
  throw new Error("Förväntade ett fel");
}
