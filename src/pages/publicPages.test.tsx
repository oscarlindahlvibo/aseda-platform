import type { ComponentType } from 'react';
import { act, fireEvent, render, screen } from '@testing-library/react';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import { describe, expect, it, vi } from 'vitest';
import { AuthProvider } from '@/lib/auth';
import { databaseMock, pubMock, queryError, rows } from '@/test/supabaseMock';
import { event, logo, news, sponsor, ticket, truck } from '@/test/pubFixtures';

const modules = import.meta.glob<{ default: ComponentType }>('./*Page.tsx');

const pages = [
  ['HomePage', '/', 'ÅSEDA TRUCKMEET'],
  ['AboutPage', '/om', '10 år av'],
  ['ArtistsPage', '/artister', 'Artister på'],
  ['SponsorsPage', '/sponsorer', 'Tack till våra'],
  ['ShopPage', '/biljetter', 'biljetter'],
  ['RulesPage', '/regler', 'Regler &'],
  ['ContactPage', '/kontakt', 'Hör av'],
  ['VisitInfoPage', '/besok', 'Allt du behöver'],
  ['ProgramPage', '/program', 'Hela'],
  ['NewsPage', '/nyheter', 'Senaste'],
  ['NewsArticlePage', '/nyheter/:id', 'Testnyhet'],
  ['FaqPage', '/faq', 'Vanliga'],
  ['GalleryPage', '/galleri', 'Bilder från'],
  ['TrucksPage', '/lastbilar', 'Anmälda'],
  ['TruckProfilePage', '/lastbilar/:id', 'Testlastbil'],
  ['MapPage', '/karta', 'Hitta på'],
  ['AccountPage', '/konto', 'Du måste logga in'],
  ['AccountLoginPage', '/konto/login', 'Mina sidor'],
  ['ComingSoonPage', '/', 'Åseda Truckmeet'],
  ['LoginPage', '/admin/login', 'Admin'],
  ['AdminSetupPage', '/admin/setup', 'Första admin'],
] as const;

describe('Publika sidor med mockad Supabase', () => {
  it.each(pages)('%s renderar utan att krascha', async (name, path, text) => {
    rows['pub.events'] = [event];
    rows['pub.news'] = [news];
    rows['pub.trucks'] = [truck];
    const { default: Page } = await modules[`./${name}.tsx`]();
    // Vänta även på effekternas uppdateringar, inte bara den första laddningsvyn.
    await act(async () => {
      render(
        <AuthProvider>
          <MemoryRouter initialEntries={[path.replace(':id', 'test-id')]}>
            <Routes><Route path={path} element={<Page />} /></Routes>
          </MemoryRouter>
        </AuthProvider>,
      );
    });
    expect(screen.getAllByText(new RegExp(text, 'i')).length).toBeGreaterThan(0);
    expect(databaseMock.from).not.toHaveBeenCalled();
  });
});

async function renderPublicPage(name: string, path: string, url = path) {
  const { default: Page } = await modules[`./${name}.tsx`]();
  render(
    <MemoryRouter initialEntries={[url]}>
      <Routes><Route path={path} element={<Page />} /></Routes>
    </MemoryRouter>,
  );
}

