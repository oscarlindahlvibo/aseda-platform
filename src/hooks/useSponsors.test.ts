import { renderHook, waitFor } from '@testing-library/react';
import { describe, expect, it, vi } from 'vitest';
import { groupSponsorsByTier, useSponsors } from './useSponsors';
import { event, sponsor } from '@/test/pubFixtures';
import { databaseMock, pubMock, queryError, rows } from '@/test/supabaseMock';

describe('groupSponsorsByTier', () => {
  it('grupperar även egna nivåer och sponsorer utan nivå', () => {
    const first = { ...sponsor, logo: null };
    const second = { ...first, id: '2', tier_slug: null, tier_name: null };
    const third = { ...first, id: '3' };

    expect(groupSponsorsByTier([first, second, third])).toEqual([
      { name: 'Lokala partners', sponsors: [first, third] },
      { name: 'Övriga sponsorer', sponsors: [second] },
    ]);
  });
});

describe('useSponsors', () => {
  it('visar tomt när källan inte har publicerade sponsorer', async () => {
    rows['pub.events'] = [event];
    rows.sponsors = [sponsor];
    const { result } = renderHook(useSponsors);
    await waitFor(() => expect(result.current.loading).toBe(false));
    expect(result.current).toMatchObject({ sponsors: [], error: false });
    expect(pubMock.from).toHaveBeenCalledWith('sponsors');
    expect(databaseMock.from).not.toHaveBeenCalled();
  });

  it('skiljer ett databasfel från en tom lista', async () => {
    queryError.current = new Error('Offline');
    const { result } = renderHook(useSponsors);
    await waitFor(() => expect(result.current.error).toBe(true));
    expect(result.current.sponsors).toEqual([]);
  });

  it('gör ingen läsning utan Supabase-konfiguration', async () => {
    vi.stubEnv('VITE_SUPABASE_URL', '');
    const { result } = renderHook(useSponsors);
    await waitFor(() => expect(result.current.loading).toBe(false));
    expect(result.current.sponsors).toEqual([]);
    expect(databaseMock.schema).not.toHaveBeenCalled();
  });
});
