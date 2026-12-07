import type { ComponentType } from 'react';
import { act, render, screen } from '@testing-library/react';
import { MemoryRouter, Route, Routes } from 'react-router-dom';
import { describe, expect, it, vi } from 'vitest';
import { AuthProvider } from '@/lib/auth';
import { rows } from '@/test/supabaseMock';

vi.mock('@/lib/prettix', () => ({
  fetchTickets: vi.fn().mockResolvedValue({ tickets: [], configured: false }),
  createCart: vi.fn(),
}));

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
    rows.news_articles = [{ id: 'test-id', title: 'Testnyhet', content: 'Nyhetstext', published_at: '2027-01-01' }];
    rows.trucks = [{ id: 'test-id', company: 'Testlastbil', driver_name: 'Testperson', description: 'En lastbil',
      brand: 'Volvo', model: 'FH', year: 2020, status: 'approved', is_public: true }];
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
  });
});
