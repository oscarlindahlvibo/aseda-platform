import { afterEach, beforeEach, vi } from 'vitest';
import { cleanup } from '@testing-library/react';
import { rows, queryError } from './supabaseMock';

vi.mock('@/lib/supabase', async () => {
  const { databaseMock, authMock } = await import('./supabaseMock');
  return { supabase: databaseMock, supabaseAuth: authMock };
});

beforeEach(() => {
  vi.stubEnv('VITE_SUPABASE_URL', 'https://test.invalid');
  vi.stubEnv('VITE_SUPABASE_ANON_KEY', 'test-anon-key');
  for (const table of Object.keys(rows)) delete rows[table];
  queryError.current = null;
  // Alla oväntade nätverksanrop ska få testet att misslyckas.
  vi.stubGlobal('fetch', vi.fn(() => { throw new Error('Nätverksanrop är inte tillåtna i tester'); }));
});

afterEach(() => {
  cleanup();
  vi.useRealTimers();
  vi.unstubAllEnvs();
  vi.unstubAllGlobals();
});