describe('Publicerat innehåll', () => {
  it('visar sponsorn på databasens nivå med en publik logotyp', async () => {
    rows['pub.events'] = [event];
    rows['pub.sponsors'] = [sponsor];
    rows['pub.sponsor_logos'] = [logo];
    await renderPublicPage('SponsorsPage', '/sponsorer');
    expect(await screen.findByRole('heading', { name: 'Lokala partners' })).toBeTruthy();
    expect(screen.getByAltText('Testpartner logotyp').getAttribute('src'))
      .toBe('https://test.invalid/storage/v1/object/public/sponsor-public/test/logo.webp');
  });

  it('visar tomtillstånd för sponsorer utan att använda gamla tabellen', async () => {
    rows['pub.events'] = [event];
    rows.sponsors = [sponsor];
    await renderPublicPage('SponsorsPage', '/sponsorer');
    expect(await screen.findByText('Inga sponsorer har publicerats ännu.')).toBeTruthy();
    expect(screen.queryByText(sponsor.name)).toBeNull();
  });

  it('visar biljett, kvar-status och nedräkning samt widget och direktlänk', async () => {
    const shop = ticket.shop_url!;
    vi.stubEnv('VITE_PRETIX_SHOP_URL', shop);
    rows['pub.events'] = [event];
    rows['pub.ticket_products'] = [
      { ...ticket, availability_synced_at: new Date().toISOString() },
      { ...ticket, pretix_item_id: 2, name: 'Lördagsbiljett', sale_status: 'not_started',
        presale_start: new Date(Date.now() + 3_600_000).toISOString(), remaining: null },
    ];
    await renderPublicPage('ShopPage', '/biljetter');
    expect(await screen.findByRole('heading', { name: ticket.name })).toBeTruthy();
    expect(screen.getByText('Få kvar · 3 kvar')).toBeTruthy();
    expect(screen.getByText(/minuter · \d+ sekunder kvar/)).toBeTruthy();
    expect(screen.getByTitle('Pretix biljettshop').getAttribute('srcdoc'))
      .toContain(`<pretix-widget event="${shop}">`);
    expect(screen.getByRole('link', { name: 'Öppna biljettshoppen direkt i Pretix' }).getAttribute('href')).toBe(shop);
  });

  it('visar en direktlänk och hänvisar till Pretix när statusen är gammal', async () => {
    rows['pub.events'] = [event];
    rows['pub.ticket_products'] = [{ ...ticket, availability_synced_at: '2020-01-01T00:00:00Z' }];
    await renderPublicPage('ShopPage', '/biljetter');
    expect(await screen.findByText('Se tillgänglighet i biljettshoppen')).toBeTruthy();
    expect(screen.queryByText(/3 kvar/)).toBeNull();
    expect(screen.getByRole('link', { name: 'Öppna biljettshoppen direkt i Pretix' }).getAttribute('href')).toBe(ticket.shop_url);
    expect(screen.queryByTitle('Pretix biljettshop')).toBeNull();
  });

  it('behåller Pretix-länken vid databasfel', async () => {
    vi.stubEnv('VITE_PRETIX_SHOP_URL', ticket.shop_url!);
    queryError.current = new Error('Offline');
    await renderPublicPage('ShopPage', '/biljetter');
    expect((await screen.findByRole('alert')).textContent).toBe('Biljettinformationen kunde inte hämtas.');
    expect(screen.getByRole('link', { name: 'Öppna biljettshoppen direkt i Pretix' })).toBeTruthy();
  });

  it('listar truckprofiler för aktuellt event och söker när fält saknas', async () => {
    rows['pub.events'] = [event];
    rows['pub.trucks'] = [truck, { ...truck, id: 'annat-id', event_id: 'annat-event', company: 'Annat åkeri' }];
    rows.trucks = [{ ...truck, id: 'privat-id', company: 'Privat åkeri' }];
    await renderPublicPage('TrucksPage', '/lastbilar');
    expect((await screen.findByRole('link', { name: /Testlastbil/ })).getAttribute('href')).toBe('/lastbilar/test-id');
    expect(screen.queryByText('Annat åkeri')).toBeNull();
    expect(screen.queryByText('Privat åkeri')).toBeNull();
    fireEvent.change(screen.getByRole('textbox'), { target: { value: 'saknas' } });
    expect(screen.getByText('Inga resultat för din sökning.')).toBeTruthy();
  });

  it('visar nyheten via den publika vyn och behåller den befintliga detaljlänken', async () => {
    rows['pub.events'] = [event];
    rows['pub.news'] = [news];
    await renderPublicPage('NewsPage', '/nyheter');
    expect((await screen.findByRole('link', { name: /Testnyhet/ })).getAttribute('href')).toBe('/nyheter/test-id');
    expect(pubMock.from).toHaveBeenCalledWith('news');
  });

  it('visar artikelns brödtext', async () => {
    rows['pub.news'] = [news];
    await renderPublicPage('NewsArticlePage', '/nyheter/:id', '/nyheter/test-id');
    expect(await screen.findByText('Nyhetstext')).toBeTruthy();
  });
});
