import { vi } from 'vitest';

type Result = { data: unknown; error: { message: string } | null };
export const rows: Record<string, unknown> = {};
export const queryError = { current: null as Error | null };

function query(table: string) {
  const result = () => queryError.current
    ? Promise.reject(queryError.current)
    : Promise.resolve<Result>({ data: rows[table] ?? [], error: null });
  const chain = {
    select: vi.fn(() => chain),
    eq: vi.fn(() => chain),
    order: vi.fn(() => chain),
    limit: vi.fn(() => chain),
    maybeSingle: vi.fn(() => result().then(value => ({
      ...value,
      data: Array.isArray(value.data) ? value.data[0] ?? null : value.data,
    }))),
    then: (resolve: (value: Result) => unknown, reject?: (reason: unknown) => unknown) => result().then(resolve, reject),
  };
  return chain;
}

export const unsubscribe = vi.fn();
export const databaseMock = { from: vi.fn(query), rpc: vi.fn() };
export const authMock = {
  auth: {
    getSession: vi.fn().mockResolvedValue({ data: { session: null } }),
    onAuthStateChange: vi.fn(() => ({ data: { subscription: { unsubscribe } } })),
    signInWithPassword: vi.fn().mockResolvedValue({ error: null }),
    signUp: vi.fn(),
    signOut: vi.fn().mockResolvedValue({ error: null }),
  },
};
