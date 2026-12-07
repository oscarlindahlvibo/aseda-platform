import { renderHook, waitFor } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';
import { groupSponsorsByTier, useSponsors } from './useSponsors';
import type { Sponsor, SponsorTier } from '@/types';
import { databaseMock, queryError, rows } from '@/test/supabaseMock';

function sponsor(id: string, tier: SponsorTier): Sponsor {
  return { id, tier, name: id, description: '', logo_url: '', website_url: '', display_order: 0,
    is_active: true, created_at: '', updated_at: '' };
}

describe('groupSponsorsByTier', () => {
  it('ger en tom grupp för varje nivå utan sponsorer', () => {
    expect(groupSponsorsByTier([])).toEqual({ main: [], platinum: [], gold: [], silver: [], bronze: [] });
  });

  it('grupperar alla fem nivåer, behåller ordningen och ändrar inte indata', () => {
    const sponsors = [sponsor('g1', 'gold'), sponsor('m', 'main'), sponsor('b', 'bronze'),
      sponsor('p', 'platinum'), sponsor('s', 'silver'), sponsor('g2', 'gold')];
    const original = structuredClone(sponsors);
    const groups = groupSponsorsByTier(sponsors);
    expect(groups).toEqual({ main: [sponsors[1]], platinum: [sponsors[3]], gold: [sponsors[0], sponsors[5]],
      silver: [sponsors[4]], bronze: [sponsors[2]] });
    expect(sponsors).toEqual(original);
  });
});

describe('useSponsors', () => {
  it('hämtar aktiva sponsorer och lämnar laddningsläget', async () => {
    rows.sponsors = [sponsor('partner', 'gold')];
    const { result } = renderHook(() => useSponsors());
    expect(result.current.loading).toBe(true);
    await waitFor(() => expect(result.current.loading).toBe(false));
    expect(result.current.sponsors).toEqual(rows.sponsors);
    const query = databaseMock.from.mock.results[0].value;
    expect(query.eq).toHaveBeenCalledWith('is_active', true);
    expect(query.order.mock.calls).toEqual([['tier', { ascending: true }], ['display_order', { ascending: true }]]);
  });

  it.each(['tomt svar', 'nätverksfel', 'saknad konfiguration'])('använder importerade sponsorer vid %s', async mode => {
    if (mode === 'nätverksfel') queryError.current = new Error('Offline');
    if (mode === 'saknad konfiguration') vi.stubEnv('VITE_SUPABASE_URL', '');
    const { result } = renderHook(() => useSponsors());
    await waitFor(() => expect(result.current.loading).toBe(false));
    expect(result.current.sponsors.length).toBeGreaterThan(0);
    expect(result.current.sponsors.every(s => s.id.startsWith('legacy-'))).toBe(true);
    if (mode === 'saknad konfiguration') expect(databaseMock.from).not.toHaveBeenCalled();
  });
});
