import { render, screen, waitFor } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';
import App from './app';
import { authMock, databaseMock } from '@/test/supabaseMock';

describe('App med lazy-laddade sidor', () => {
  it('laddar en publik sida genom den ordinarie routningen', async () => {
    vi.stubGlobal('scrollTo', vi.fn());
    window.history.replaceState({}, '', '/om');
    render(<App />);
    expect(await screen.findByRole('heading', { level: 1, name: /10 år av lastbilsmagi/i })).toBeTruthy();
    expect(authMock.auth.getSession).not.toHaveBeenCalled();
    expect(databaseMock.from).not.toHaveBeenCalled();
  });

  it('laddar kontoinloggningen utanför den publika layouten', async () => {
    window.history.replaceState({}, '', '/konto/login');
    render(<App />);
    expect(await screen.findByRole('heading', { level: 1, name: 'Mina sidor' })).toBeTruthy();
  });

  it('skickar en utloggad besökare från admin till inloggningen', async () => {
    window.history.replaceState({}, '', '/admin');
    render(<App />);
    expect(await screen.findByRole('heading', { level: 1, name: 'Admin' })).toBeTruthy();
    await waitFor(() => expect(window.location.pathname).toBe('/admin/login'));
  });
});
