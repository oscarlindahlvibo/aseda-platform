import { lazy } from 'react';
import { AuthProvider, useAuth } from '@/lib/auth';
import Layout from '@/components/Layout';

const ComingSoonPage = lazy(() => import('@/pages/ComingSoonPage'));

function Preview() {
  const { session, loading } = useAuth();
  return loading || !session ? <ComingSoonPage /> : <Layout />;
}

export default function PublicPreviewLayout() {
  return (
    <AuthProvider checkAdmin={false}>
      <Preview />
    </AuthProvider>
  );
}
