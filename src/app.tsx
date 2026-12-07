import { lazy, Suspense } from 'react';
import { BrowserRouter, Routes, Route, useLocation } from 'react-router-dom';
import { AuthProvider, useAuth } from '@/lib/auth';
import Layout from '@/components/Layout';
import ProtectedRoute from '@/components/ProtectedRoute';

const HomePage = lazy(() => import('@/pages/HomePage'));
const AboutPage = lazy(() => import('@/pages/AboutPage'));
const ArtistsPage = lazy(() => import('@/pages/ArtistsPage'));
const SponsorsPage = lazy(() => import('@/pages/SponsorsPage'));
const ShopPage = lazy(() => import('@/pages/ShopPage'));
const RulesPage = lazy(() => import('@/pages/RulesPage'));
const ContactPage = lazy(() => import('@/pages/ContactPage'));
const VisitInfoPage = lazy(() => import('@/pages/VisitInfoPage'));
const ProgramPage = lazy(() => import('@/pages/ProgramPage'));
const NewsPage = lazy(() => import('@/pages/NewsPage'));
const NewsArticlePage = lazy(() => import('@/pages/NewsArticlePage'));
const FaqPage = lazy(() => import('@/pages/FaqPage'));
const GalleryPage = lazy(() => import('@/pages/GalleryPage'));
const TrucksPage = lazy(() => import('@/pages/TrucksPage'));
const TruckProfilePage = lazy(() => import('@/pages/TruckProfilePage'));
const AccountPage = lazy(() => import('@/pages/AccountPage'));
const AccountLoginPage = lazy(() => import('@/pages/AccountLoginPage'));
const MapPage = lazy(() => import('@/pages/MapPage'));
const LoginPage = lazy(() => import('@/pages/LoginPage'));
const AdminSetupPage = lazy(() => import('@/pages/AdminSetupPage'));
const AdminDashboardPage = lazy(() => import('@/pages/AdminDashboardPage'));
const AdminEventsPage = lazy(() => import('@/pages/AdminEventsPage'));
const AdminSponsorsPage = lazy(() => import('@/pages/AdminSponsorsPage'));
const AdminArtistsPage = lazy(() => import('@/pages/AdminArtistsPage'));
const AdminSettingsPage = lazy(() => import('@/pages/AdminSettingsPage'));
const AdminCmsPage = lazy(() => import('@/pages/AdminCmsPage'));
const AdminTrucksPage = lazy(() => import('@/pages/AdminTrucksPage'));
const AdminOrdersPage = lazy(() => import('@/pages/AdminOrdersPage'));
const AdminMapPage = lazy(() => import('@/pages/AdminMapPage'));
const AdminVotePage = lazy(() => import('@/pages/AdminVotePage'));
const ComingSoonPage = lazy(() => import('@/pages/ComingSoonPage'));

const comingSoonMode = import.meta.env.VITE_COMING_SOON === 'true';

function PublicLayout() {
  const location = useLocation();
  const { session, loading } = useAuth();
  const showComingSoon = comingSoonMode && !location.pathname.startsWith('/admin') && (loading || !session);
  return showComingSoon ? <ComingSoonPage /> : <Layout />;
}

function App() {
  return (
    <AuthProvider>
      <BrowserRouter>
        <Suspense fallback={<div role="status" className="min-h-screen flex items-center justify-center text-white/60">Laddar sidan...</div>}>
          <Routes>
            {/* Public site */}
            <Route element={<PublicLayout />}>
              <Route path="/" element={<HomePage />} />
              <Route path="/om" element={<AboutPage />} />
              <Route path="/artister" element={<ArtistsPage />} />
              <Route path="/sponsorer" element={<SponsorsPage />} />
              <Route path="/biljetter" element={<ShopPage />} />
              <Route path="/regler" element={<RulesPage />} />
              <Route path="/kontakt" element={<ContactPage />} />
              <Route path="/besok" element={<VisitInfoPage />} />
              <Route path="/program" element={<ProgramPage />} />
              <Route path="/nyheter" element={<NewsPage />} />
              <Route path="/nyheter/:id" element={<NewsArticlePage />} />
              <Route path="/faq" element={<FaqPage />} />
              <Route path="/galleri" element={<GalleryPage />} />
              <Route path="/lastbilar" element={<TrucksPage />} />
              <Route path="/lastbilar/:id" element={<TruckProfilePage />} />
              <Route path="/karta" element={<MapPage />} />
            </Route>

            {/* Account (public auth) */}
            <Route path="/konto/login" element={<AccountLoginPage />} />
            <Route path="/konto" element={<AccountPage />} />

            {/* Admin login */}
            <Route path="/admin/login" element={<LoginPage />} />
            <Route path="/admin/setup" element={<AdminSetupPage />} />

            {/* Admin */}
            <Route path="/admin" element={<ProtectedRoute><AdminDashboardPage /></ProtectedRoute>} />
            <Route path="/admin/event" element={<ProtectedRoute><AdminEventsPage /></ProtectedRoute>} />
            <Route path="/admin/sponsorer" element={<ProtectedRoute><AdminSponsorsPage /></ProtectedRoute>} />
            <Route path="/admin/artister" element={<ProtectedRoute><AdminArtistsPage /></ProtectedRoute>} />
            <Route path="/admin/installningar" element={<ProtectedRoute><AdminSettingsPage /></ProtectedRoute>} />
            <Route path="/admin/innehall" element={<ProtectedRoute><AdminCmsPage /></ProtectedRoute>} />
            <Route path="/admin/lastbilar" element={<ProtectedRoute><AdminTrucksPage /></ProtectedRoute>} />
            <Route path="/admin/bestallningar" element={<ProtectedRoute><AdminOrdersPage /></ProtectedRoute>} />
            <Route path="/admin/karta" element={<ProtectedRoute><AdminMapPage /></ProtectedRoute>} />
            <Route path="/admin/rostning" element={<ProtectedRoute><AdminVotePage /></ProtectedRoute>} />
          </Routes>
        </Suspense>
      </BrowserRouter>
    </AuthProvider>
  );
}

export default App;
