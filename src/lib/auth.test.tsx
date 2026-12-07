import { act, renderHook, waitFor } from '@testing-library/react';
import { describe, expect, it } from 'vitest';
import { AuthProvider, explainAuthError, useAuth } from './auth';
import { authMock, unsubscribe } from '@/test/supabaseMock';

describe('auth – rena delar', () => {
  it.each(['Invalid schema: truckmeet', 'INVALID SCHEMA truckmeet'])('förklarar schemafelet %s', message => {
    expect(explainAuthError(message)).toBe('Supabase API exponerar inte schemat truckmeet ännu. Lägg till truckmeet i PGRST_DB_SCHEMAS och starta om Supabase.');
  });

  it.each(['Invalid login credentials', 'Invalid schema: other', ''])('bevarar övriga fel: %s', message => {
    expect(explainAuthError(message)).toBe(message);
  });

  it('kräver att useAuth används i en provider', () => {
    expect(() => renderHook(() => useAuth())).toThrow('useAuth must be used within AuthProvider');
  });
});

describe('AuthProvider', () => {
  it('avslutar laddning utan session och städar prenumerationen', async () => {
    const { result, unmount } = renderHook(() => useAuth(), { wrapper: AuthProvider });
    await waitFor(() => expect(result.current.loading).toBe(false));
    expect(result.current.user).toBeNull();
    expect(result.current.isAdmin).toBe(false);
    expect(result.current.adminLoading).toBe(false);
    unmount();
    expect(unsubscribe).toHaveBeenCalledOnce();
  });

  it('vidarebefordrar inloggning och returnerar begripligt fel', async () => {
    authMock.auth.signInWithPassword.mockResolvedValueOnce({ error: { message: 'Invalid schema: truckmeet' } });
    const { result } = renderHook(() => useAuth(), { wrapper: AuthProvider });
    await waitFor(() => expect(result.current.loading).toBe(false));
    let error: string | null = null;
    await act(async () => { ({ error } = await result.current.signIn('test@example.se', 'testlösenord')); });
    expect(authMock.auth.signInWithPassword).toHaveBeenCalledWith({ email: 'test@example.se', password: 'testlösenord' });
    expect(error).toBe(explainAuthError('Invalid schema: truckmeet'));
  });
});
