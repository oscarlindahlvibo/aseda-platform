import { vi } from 'vitest';

type Result = { data: unknown; error: { message: string } | null };
export const rows: Record<string, unknown> = {};
export const queryError = { current: null as Error | null };

function query(table: string) {
  const filters: ((row: Record<string, unknown>) => boolean)[] = [];
  function data() {
    const value = rows[table] ?? [];
    return Array.isArray(value) ? value.filter(row => filters.every(filter => filter(row))) : value;
  }

  const result = () => queryError.current
    ? Promise.reject(queryError.current)
    : Promise.resolve<Result>({ data: data(), error: null });
  const chain = {
    select: vi.fn(() => chain),
    eq: vi.fn((column: string, value: unknown) => {
      filters.push(row => row[column] === value);
      return chain;
    }),
    is: vi.fn((column: string, value: unknown) => {
      filters.push(row => row[column] === value);
      return chain;
    }),
    or: vi.fn((expression: string) => {
      const options = expression.split(',').map(option => option.split('.'));
      filters.push(row => options.some(([column, op, value]) => row[column] === (op === 'is' && value === 'null' ? null : value)));
      return chain;
    }),
    overrideTypes: vi.fn(() => chain),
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
export const pubMock = { from: vi.fn((view: string) => query(`pub.${view}`)) };
export const databaseMock = {
  from: vi.fn(query),
  schema: vi.fn((schema: string) => {
    if (schema !== 'pub') throw new Error(`Oväntat schema: ${schema}`);
    return pubMock;
  }),
  storage: {
    from: vi.fn((bucket: string) => ({
      getPublicUrl: (path: string) => ({ data: { publicUrl: `https://test.invalid/storage/v1/object/public/${bucket}/${path}` } }),
    })),
  },
  rpc: vi.fn(),
};
export const authMock = {
  auth: {
    getSession: vi.fn().mockResolvedValue({ data: { session: null } }),
    onAuthStateChange: vi.fn(() => ({ data: { subscription: { unsubscribe } } })),
    signInWithPassword: vi.fn().mockResolvedValue({ error: null }),
    signUp: vi.fn(),
    signOut: vi.fn().mockResolvedValue({ error: null }),
  },
};
