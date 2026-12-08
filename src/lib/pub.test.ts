import { describe, expect, it } from 'vitest';
import { getCurrentEvent, getNews, getNewsArticle, getSponsors, getTicketProducts, getTruck, getTrucks } from './pub';
import { event, logo, news, sponsor, ticket, truck } from '@/test/pubFixtures';
import { databaseMock, pubMock, queryError, rows } from '@/test/supabaseMock';

describe('Publika vyer', () => {
  it('läser bara det utpekade aktuella eventet', async () => {
    rows['pub.events'] = [{ ...event, id: 'archived', is_current: false }, event];
    expect(await getCurrentEvent()).toEqual(event);
    expect(databaseMock.schema).toHaveBeenCalledExactlyOnceWith('pub');
    expect(databaseMock.from).not.toHaveBeenCalled();
  });

  it('hämtar aktuella och globala nyheter, och slår upp artikeln på id', async () => {
    const global = { ...news, id: 'global', event_id: null };
    rows['pub.news'] = [news, global, { ...news, id: 'other', event_id: 'annat-event' }];
    expect(await getNews(event.id)).toEqual([news, global]);
    expect(await getNews('')).toEqual([global]);
    expect(await getNewsArticle(global.id)).toEqual(global);
    expect(await getNewsArticle('saknas')).toBeNull();
  });

  it('matchar sponsorns publicerade, ljusa logotyp och bygger en publik URL', async () => {
    rows['pub.sponsors'] = [sponsor];
    rows['pub.sponsor_logos'] = [logo, { ...logo, id: 'dark', is_dark: true }];
    expect(await getSponsors(event.id)).toEqual([{
      ...sponsor,
      logo: { ...logo, url: 'https://test.invalid/storage/v1/object/public/sponsor-public/test/logo.webp' },
    }]);
    expect(databaseMock.storage.from).toHaveBeenCalledWith('sponsor-public');
  });

  it('hämtar produkter med kvar-status samt godkända profiler från vyerna', async () => {
    rows['pub.ticket_products'] = [ticket, { ...ticket, event_id: 'annat-event' }];
    rows['pub.trucks'] = [truck];
    expect(await getTicketProducts(event.id)).toEqual([ticket]);
    expect(await getTrucks(event.id)).toEqual([truck]);
    expect(await getTruck(truck.id)).toEqual(truck);
    expect(pubMock.from.mock.calls).toEqual([['ticket_products'], ['trucks'], ['trucks']]);
    expect(databaseMock.from).not.toHaveBeenCalled();
  });

  it('skiljer ett misslyckat anrop från ett tomt svar', async () => {
    expect(await getTicketProducts(event.id)).toEqual([]);
    queryError.current = new Error('Offline');
    await expect(getTicketProducts(event.id)).rejects.toThrow('Offline');
  });
});
